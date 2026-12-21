import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var status: StatusController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let status = StatusController()
        self.status = status
        let actions = AppActions.shared

        actions.cleanScreen = {
            status.close()
            ScreenCleaner.shared.start()
        }
        actions.lockKeyboard = {
            status.close()
            KeyboardLocker.shared.present()
        }
        actions.openConverter = {
            status.close()
            WindowManager.shared.show(id: "converter", title: L("轉換檔案", "Convert files"), size: NSSize(width: 620, height: 600)) {
                ConverterView()
            }
        }
        actions.openDownloader = {
            status.close()
            WindowManager.shared.show(id: "downloader", title: L("下載影片", "Download a video"), size: NSSize(width: 620, height: 640)) {
                DownloaderView()
            }
        }
        actions.quit = { NSApp.terminate(nil) }

        // Developer aid for screenshots: MACTOOL_OPEN=panel|converter|downloader|keyboard
        switch ProcessInfo.processInfo.environment["MACTOOL_OPEN"] {
        case "panel": DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { status.open() }
        case "converter": actions.openConverter()
        case "downloader": actions.openDownloader()
        case "keyboard": actions.lockKeyboard()
        default: break
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        ScreenCleaner.shared.stop()
        KeyboardLocker.shared.dismiss()
    }
}

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--render"), i + 1 < args.count {
    // Developer aid: render screens to PNG for the README and visual checks.
    MainActor.assumeIsolated { PreviewRenderer.render(to: URL(fileURLWithPath: args[i + 1])) }
    exit(0)
}

if let i = args.firstIndex(of: "--convert"), i + 2 < args.count, let target = TargetFormat(rawValue: args[i + 1]) {
    // Developer aid: `MacTool --convert pdf a.docx b.txt` runs the same code as the window.
    _ = NSApplication.shared
    var failed = false
    for path in args[(i + 2)...] {
        let url = URL(fileURLWithPath: path)
        let kind = SourceKind.of(url)
        do {
            let outs = try MainActor.assumeIsolated {
                kind == .document && target == .pdf
                    ? try Converters.documentToPDF(url, options: ConvertOptions())
                    : try ConverterModel.convert(url, kind: kind, to: target, options: ConvertOptions())
            }
            print("OK  \(url.lastPathComponent) -> \(outs.map(\.lastPathComponent))")
        } catch {
            failed = true
            print("ERR \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }
    exit(failed ? 1 : 0)
}

if let i = args.firstIndex(of: "--download"), i + 2 < args.count {
    // Developer aid: `MacTool --download <url> <folder>` runs the same code as the window.
    let folder = URL(fileURLWithPath: args[i + 2])
    MainActor.assumeIsolated {
        let tools = ToolManager.shared
        tools.refresh()
        Task { @MainActor in
            if tools.state != .ready { await tools.install() }
            print("tools:", tools.state, tools.ffmpegPath ?? "no ffmpeg")
            guard tools.state == .ready else { exit(1) }
            let job = DownloadJob(url: args[i + 1])
            job.start(tool: tools.ytdlp, ffmpeg: tools.ffmpegPath, quality: .best, cookies: .none, folder: folder)
            var last = ""
            while job.state == .running {
                try? await Task.sleep(for: .milliseconds(500))
                if job.detail != last { last = job.detail; print(job.title, "|", job.detail) }
            }
            try? await Task.sleep(for: .milliseconds(500))
            print("state:", job.state, "file:", job.file?.path ?? "nil")
            exit(job.state == .done ? 0 : 1)
        }
    }
    RunLoop.main.run()
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.run()
