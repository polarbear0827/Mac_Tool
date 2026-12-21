import SwiftUI

/// Actions the panel can trigger; wired up by AppDelegate.
@MainActor
final class AppActions {
    static let shared = AppActions()
    var cleanScreen: () -> Void = {}
    var lockKeyboard: () -> Void = {}
    var openConverter: () -> Void = {}
    var openDownloader: () -> Void = {}
    var quit: () -> Void = {}
}

struct PanelView: View {
    @ObservedObject var monitor: SystemMonitor
    @State private var procSort = 0 // 0 = CPU, 1 = memory
    var actions = AppActions.shared

    static let width: CGFloat = 392

    var body: some View {
        VStack(alignment: .leading, spacing: T.s3) {
            header
            stats
            processes
            tools
            footer
        }
        .padding(T.s4)
        .frame(width: Self.width)
        .background(T.surface)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .lastTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Eyebrow(text: L("系統狀態", "System"), rule: true)
                Text(L("這台 Mac", "This Mac"))
                    .font(.tH4)
                    .foregroundStyle(T.ink)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(monitor.chip).font(.tSmall).foregroundStyle(T.inkMuted)
                if let ip = monitor.ipv4 {
                    Text("IP " + ip).font(.tSmall).foregroundStyle(T.inkMuted).monospacedDigit()
                }
            }
        }
        .padding(.horizontal, T.s1)
    }

    // MARK: Stats

    private var stats: some View {
        VStack(spacing: T.s2) {
            HStack(spacing: T.s2) {
                StatTile(label: "CPU", value: Fmt.pct(monitor.cpu)) {
                    Sparkline(values: monitor.cpuHistory, maxValue: 1).frame(height: 16)
                }
                StatTile(label: "GPU", value: monitor.gpu.map(Fmt.pct) ?? "—") {
                    Meter(value: monitor.gpu ?? 0, tint: T.glacier).padding(.top, 6)
                }
                StatTile(
                    label: L("溫度", "Temp"),
                    value: monitor.temperature.map { String(format: "%.0f°C", $0) } ?? "—",
                    detail: monitor.temperature == nil ? L("不支援", "N/A") : L("CPU 核心", "CPU die")
                )
            }
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: T.s2) {
                let mem = monitor.memory
                StatTile(
                    label: L("記憶體", "Memory"),
                    value: mem.map { Fmt.bytes($0.used) } ?? "—",
                    detail: mem.map { L("共 ", "of ") + Fmt.bytes($0.total, decimals: 0) }
                ) {
                    Meter(value: mem.map { $0.used / $0.total } ?? 0)
                }
                let d = monitor.disk
                StatTile(
                    label: L("硬碟可用", "Disk free"),
                    value: d.map { Fmt.bytes($0.available, decimals: 0) } ?? "—",
                    detail: d.map { L("共 ", "of ") + Fmt.bytes($0.total, decimals: 0) }
                ) {
                    Meter(value: d.map { 1 - $0.available / $0.total } ?? 0)
                }
                if monitor.hasBattery { batteryTile }
            }
            .fixedSize(horizontal: false, vertical: true)

            networkTile
        }
    }

    private var networkTile: some View {
        TCard(padding: T.s3) {
            HStack(alignment: .center, spacing: T.s4) {
                VStack(alignment: .leading, spacing: 2) {
                    LabelText(text: L("網路", "Network"))
                    HStack(spacing: T.s3) {
                        rateLine(symbol: "arrow.down", value: monitor.netDown)
                        rateLine(symbol: "arrow.up", value: monitor.netUp)
                    }
                    Text(L("硬碟讀 ", "Disk read ") + Fmt.rate(monitor.diskRead) + L(" · 寫 ", " · write ") + Fmt.rate(monitor.diskWrite))
                        .font(.tSmall)
                        .foregroundStyle(T.inkMuted)
                        .lineLimit(1)
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
                Sparkline(values: monitor.netHistory)
                    .frame(width: 72, height: 30)
            }
        }
    }

    private func rateLine(symbol: String, value: Double) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 10, weight: .medium)).foregroundStyle(T.inkMuted)
            Text(Fmt.rate(value)).font(.tH5).foregroundStyle(T.ink).monospacedDigit().lineLimit(1)
        }
    }

    private var batteryTile: some View {
        let b = monitor.battery
        var lines: [String] = []
        if let b {
            lines.append(b.charging ? L("充電中", "Charging") : (b.onAC ? L("已接電源", "On power") : L("使用電池", "On battery")))
            var second: [String] = []
            if let h = b.health { second.append(L("健康 ", "Health ") + Fmt.pct(h)) }
            if let c = b.cycles { second.append(L("\(c) 次", "\(c) cyc.")) }
            if !second.isEmpty { lines.append(second.joined(separator: " · ")) }
        }
        return StatTile(
            label: L("電池", "Battery"),
            value: b.map { Fmt.pct($0.percent) } ?? "—",
            detail: lines.isEmpty ? nil : lines.joined(separator: "\n")
        )
    }

    // MARK: Processes

    private var processes: some View {
        TCard(padding: T.s3) {
            VStack(alignment: .leading, spacing: T.s1) {
                HStack {
                    LabelText(text: L("最耗資源的 App", "Top apps"))
                    Spacer()
                    HStack(spacing: T.s1) {
                        Chip(title: "CPU", selected: procSort == 0, compact: true) { procSort = 0 }
                        Chip(title: L("記憶體", "Memory"), selected: procSort == 1, compact: true) { procSort = 1 }
                    }
                }
                let rows = procSort == 0 ? monitor.topByCPU : monitor.topByMemory
                VStack(spacing: 0) {
                    ForEach(0..<5, id: \.self) { i in
                        HStack {
                            Text(i < rows.count ? rows[i].name : " ")
                                .font(.tSmall).foregroundStyle(T.inkBody).lineLimit(1)
                            Spacer()
                            Text(i < rows.count ? (procSort == 0 ? String(format: "%.1f%%", rows[i].cpu) : Fmt.bytes(rows[i].memory)) : " ")
                                .font(.tSmall).foregroundStyle(T.inkMuted).monospacedDigit()
                        }
                        .padding(.vertical, 3)
                        if i < 4 { Rectangle().fill(T.line).frame(height: 1) }
                    }
                }
            }
        }
    }

    // MARK: Tools

    private var tools: some View {
        VStack(alignment: .leading, spacing: T.s2) {
            Eyebrow(text: L("工具", "Tools"), rule: true).padding(.horizontal, T.s1)
            Grid(horizontalSpacing: T.s2, verticalSpacing: T.s2) {
                GridRow {
                    ToolTile(symbol: "sun.max", title: L("清潔螢幕", "Clean screen"),
                             detail: L("全黑、亮度最高", "Black, full bright")) { actions.cleanScreen() }
                    ToolTile(symbol: "keyboard", title: L("清潔鍵盤", "Clean keyboard"),
                             detail: L("暫停所有按鍵", "Pause every key")) { actions.lockKeyboard() }
                }
                GridRow {
                    ToolTile(symbol: "doc.on.doc", title: L("轉換檔案", "Convert files"),
                             detail: L("PDF · 圖片 · CSV", "PDF · images · CSV")) { actions.openConverter() }
                    ToolTile(symbol: "arrow.down.circle", title: L("下載影片", "Download video"),
                             detail: "YT · IG · FB · X") { actions.openDownloader() }
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Text("Mac Tool " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"))
                .font(.tSmall).foregroundStyle(T.inkMuted)
            Spacer()
            Button(L("結束", "Quit")) { actions.quit() }
                .buttonStyle(TextLinkStyle())
        }
        .padding(.horizontal, T.s1)
    }
}

struct StatTile<Extra: View>: View {
    let label: String
    let value: String
    var detail: String? = nil
    @ViewBuilder var extra: Extra

    var body: some View {
        TCard(padding: T.s3) {
            VStack(alignment: .leading, spacing: 2) {
                LabelText(text: label)
                Text(value)
                    .font(.tH5)
                    .foregroundStyle(T.ink)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let detail {
                    Text(detail).font(.tSmall).foregroundStyle(T.inkMuted).lineLimit(2).minimumScaleFactor(0.85)
                }
                Spacer(minLength: 0)
                extra
            }
            .frame(maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxHeight: .infinity)
    }
}

extension StatTile where Extra == EmptyView {
    init(label: String, value: String, detail: String? = nil) {
        self.init(label: label, value: value, detail: detail) { EmptyView() }
    }
}

struct ToolTile: View {
    let symbol: String
    let title: String
    let detail: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: T.s2) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .light))
                    .frame(width: 20, height: 20)
                    .foregroundStyle(T.ink)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(T.ink).lineLimit(1)
                    Text(detail).font(.system(size: 11)).foregroundStyle(T.inkMuted).lineLimit(1).minimumScaleFactor(0.85)
                }
                Spacer(minLength: 0)
                ArrowBox()
            }
            .padding(T.s3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hover ? T.line : T.surfaceRaised)
            .clipShape(RoundedRectangle(cornerRadius: T.rLg))
            .overlay(RoundedRectangle(cornerRadius: T.rLg).strokeBorder(T.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: hover)
    }
}
