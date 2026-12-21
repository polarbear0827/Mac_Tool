import AppKit
import SwiftUI

// MARK: - Terroir tokens (Paper light / Dusk dark)

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
            green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255,
            alpha: alpha
        )
    }

    static func terroir(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }
}

enum T {
    // Surfaces
    static let surface = c(0xf3eee4, 0x121715)
    static let surfaceRaised = c(0xf7f5f0, 0x1a201d)
    static let surfaceAlt = c(0xe4e5e0, 0x28221d)
    static let surfaceInverse = c(0x121715, 0xe2e4de)
    // Ink
    static let ink = c(0x1c1b18, 0xeceee8)
    static let inkBody = c(0x333632, 0xd6d9d2)
    static let inkMuted = c(0x5c5751, 0xa3aaa4)
    static let inkInverse = c(0xeceee8, 0x121715)
    // Lines
    static let line = Color(nsColor: .terroir(light: NSColor(hex: 0x1c1b18, alpha: 0x1f / 255), dark: NSColor(hex: 0x353937)))
    static let lineStrong = c(0x8b8681, 0x747874)
    // Accents
    static let brass = c(0xb59f72, 0xcdb08f)
    static let brassDeep = c(0x8a6b43, 0xd8c8a9)
    static let accentText = c(0x5c4d31, 0xd8c8a9)
    static let onBrass = c(0x1a1b1a, 0x1a1b1a)
    static let olive = c(0x445243, 0x53624e)
    static let onOlive = c(0xf3f3f0, 0xf3f3f0)
    static let umber = c(0x40372f, 0x594e44)
    static let glacier = c(0x2f6a61, 0x9fcfc6)
    static let focus = c(0x8a6b43, 0x9fcfc6)
    static let error = c(0x9a3b2c, 0xe39a85)
    static let errorWash = c(0xf8ede9, 0x3a1f19)

    static let nsSurface = NSColor.terroir(light: NSColor(hex: 0xf3eee4), dark: NSColor(hex: 0x121715))
    static let nsLine = NSColor.terroir(light: NSColor(hex: 0x1c1b18, alpha: 0x1f / 255), dark: NSColor(hex: 0x353937))

    private static func c(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: .terroir(light: NSColor(hex: light), dark: NSColor(hex: dark)))
    }

    // Spacing ladder
    static let s1: CGFloat = 4, s2: CGFloat = 8, s3: CGFloat = 12, s4: CGFloat = 16
    static let s6: CGFloat = 24, s10: CGFloat = 40, s14: CGFloat = 56
    // Radius
    static let rSm: CGFloat = 4, rMd: CGFloat = 8, rLg: CGFloat = 18
}

// MARK: - Typography
// The user chose system fonts: New York (serif, light) for headings, SF for text.

extension Font {
    static func tSerif(_ size: CGFloat, weight: Font.Weight = .light) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }
    static let tH3 = Font.tSerif(30)
    static let tH4 = Font.tSerif(24)
    static let tH5 = Font.tSerif(20, weight: .regular)
    static let tBody = Font.system(size: 13)
    static let tSmall = Font.system(size: 12)
    static let tLabel = Font.system(size: 11, weight: .medium)
}

struct Eyebrow: View {
    let text: String
    var rule = false
    var body: some View {
        HStack(spacing: T.s2) {
            if rule { Rectangle().fill(T.line).frame(width: 24, height: 1) }
            Text(text.uppercased())
                .font(.system(size: 10.5, weight: .medium))
                .tracking(1.7)
                .foregroundStyle(T.accentText)
        }
    }
}

struct LabelText: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.tLabel)
            .tracking(0.26)
            .foregroundStyle(T.inkMuted)
    }
}

// MARK: - Buttons

enum TButtonKind { case primary, secondary, outline }

