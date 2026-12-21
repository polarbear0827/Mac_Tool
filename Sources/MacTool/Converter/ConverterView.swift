import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class ConverterModel: ObservableObject {
    struct Item: Identifiable {
        let id = UUID()
        let url: URL
        var kind: SourceKind { SourceKind.of(url) }
        var status: Status = .waiting
    }
    enum Status: Equatable {
        case waiting, working, done([URL]), failed(String)
    }

    @Published var items: [Item] = []
    @Published var target: TargetFormat?
    @Published var options = ConvertOptions()
    @Published var isRunning = false

    var availableTargets: [TargetFormat] {
        let supported = items.filter { $0.kind != .unsupported }
        guard !supported.isEmpty else { return [] }
        var common = Set(TargetFormat.allCases)
        for item in supported { common.formIntersection(item.kind.targets(for: item.url)) }
        return TargetFormat.allCases.filter { common.contains($0) }
    }

    var hasUnsupported: Bool { items.contains { $0.kind == .unsupported } }
    var allImages: Bool { !items.isEmpty && items.allSatisfy { $0.kind == .image } }

    func add(_ urls: [URL]) {
        let existing = Set(items.map(\.url))
        items += urls.filter { !existing.contains($0) }.map { Item(url: $0) }
        if let t = target, !availableTargets.contains(t) { target = nil }
        if target == nil { target = availableTargets.first }
    }

    func clear() { items.removeAll(); target = nil }

    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        if let t = target, !availableTargets.contains(t) { target = availableTargets.first }
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = L("選擇要轉換的檔案", "Choose files to convert")
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func chooseOutputFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L("選擇", "Choose")
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK { options.outputFolder = panel.url }
    }

    func run() {
        guard let target, !isRunning else { return }
        isRunning = true
        let opts = options
        let jobs = items.indices.filter { items[$0].kind != .unsupported }

        // Many images to one PDF.
        if target == .pdf && allImages && opts.mergeImagesIntoOnePDF && items.count > 1 {
            for i in jobs { items[i].status = .working }
            let srcs = items.map(\.url)
            let out = Converters.unique((opts.outputFolder ?? srcs[0].deletingLastPathComponent())
                .appendingPathComponent(L("合併", "Combined")).appendingPathExtension("pdf"))
            Task.detached {
                let result: Status
                do { result = .done([try Converters.imagesToPDF(srcs, output: out)]) } catch { result = .failed(error.localizedDescription) }
                await MainActor.run {
                    for i in jobs { self.items[i].status = result }
                    self.isRunning = false
                }
            }
            return
        }

        Task {
            for i in jobs {
                items[i].status = .working
                let item = items[i]
                let status: Status
                do {
                    let outs: [URL]
                    if item.kind == .document && target == .pdf {
                        outs = try Converters.documentToPDF(item.url, options: opts) // AppKit, main thread
                    } else {
                        outs = try await Task.detached { try Self.convert(item.url, kind: item.kind, to: target, options: opts) }.value
                    }
                    status = .done(outs)
                } catch {
                    status = .failed(error.localizedDescription)
                }
                items[i].status = status
            }
            isRunning = false
        }
    }

    nonisolated static func convert(_ url: URL, kind: SourceKind, to target: TargetFormat, options: ConvertOptions) throws -> [URL] {
        switch (kind, target) {
        case (.image, .pdf):
            let out = Converters.outputURL(for: url, ext: "pdf", folder: options.outputFolder)
            return [try Converters.imagesToPDF([url], output: out)]
        case (.image, _): return try Converters.convertImage(url, to: target, options: options)
        case (.pdf, .txt): return try Converters.pdfToText(url, options: options)
        case (.pdf, _): return try Converters.pdfToImages(url, format: target, options: options)
        case (.document, .txt): return try Converters.documentToText(url, options: options)
        case (.spreadsheet, .csv): return try XLSX.toCSV(url, folder: options.outputFolder)
        case (.csv, .xlsx): return try XLSX.fromCSV(url, folder: options.outputFolder)
        default: throw ConvertError.unsupported
        }
    }
}

struct ConverterView: View {
    @StateObject var model = ConverterModel()
    @State private var dropHover = false

    var body: some View {
        VStack(alignment: .leading, spacing: T.s6) {
            VStack(alignment: .leading, spacing: T.s2) {
                Eyebrow(text: L("轉換", "Convert"), rule: true)
                Text(L("轉換檔案", "Convert files")).font(.tH3).foregroundStyle(T.ink)
                Text(L("圖片、PDF、文件與試算表，全部在這台 Mac 上處理，不會上傳。",
                       "Images, PDFs, documents and spreadsheets, all converted on this Mac. Nothing is uploaded."))
                    .font(.tBody).foregroundStyle(T.inkMuted)
            }

            if model.items.isEmpty { dropZone } else { fileList }

            if !model.items.isEmpty { settings }

            Spacer(minLength: 0)

            HStack(spacing: T.s3) {
                Button(L("轉換", "Convert")) { model.run() }
                    .buttonStyle(.tPrimary)
                    .disabled(model.target == nil || model.isRunning)
                Button(L("加入檔案", "Add files")) { model.chooseFiles() }
                    .buttonStyle(.tOutline)
                if !model.items.isEmpty {
                    Button(L("清除", "Clear")) { model.clear() }
                        .buttonStyle(.tOutline)
                        .disabled(model.isRunning)
                }
                Spacer()
                if model.isRunning { ProgressView().controlSize(.small) }
            }
        }
        .padding(.horizontal, T.s10)
        .padding(.top, T.s14)
        .padding(.bottom, T.s10)
        .background(T.surface)
        .onDrop(of: [.fileURL], isTargeted: $dropHover) { providers in
            Task { @MainActor in model.add(await Self.urls(from: providers)) }
            return true
        }
    }

