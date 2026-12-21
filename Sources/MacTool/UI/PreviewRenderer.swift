import AppKit
import SwiftUI

/// `MacTool --render <dir>` writes PNGs of each screen in light and dark.
@MainActor
enum PreviewRenderer {
    static func render(to dir: URL) {
        _ = NSApplication.shared
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let monitor = SystemMonitor.shared
        // Several samples so rates and history have data.
        for _ in 0..<6 {
            monitor.sample()
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        }

        let locker = KeyboardLocker.shared
        let screens: [(String, AnyView, CGSize?)] = [
            ("panel", AnyView(PanelView(monitor: monitor)), nil),
            ("converter", AnyView(ConverterView().frame(width: 620, height: 600)), nil),
            ("downloader", AnyView(DownloaderView().frame(width: 620, height: 640)), nil),
            ("keyboard", AnyView(KeyboardLockView(locker: locker).frame(width: 760, height: 520)), nil),
        ]
        for (name, view, _) in screens {
            for (suffix, appearanceName) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let appearance = NSAppearance(named: appearanceName)!
                appearance.performAsCurrentDrawingAppearance {
                    let r = ImageRenderer(content: view.environment(\.colorScheme, suffix == "dark" ? .dark : .light))
                    r.scale = 2
                    if let img = r.nsImage, let tiff = img.tiffRepresentation,
                       let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: dir.appendingPathComponent("\(name)-\(suffix).png"))
                    }
                }
            }
        }
        print("Rendered to \(dir.path)")
        print("Temperature sensors:", Sensors.temperatureSensors().prefix(12).map { "\($0.0)=\(Int($0.1))" }.joined(separator: ", "))
        print("CPU temp:", Sensors.cpuTemperature() as Any, "GPU:", Sensors.gpuUtilization() as Any)
        print("Battery:", Sensors.battery() as Any)
        print("Brightness:", Brightness.onlineDisplays().map { "\($0)=\(Brightness.get($0).map { String($0) } ?? "n/a")" })
    }
}
