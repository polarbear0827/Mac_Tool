import AppKit
import SwiftUI

enum DownloadQuality: String, CaseIterable, Identifiable {
    case best, p1080, p720, audio
    var id: String { rawValue }
    var title: String {
        switch self {
        case .best: return L("最佳畫質", "Best quality")
        case .p1080: return "1080p"
        case .p720: return "720p"
        case .audio: return L("只要音訊 MP3", "Audio only, MP3")
        }
    }
    /// Prefer H.264 + AAC so files play in QuickTime and Photos.
    var args: [String] {
        switch self {
        case .best: return ["-S", "vcodec:h264,res,acodec:aac", "--merge-output-format", "mp4"]
        case .p1080: return ["-S", "vcodec:h264,res:1080,acodec:aac", "--merge-output-format", "mp4"]
        case .p720: return ["-S", "vcodec:h264,res:720,acodec:aac", "--merge-output-format", "mp4"]
        case .audio: return ["-x", "--audio-format", "mp3", "--audio-quality", "0"]
        }
    }
}

enum CookieSource: String, CaseIterable, Identifiable {
    case none, safari, chrome, firefox, edge, brave, arc
    var id: String { rawValue }
    var title: String { self == .none ? L("不使用", "None") : rawValue.capitalized }
}

@MainActor
final class DownloadJob: ObservableObject, Identifiable {
    let id = UUID()
    let url: String
    @Published var title: String
    @Published var progress: Double = 0
    @Published var detail: String = L("準備中", "Starting")
    @Published var state: State = .running
    @Published var file: URL?
    private var process: Process?
    private var buffer = ""
    private var errorTail = ""

    enum State: Equatable { case running, done, failed(String), cancelled }

    init(url: String) {
        self.url = url
        self.title = url
    }

    func start(tool: URL, ffmpeg: String?, quality: DownloadQuality, cookies: CookieSource, folder: URL) {
        let p = Process()
        p.executableURL = tool
        var args = [
            "--newline", "--no-playlist", "--progress", "--no-colors",
            "--progress-template", "download:MTPROG %(progress._percent_str)s|%(progress._speed_str)s|%(progress._eta_str)s",
            "--print", "before_dl:MTTITLE %(title)s",
            "--print", "after_move:MTFILE %(filepath)s",
            "-P", folder.path,
            "-o", "%(title).150B [%(id)s].%(ext)s",
        ]
        if let ffmpeg { args += ["--ffmpeg-location", ffmpeg] }
        if cookies != .none { args += ["--cookies-from-browser", cookies.rawValue] }
        args += quality.args
        args += ["--", url]
        p.arguments = args

        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err

        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty, let s = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in self?.feed(s) }
        }
        err.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty, let s = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in
                guard let self else { return }
                self.errorTail = String((self.errorTail + s).suffix(2000))
            }
        }
        p.terminationHandler = { [weak self] proc in
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            Task { @MainActor in
                guard let self else { return }
                if !self.buffer.isEmpty { self.handle(self.buffer); self.buffer = "" }
                if self.state == .cancelled { return }
                if proc.terminationStatus == 0 {
                    self.state = .done
                    self.progress = 1
                    self.detail = L("完成", "Done")
                } else {
                    let errorTail = self.errorTail
                    let msg = errorTail.split(separator: "\n").last { $0.contains("ERROR") }.map(String.init)
                        ?? errorTail.split(separator: "\n").last.map(String.init)
                        ?? L("下載失敗", "Download failed")
                    var text = msg.replacingOccurrences(of: "ERROR: ", with: "")
                    if text.contains("cookies") || text.contains("logged-in") || text.contains("Sign in") {
                        text = L("這個網站要求登入。請在「使用瀏覽器登入狀態」選一個你已登入該網站的瀏覽器，再試一次。",
                                 "This site wants you signed in. Pick a browser you're signed in with under Use browser sign-in, then try again.")
                            + "\n" + text
                    }
                    self.state = .failed(text)
                }
            }
        }
        do {
            try p.run()
            process = p
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private func feed(_ s: String) {
        buffer += s
        while let nl = buffer.firstIndex(where: { $0 == "\n" || $0 == "\r" }) {
            let line = String(buffer[..<nl]).trimmingCharacters(in: .whitespaces)
            buffer.removeSubrange(...nl)
            handle(line)
        }
    }

    private func handle(_ line: String) {
        if line.hasPrefix("MTTITLE ") {
            title = String(line.dropFirst(8))
        } else if line.hasPrefix("MTFILE ") {
            file = URL(fileURLWithPath: String(line.dropFirst(7)))
        } else if line.hasPrefix("MTPROG ") {
            let parts = line.dropFirst(7).split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            if let pct = parts.first.flatMap({ Double($0.replacingOccurrences(of: "%", with: "")) }) {
                progress = pct / 100
            }
            var bits: [String] = [parts.first ?? ""]
            if parts.count > 1, !parts[1].isEmpty, parts[1] != "NA" { bits.append(parts[1]) }
            if parts.count > 2, !parts[2].isEmpty, parts[2] != "NA" { bits.append(L("剩 ", "ETA ") + parts[2]) }
            detail = bits.joined(separator: " · ")
        } else if line.contains("[Merger]") || line.contains("[ExtractAudio]") || line.contains("[VideoConvertor]") {
            detail = L("合併與轉檔中", "Merging and converting")
        }
    }

    func cancel() {
        state = .cancelled
        detail = L("已取消", "Cancelled")
        process?.terminate()
    }
}

