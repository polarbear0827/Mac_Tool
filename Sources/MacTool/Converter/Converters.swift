import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum TargetFormat: String, CaseIterable, Identifiable {
    case png, jpg, heic, tiff, pdf, txt, csv, xlsx
    var id: String { rawValue }
    var title: String { rawValue.uppercased() }
    var ext: String { rawValue }
}

enum SourceKind {
    case image, pdf, document, spreadsheet, csv, unsupported

    static func of(_ url: URL) -> SourceKind {
        switch url.pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "gif", "bmp", "webp": return .image
        case "pdf": return .pdf
        case "docx", "doc", "rtf", "rtfd", "txt", "text", "md", "html", "htm", "odt": return .document
        case "xlsx": return .spreadsheet
        case "csv": return .csv
        default: return .unsupported
        }
    }

    func targets(for url: URL) -> [TargetFormat] {
        let ext = url.pathExtension.lowercased()
        switch self {
        case .image:
            return [.png, .jpg, .heic, .tiff, .pdf].filter { t in
                !(t == .jpg && (ext == "jpg" || ext == "jpeg")) && !(t == .tiff && (ext == "tif" || ext == "tiff"))
                    && !(t == .heic && (ext == "heic" || ext == "heif")) && t.ext != ext
            }
        case .pdf: return [.png, .jpg, .txt]
        case .document: return ext == "txt" || ext == "text" ? [.pdf] : [.pdf, .txt]
        case .spreadsheet: return [.csv]
        case .csv: return [.xlsx]
        case .unsupported: return []
        }
    }
}

struct ConvertOptions {
    var jpegQuality: Double = 0.9
    var mergeImagesIntoOnePDF = true
    var outputFolder: URL? // nil = next to each source file
}

enum ConvertError: LocalizedError {
    case unreadable, writeFailed, unsupported, tool(String)
    var errorDescription: String? {
        switch self {
        case .unreadable: return L("無法讀取這個檔案", "Couldn't read this file")
        case .writeFailed: return L("無法寫入輸出檔", "Couldn't write the output file")
        case .unsupported: return L("不支援這種轉換", "This conversion isn't supported")
        case .tool(let m): return m
        }
    }
}

/// All conversions use macOS frameworks only (ImageIO, PDFKit, AppKit text system).
enum Converters {
    // MARK: Output naming

    static func outputURL(for src: URL, ext: String, folder: URL?, suffix: String = "") -> URL {
        let dir = folder ?? src.deletingLastPathComponent()
        let base = src.deletingPathExtension().lastPathComponent + suffix
        return unique(dir.appendingPathComponent(base).appendingPathExtension(ext))
    }

    static func unique(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let dir = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var i = 2
        while true {
            let candidate = dir.appendingPathComponent("\(base) \(i)").appendingPathExtension(ext)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            i += 1
        }
    }

    // MARK: Images

    static func loadCGImage(_ url: URL) throws -> CGImage {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { throw ConvertError.unreadable }
        return img
    }

    /// Flattens transparency onto white (JPG has no alpha channel).
    static func flattened(_ image: CGImage) -> CGImage {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }

    static func writeImage(_ image: CGImage, to url: URL, format: TargetFormat, quality: Double) throws {
        let type: UTType
        switch format {
        case .png: type = .png
        case .jpg: type = .jpeg
        case .heic: type = .heic
        case .tiff: type = .tiff
        default: throw ConvertError.unsupported
        }
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { throw ConvertError.writeFailed }
        let img = format == .jpg ? flattened(image) : image
        var props: [CFString: Any] = [:]
        if format == .jpg || format == .heic { props[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(dest, img, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ConvertError.writeFailed }
    }

    static func convertImage(_ src: URL, to format: TargetFormat, options: ConvertOptions) throws -> [URL] {
        let img = try loadCGImage(src)
        let out = outputURL(for: src, ext: format.ext, folder: options.outputFolder)
        try writeImage(img, to: out, format: format, quality: options.jpegQuality)
        return [out]
    }

    static func imagesToPDF(_ srcs: [URL], output: URL) throws -> URL {
        let doc = PDFDocument()
        for (i, src) in srcs.enumerated() {
            let cg = try loadCGImage(src)
            let ns = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            guard let page = PDFPage(image: ns) else { throw ConvertError.unreadable }
            doc.insert(page, at: i)
        }
        guard doc.write(to: output) else { throw ConvertError.writeFailed }
        return output
    }

    // MARK: PDF

    static func pdfToImages(_ src: URL, format: TargetFormat, options: ConvertOptions, scale: CGFloat = 2) throws -> [URL] {
        guard let doc = PDFDocument(url: src), doc.pageCount > 0 else { throw ConvertError.unreadable }
        var folder = options.outputFolder ?? src.deletingLastPathComponent()
        if doc.pageCount > 1 {
            folder = unique(folder.appendingPathComponent(src.deletingPathExtension().lastPathComponent + " (\(format.title))"))
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        var outputs: [URL] = []
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            let rotated = page.rotation % 180 != 0
            let w = Int((rotated ? bounds.height : bounds.width) * scale)
            let h = Int((rotated ? bounds.width : bounds.height) * scale)
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw ConvertError.writeFailed }
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.scaleBy(x: scale, y: scale)
            page.draw(with: .mediaBox, to: ctx)
            guard let img = ctx.makeImage() else { throw ConvertError.writeFailed }
            let name = doc.pageCount > 1
                ? String(format: "%@-%03d", src.deletingPathExtension().lastPathComponent, i + 1)
                : src.deletingPathExtension().lastPathComponent
            let out = unique(folder.appendingPathComponent(name).appendingPathExtension(format.ext))
            try writeImage(img, to: out, format: format, quality: options.jpegQuality)
            outputs.append(out)
        }
        return doc.pageCount > 1 ? [folder] : outputs
    }

    static func pdfToText(_ src: URL, options: ConvertOptions) throws -> [URL] {
        guard let doc = PDFDocument(url: src) else { throw ConvertError.unreadable }
        let out = outputURL(for: src, ext: "txt", folder: options.outputFolder)
        try (doc.string ?? "").write(to: out, atomically: true, encoding: .utf8)
        return [out]
    }

    // MARK: Documents

    static func loadAttributed(_ src: URL) throws -> NSAttributedString {
        let ext = src.pathExtension.lowercased()
        if ["txt", "text", "md"].contains(ext) {
            let text = try readText(src)
            return NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.black,
            ])
        }
        do {
            if ext == "html" || ext == "htm" {
                // Without this, HTML lacking a charset tag is read as Latin-1 and Chinese turns to mojibake.
                return try NSAttributedString(url: src, options: [
                    .documentType: NSAttributedString.DocumentType.html,
                    .characterEncoding: String.Encoding.utf8.rawValue,
                ], documentAttributes: nil)
            }
            return try NSAttributedString(url: src, options: [:], documentAttributes: nil)
        } catch {
            throw ConvertError.unreadable
        }
    }

    /// UTF-8 first, then Big5 (common for Traditional Chinese files), then Latin-1.
    static func readText(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        if let s = String(data: data, encoding: .utf8) { return s.hasPrefix("\u{feff}") ? String(s.dropFirst()) : s }
        if let s = String(data: data, encoding: .utf16) , data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) { return s }
        let big5 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5_HKSCS_1999.rawValue)))
        if let s = String(data: data, encoding: big5) { return s }
        if let s = String(data: data, encoding: .isoLatin1) { return s }
        throw ConvertError.unreadable
    }

    static func documentToText(_ src: URL, options: ConvertOptions) throws -> [URL] {
        let attr = try loadAttributed(src)
        let out = outputURL(for: src, ext: "txt", folder: options.outputFolder)
        try attr.string.write(to: out, atomically: true, encoding: .utf8)
        return [out]
    }

    /// Paginates the document onto A4 pages through the AppKit print system.
    @MainActor
    static func documentToPDF(_ src: URL, options: ConvertOptions) throws -> [URL] {
        let attr = try loadAttributed(src)
        let out = outputURL(for: src, ext: "pdf", folder: options.outputFolder)

        let paper = NSSize(width: 595.2, height: 841.8) // A4
        let margin: CGFloat = 56
        let info = NSPrintInfo(dictionary: [.jobSavingURL: out])
        info.jobDisposition = .save
        info.paperSize = paper
        info.topMargin = margin; info.bottomMargin = margin
        info.leftMargin = margin; info.rightMargin = margin
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false

        let width = paper.width - margin * 2
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        textView.isEditable = false
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textStorage?.setAttributedString(attr)
        if let lm = textView.layoutManager, let tc = textView.textContainer {
            lm.ensureLayout(for: tc)
            let used = lm.usedRect(for: tc)
            textView.frame = NSRect(x: 0, y: 0, width: width, height: max(used.height, 10))
        }

        let op = NSPrintOperation(view: textView, printInfo: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        guard op.run(), FileManager.default.fileExists(atPath: out.path) else { throw ConvertError.writeFailed }
        return [out]
    }
}
