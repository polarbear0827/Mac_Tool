import Foundation

/// Fetches yt-dlp (and ffmpeg when the Mac has none) on first use into
/// ~/Library/Application Support/Mac Tool/bin.
@MainActor
final class ToolManager: ObservableObject {
    static let shared = ToolManager()

    enum State: Equatable { case unknown, missing, installing(String), ready, failed(String) }

    @Published var state: State = .unknown
    @Published var ytdlpVersion: String?
    @Published var ffmpegPath: String?

    let binDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Mac Tool/bin", isDirectory: true)
    }()
    var ytdlp: URL { binDir.appendingPathComponent("yt-dlp") }
    private var ownFFmpeg: URL { binDir.appendingPathComponent("ffmpeg") }

    private static let ytdlpURL = URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos")!
    private static var ffmpegURLs: [URL] {
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "amd64"
        #endif
        return ["release", "snapshot"].map {
            URL(string: "https://ffmpeg.martin-riedl.de/redirect/latest/macos/\(arch)/\($0)/ffmpeg.zip")!
        }
    }

    func refresh() {
        ffmpegPath = findFFmpeg()
        if FileManager.default.isExecutableFile(atPath: ytdlp.path) && ffmpegPath != nil {
            state = .ready
            Task { ytdlpVersion = await Self.output(ytdlp.path, ["--version"])?.trimmingCharacters(in: .whitespacesAndNewlines) }
        } else {
            state = .missing
        }
    }

    func findFFmpeg() -> String? {
        let candidates = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", ownFFmpeg.path]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    func install() async {
        do {
            try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
            if !FileManager.default.isExecutableFile(atPath: ytdlp.path) {
                state = .installing(L("正在下載 yt-dlp", "Downloading yt-dlp"))
                try await download(Self.ytdlpURL, to: ytdlp)
                try makeExecutable(ytdlp)
            }
            if findFFmpeg() == nil {
                state = .installing(L("正在下載 ffmpeg", "Downloading ffmpeg"))
                try await installFFmpeg()
            }
            state = .installing(L("正在準備", "Getting ready"))
            refresh()
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// yt-dlp needs frequent updates as sites change.
    func update() async {
        state = .installing(L("正在更新 yt-dlp", "Updating yt-dlp"))
        do {
            let tmp = ytdlp.appendingPathExtension("new")
            try await download(Self.ytdlpURL, to: tmp)
            try makeExecutable(tmp)
            _ = try FileManager.default.replaceItemAt(ytdlp, withItemAt: tmp)
            refresh()
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private func installFFmpeg() async throws {
        let zip = binDir.appendingPathComponent("ffmpeg.zip")
        var lastError: Error = URLError(.badServerResponse)
        for url in Self.ffmpegURLs {
            do { try await download(url, to: zip); lastError = URLError(.unknown); break } catch { lastError = error; continue }
        }
        guard FileManager.default.fileExists(atPath: zip.path) else { throw lastError }
        defer { try? FileManager.default.removeItem(at: zip) }
        try XLSX.run("/usr/bin/unzip", ["-o", "-q", zip.path, "ffmpeg", "-d", binDir.path])
        try makeExecutable(ownFFmpeg)
    }

    private func download(_ url: URL, to dest: URL) async throws {
        let (tmp, response) = try await URLSession.shared.download(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw NSError(domain: "MacTool", code: 1, userInfo: [NSLocalizedDescriptionKey:
                L("下載失敗：", "Download failed: ") + url.host()!])
        }
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
    }

    private func makeExecutable(_ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        // Files fetched by URLSession carry no quarantine flag, but clear it anyway.
        removexattr(url.path, "com.apple.quarantine", 0)
    }

    nonisolated static func output(_ tool: String, _ args: [String]) async -> String? {
        await withCheckedContinuation { cont in
            DispatchQueue.global().async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: tool)
                p.arguments = args
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = FileHandle.nullDevice
                do { try p.run() } catch { cont.resume(returning: nil); return }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                cont.resume(returning: String(data: data, encoding: .utf8))
            }
        }
    }
}