struct TButtonStyle: ButtonStyle {
    var kind: TButtonKind = .outline
    var fullWidth = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .font(.system(size: 12, weight: .medium))
            .tracking(0.84)
            .textCase(.uppercase)
            .padding(.vertical, 10)
            .padding(.horizontal, T.s4)
            .frame(maxWidth: fullWidth ? .infinity : nil)
        return Group {
            switch kind {
            case .primary:
                label.foregroundStyle(T.onBrass)
                    .background(T.brass.brightness(configuration.isPressed ? -0.07 : 0))
            case .secondary:
                label.foregroundStyle(T.onOlive)
                    .background(T.olive.brightness(configuration.isPressed ? 0.12 : 0))
            case .outline:
                label.foregroundStyle(T.ink)
                    .background(configuration.isPressed ? T.line : Color.clear)
                    .overlay(RoundedRectangle(cornerRadius: T.rMd).strokeBorder(T.lineStrong, lineWidth: 1))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: T.rMd))
        .opacity(isEnabled ? 1 : 0.45)
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == TButtonStyle {
    static var tPrimary: TButtonStyle { TButtonStyle(kind: .primary) }
    static var tSecondary: TButtonStyle { TButtonStyle(kind: .secondary) }
    static var tOutline: TButtonStyle { TButtonStyle(kind: .outline) }
}

struct TextLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        TextLinkBody(configuration: configuration)
    }
    private struct TextLinkBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var hover = false
        var body: some View {
            configuration.label
                .font(.tSmall)
                .foregroundStyle(T.ink)
                .underline(true, color: hover ? T.glacier : T.lineStrong)
                .onHover { hover = $0 }
        }
    }
}

// MARK: - Chip

struct Chip: View {
    let title: String
    let selected: Bool
    var compact = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: compact ? 11 : 12, weight: .medium))
                .padding(.vertical, compact ? 3 : 6)
                .padding(.horizontal, compact ? T.s2 : T.s3)
                .foregroundStyle(selected ? T.onOlive : T.ink)
                .background(selected ? T.olive : (hover ? T.line : Color.clear))
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(selected ? Color.clear : T.lineStrong, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: hover)
    }
}

// MARK: - Card

struct TCard<Content: View>: View {
    var padding: CGFloat = T.s4
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(T.surfaceRaised)
            .clipShape(RoundedRectangle(cornerRadius: T.rLg))
            .overlay(RoundedRectangle(cornerRadius: T.rLg).strokeBorder(T.line, lineWidth: 1))
    }
}

/// Thin usage bar (meter).
struct Meter: View {
    let value: Double // 0...1
    var tint: Color = T.olive
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(T.line)
                Capsule().fill(tint)
                    .frame(width: max(0, min(1, value)) * geo.size.width)
            }
        }
        .frame(height: 4)
        .animation(.easeOut(duration: 0.2), value: value)
    }
}

/// 1.5px line chart in glacier, Terroir's one cool accent.
struct Sparkline: View {
    let values: [Double]
    var maxValue: Double? = nil
    var color: Color = T.glacier

    var body: some View {
        GeometryReader { geo in
            let top = max(maxValue ?? (values.max() ?? 1), 0.0001)
            let n = max(values.count - 1, 1)
            Path { p in
                for (i, v) in values.enumerated() {
                    let x = geo.size.width * CGFloat(i) / CGFloat(n)
                    let y = geo.size.height * (1 - CGFloat(min(v / top, 1)))
                    if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
    }
}

/// Small square arrow box used at the end of tool rows (Terroir button detail).
struct ArrowBox: View {
    var body: some View {
        Image(systemName: "arrow.up.right")
            .font(.system(size: 9, weight: .medium))
            .frame(width: 20, height: 20)
            .overlay(RoundedRectangle(cornerRadius: T.rSm).strokeBorder(T.lineStrong, lineWidth: 1))
            .foregroundStyle(T.ink)
    }
}

// MARK: - Formatting

enum Fmt {
    static func bytes(_ b: Double, decimals: Int = 1) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = b
        var i = 0
        while v >= 1000 && i < units.count - 1 { v /= 1000; i += 1 }
        if i == 0 { return "\(Int(v)) B" }
        return String(format: "%.\(decimals)f %@", v, units[i])
    }
    static func rate(_ bps: Double) -> String { bytes(bps) + "/s" }
    static func pct(_ v: Double) -> String { String(format: "%.0f%%", v * 100) }
}