@MainActor
final class DownloaderModel: ObservableObject {
    @Published var urlText = ""
    @Published var quality: DownloadQuality = .best
    @Published var cookies: CookieSource = .none
    @Published var folder: URL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    @Published var jobs: [DownloadJob] = []
    let tools = ToolManager.shared

    var canStart: Bool {
        guard let u = URL(string: urlText.trimmingCharacters(in: .whitespacesAndNewlines)), let scheme = u.scheme else { return false }
        return (scheme == "http" || scheme == "https") && u.host() != nil
    }

    func paste() {
        if let s = NSPasteboard.general.string(forType: .string) {
            urlText = s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = folder
        panel.prompt = L("選擇", "Choose")
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { folder = url }
    }

    func start() async {
        guard canStart else { return }
        if tools.state != .ready {
            await tools.install()
            guard tools.state == .ready else { return }
        }
        let job = DownloadJob(url: urlText.trimmingCharacters(in: .whitespacesAndNewlines))
        jobs.insert(job, at: 0)
        urlText = ""
        job.start(tool: tools.ytdlp, ffmpeg: tools.ffmpegPath, quality: quality, cookies: cookies, folder: folder)
    }
}

struct DownloaderView: View {
    @StateObject var model = DownloaderModel()
    @ObservedObject var tools = ToolManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: T.s6) {
            VStack(alignment: .leading, spacing: T.s2) {
                Eyebrow(text: L("下載", "Download"), rule: true)
                Text(L("下載影片", "Download a video")).font(.tH3).foregroundStyle(T.ink)
                Text(L("貼上 YouTube、Instagram、Facebook、X 等網站的影片網址。只下載你有權使用的內容。",
                       "Paste a link from YouTube, Instagram, Facebook, X and more. Only download content you have the right to use."))
                    .font(.tBody).foregroundStyle(T.inkMuted).fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: T.s2) {
                LabelText(text: L("影片網址", "Video link"))
                HStack(spacing: T.s2) {
                    TextField("https://", text: $model.urlText)
                        .textFieldStyle(.plain)
                        .font(.tBody)
                        .padding(.vertical, 9)
                        .padding(.horizontal, T.s3)
                        .background(T.surfaceRaised)
                        .clipShape(RoundedRectangle(cornerRadius: T.rMd))
                        .overlay(RoundedRectangle(cornerRadius: T.rMd).strokeBorder(T.lineStrong, lineWidth: 1))
                        .onSubmit { Task { await model.start() } }
                    Button(L("貼上", "Paste")) { model.paste() }.buttonStyle(.tOutline)
                }
            }

            VStack(alignment: .leading, spacing: T.s2) {
                LabelText(text: L("格式", "Format"))
                HStack(spacing: T.s2) {
                    ForEach(DownloadQuality.allCases) { q in
                        Chip(title: q.title, selected: model.quality == q) { model.quality = q }
                    }
                }
            }

            HStack(alignment: .top, spacing: T.s6) {
                VStack(alignment: .leading, spacing: T.s2) {
                    LabelText(text: L("使用瀏覽器登入狀態", "Use browser sign-in"))
                    Picker("", selection: $model.cookies) {
                        ForEach(CookieSource.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                    Text(L("Instagram、Facebook 的私人或限制內容需要", "Needed for private or restricted posts"))
                        .font(.tSmall).foregroundStyle(T.inkMuted)
                }
                VStack(alignment: .leading, spacing: T.s2) {
                    LabelText(text: L("存到", "Save to"))
                    HStack(spacing: T.s2) {
                        Text(model.folder.path(percentEncoded: false).replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .font(.tSmall).foregroundStyle(T.inkBody).lineLimit(1).truncationMode(.middle)
                        Button(L("更改", "Change")) { model.chooseFolder() }.buttonStyle(TextLinkStyle())
                    }
                }
            }

            HStack(spacing: T.s3) {
                Button(L("下載", "Download")) { Task { await model.start() } }
                    .buttonStyle(.tPrimary)
                    .disabled(!model.canStart || isInstalling)
                toolStatus
                Spacer()
            }

            if !model.jobs.isEmpty {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(model.jobs) { job in
                            JobRow(job: job)
                            if job.id != model.jobs.last?.id { Rectangle().fill(T.line).frame(height: 1) }
                        }
                    }
                }
                .background(T.surfaceRaised)
                .clipShape(RoundedRectangle(cornerRadius: T.rLg))
                .overlay(RoundedRectangle(cornerRadius: T.rLg).strokeBorder(T.line, lineWidth: 1))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, T.s10)
        .padding(.top, T.s14)
        .padding(.bottom, T.s10)
        .background(T.surface)
        .onAppear { tools.refresh() }
    }

    private var isInstalling: Bool {
        if case .installing = tools.state { return true }
        return false
    }

    @ViewBuilder private var toolStatus: some View {
        switch tools.state {
        case .installing(let msg):
            HStack(spacing: T.s2) {
                ProgressView().controlSize(.small)
                Text(msg).font(.tSmall).foregroundStyle(T.inkMuted)
            }
        case .missing:
            Text(L("第一次下載時會自動安裝 yt-dlp 與 ffmpeg", "yt-dlp and ffmpeg install on first download"))
                .font(.tSmall).foregroundStyle(T.inkMuted)
        case .failed(let msg):
            Text(msg).font(.tSmall).foregroundStyle(T.error).lineLimit(2)
        case .ready:
            HStack(spacing: T.s2) {
                Text("yt-dlp " + (tools.ytdlpVersion ?? "")).font(.tSmall).foregroundStyle(T.inkMuted)
                Button(L("更新", "Update")) { Task { await tools.update() } }.buttonStyle(TextLinkStyle())
            }
        case .unknown:
            EmptyView()
        }
    }
}

private struct JobRow: View {
    @ObservedObject var job: DownloadJob

    var body: some View {
        VStack(alignment: .leading, spacing: T.s2) {
            HStack(alignment: .firstTextBaseline) {
                Text(job.title).font(.system(size: 13, weight: .medium)).foregroundStyle(T.ink).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: T.s2)
                switch job.state {
                case .running:
                    Button(L("取消", "Cancel")) { job.cancel() }.buttonStyle(TextLinkStyle())
                case .done:
                    if let f = job.file {
                        Button(L("在 Finder 中顯示", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([f]) }
                            .buttonStyle(TextLinkStyle())
                    }
                default: EmptyView()
                }
            }
            if job.state == .running { Meter(value: job.progress, tint: T.glacier) }
            switch job.state {
            case .failed(let msg):
                Text(msg).font(.tSmall).foregroundStyle(T.error).lineLimit(3).textSelection(.enabled)
            default:
                Text(job.detail).font(.tSmall).foregroundStyle(T.inkMuted).monospacedDigit()
            }
        }
        .padding(T.s3)
    }
}