    private var dropZone: some View {
        Button { model.chooseFiles() } label: {
            VStack(spacing: T.s2) {
                Image(systemName: "tray.and.arrow.down").font(.system(size: 26, weight: .light)).foregroundStyle(T.inkMuted)
                Text(L("把檔案拖到這裡，或按一下選擇", "Drop files here, or click to choose"))
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(T.ink)
                Text("PNG · JPG · HEIC · TIFF · GIF · WebP · PDF · DOCX · RTF · TXT · HTML · XLSX · CSV")
                    .font(.tSmall).foregroundStyle(T.inkMuted)
            }
            .frame(maxWidth: .infinity, minHeight: 180)
            .background(dropHover ? T.line : T.surfaceRaised)
            .clipShape(RoundedRectangle(cornerRadius: T.rLg))
            .overlay(RoundedRectangle(cornerRadius: T.rLg).strokeBorder(T.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var fileList: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(model.items) { item in
                    FileRow(item: item) { model.remove(item.id) }
                    if item.id != model.items.last?.id { Rectangle().fill(T.line).frame(height: 1) }
                }
            }
        }
        .frame(maxHeight: 220)
        .background(T.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: T.rLg))
        .overlay(RoundedRectangle(cornerRadius: T.rLg).strokeBorder(T.line, lineWidth: 1))
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: T.s4) {
            VStack(alignment: .leading, spacing: T.s2) {
                LabelText(text: L("轉成", "Convert to"))
                if model.availableTargets.isEmpty {
                    Text(model.hasUnsupported && model.items.allSatisfy({ $0.kind == .unsupported })
                         ? L("不支援這些檔案類型。", "These file types aren't supported.")
                         : L("這些檔案沒有共同的目標格式，請分開轉換。", "These files have no format in common. Convert them separately."))
                        .font(.tSmall).foregroundStyle(T.error)
                } else {
                    HStack(spacing: T.s2) {
                        ForEach(model.availableTargets) { t in
                            Chip(title: t.title, selected: model.target == t) { model.target = t }
                        }
                    }
                }
            }
            if model.target == .jpg || model.target == .heic {
                HStack(spacing: T.s3) {
                    LabelText(text: L("品質", "Quality"))
                    Slider(value: $model.options.jpegQuality, in: 0.5...1).tint(T.olive).frame(width: 180)
                    Text(Fmt.pct(model.options.jpegQuality)).font(.tSmall).foregroundStyle(T.inkMuted).monospacedDigit()
                }
            }
            if model.target == .pdf && model.allImages && model.items.count > 1 {
                Toggle(L("合併成一份 PDF", "Combine into one PDF"), isOn: $model.options.mergeImagesIntoOnePDF)
                    .toggleStyle(.checkbox).font(.tBody).foregroundStyle(T.inkBody)
            }
            HStack(spacing: T.s2) {
                LabelText(text: L("存到", "Save to"))
                Text(model.options.outputFolder?.path(percentEncoded: false).replacingOccurrences(of: NSHomeDirectory(), with: "~")
                     ?? L("與原檔相同的資料夾", "Same folder as each file"))
                    .font(.tSmall).foregroundStyle(T.inkBody).lineLimit(1).truncationMode(.middle)
                Button(L("更改", "Change")) { model.chooseOutputFolder() }.buttonStyle(TextLinkStyle())
                if model.options.outputFolder != nil {
                    Button(L("還原", "Reset")) { model.options.outputFolder = nil }.buttonStyle(TextLinkStyle())
                }
            }
        }
    }

    static func urls(from providers: [NSItemProvider]) async -> [URL] {
        var urls: [URL] = []
        for p in providers {
            if let item = try? await p.loadItem(forTypeIdentifier: UTType.fileURL.identifier),
               let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                urls.append(url)
            }
        }
        return urls
    }
}

private struct FileRow: View {
    let item: ConverterModel.Item
    let remove: () -> Void

    var body: some View {
        HStack(spacing: T.s3) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable().frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.url.lastPathComponent).font(.tBody).foregroundStyle(T.ink).lineLimit(1).truncationMode(.middle)
                statusText
            }
            Spacer(minLength: T.s2)
            switch item.status {
            case .done(let outs):
                Button(L("顯示", "Show")) { NSWorkspace.shared.activateFileViewerSelecting(outs) }
                    .buttonStyle(TextLinkStyle())
            case .working:
                ProgressView().controlSize(.small)
            default:
                Button(action: remove) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .medium)).foregroundStyle(T.inkMuted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, T.s2)
        .padding(.horizontal, T.s3)
    }

    @ViewBuilder private var statusText: some View {
        switch item.status {
        case .waiting:
            Text(item.kind == .unsupported ? L("不支援的格式", "Unsupported format") : L("等待中", "Waiting"))
                .font(.tSmall).foregroundStyle(item.kind == .unsupported ? T.error : T.inkMuted)
        case .working:
            Text(L("轉換中", "Converting")).font(.tSmall).foregroundStyle(T.inkMuted)
        case .done(let outs):
            Text(L("完成 · ", "Done · ") + outs.map(\.lastPathComponent).joined(separator: ", "))
                .font(.tSmall).foregroundStyle(T.glacier).lineLimit(1).truncationMode(.middle)
        case .failed(let msg):
            Text(msg).font(.tSmall).foregroundStyle(T.error).lineLimit(2)
        }
    }
}
