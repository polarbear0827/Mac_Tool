import Foundation

/// Minimal .xlsx reader/writer: enough for values (no styles or formulas).
/// Uses the system's /usr/bin/unzip and /usr/bin/zip.
enum XLSX {
    // MARK: Read (xlsx -> csv)

    struct Sheet { let name: String; let rows: [[String]] }

    static func read(_ url: URL) throws -> [Sheet] {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mactool-xlsx-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try run("/usr/bin/unzip", ["-q", "-o", url.path, "-d", tmp.path])

        let shared = parseSharedStrings(tmp.appendingPathComponent("xl/sharedStrings.xml"))
        let rels = parseRels(tmp.appendingPathComponent("xl/_rels/workbook.xml.rels"))
        let sheets = parseWorkbook(tmp.appendingPathComponent("xl/workbook.xml"))
        guard !sheets.isEmpty else { throw ConvertError.unreadable }

        return sheets.compactMap { sheet in
            guard var target = rels[sheet.rid] else { return nil }
            if target.hasPrefix("/") { target.removeFirst() } else { target = "xl/" + target }
            let rows = parseSheet(tmp.appendingPathComponent(target), shared: shared)
            return Sheet(name: sheet.name, rows: rows)
        }
    }

    static func toCSV(_ src: URL, folder: URL?) throws -> [URL] {
        let sheets = try read(src)
        var outs: [URL] = []
        for s in sheets {
            let suffix = sheets.count > 1 ? " - " + s.name.replacingOccurrences(of: "/", with: "-") : ""
            let out = Converters.outputURL(for: src, ext: "csv", folder: folder, suffix: suffix)
            // UTF-8 with BOM so Excel opens Chinese text correctly.
            let text = "\u{feff}" + CSV.encode(s.rows)
            try text.write(to: out, atomically: true, encoding: .utf8)
            outs.append(out)
        }
        return outs
    }

    // MARK: Write (csv -> xlsx)

    static func fromCSV(_ src: URL, folder: URL?) throws -> [URL] {
        let text = try Converters.readText(src)
        let rows = CSV.decode(text)
        let out = Converters.outputURL(for: src, ext: "xlsx", folder: folder)
        let sheetName = String(src.deletingPathExtension().lastPathComponent.prefix(31))
            .replacingOccurrences(of: "[\\[\\]:*?/\\\\]", with: "_", options: .regularExpression)
        try write(rows: rows, sheetName: sheetName.isEmpty ? "Sheet1" : sheetName, to: out)
        return [out]
    }

    static func write(rows: [[String]], sheetName: String, to out: URL) throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mactool-xlsxw-\(UUID().uuidString)")
        let fm = FileManager.default
        defer { try? fm.removeItem(at: tmp) }
        for dir in ["_rels", "docProps", "xl/_rels", "xl/worksheets"] {
            try fm.createDirectory(at: tmp.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        func put(_ path: String, _ s: String) throws {
            try s.write(to: tmp.appendingPathComponent(path), atomically: true, encoding: .utf8)
        }
        try put("[Content_Types].xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/></Types>
        """)
        try put("_rels/.rels", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>
        """)
        try put("xl/workbook.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="\(escape(sheetName))" sheetId="1" r:id="rId1"/></sheets></workbook>
        """)
        try put("xl/_rels/workbook.xml.rels", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>
        """)
        try put("xl/styles.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/></cellXfs></styleSheet>
        """)

        var xml = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>"#
        for (r, row) in rows.enumerated() {
            xml += "<row r=\"\(r + 1)\">"
            for (c, value) in row.enumerated() where !value.isEmpty {
                let ref = column(c) + String(r + 1)
                if isPlainNumber(value) {
                    xml += "<c r=\"\(ref)\"><v>\(value)</v></c>"
                } else {
                    xml += "<c r=\"\(ref)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escape(value))</t></is></c>"
                }
            }
            xml += "</row>"
        }
        xml += "</sheetData></worksheet>"
        try put("xl/worksheets/sheet1.xml", xml)

        let tmpZip = tmp.appendingPathComponent("out.xlsx")
        try run("/usr/bin/zip", ["-q", "-X", "-r", tmpZip.path, "[Content_Types].xml", "_rels", "xl"], cwd: tmp)
        try fm.moveItem(at: tmpZip, to: out)
    }

    /// Keep values like "007" or "0912345678" as text so leading zeros survive.
    static func isPlainNumber(_ s: String) -> Bool {
        guard s.range(of: #"^-?(0|[1-9][0-9]{0,14})(\.[0-9]+)?$"#, options: .regularExpression) != nil else { return false }
        return Double(s) != nil
    }

    static func column(_ index: Int) -> String {
        var n = index + 1
        var s = ""
        while n > 0 {
            let r = (n - 1) % 26
            s = String(UnicodeScalar(65 + r)!) + s
            n = (n - 1) / 26
        }
        return s
    }

    static func columnIndex(_ ref: String) -> Int {
        var n = 0
        for ch in ref.unicodeScalars {
            guard ch.value >= 65 && ch.value <= 90 else { break }
            n = n * 26 + Int(ch.value - 64)
        }
        return max(n - 1, 0)
    }

    static func escape(_ s: String) -> String {
        var out = ""
        for u in s.unicodeScalars {
            switch u {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default:
                // Drop control characters XML 1.0 forbids.
                if u.value < 0x20 && u != "\t" && u != "\n" && u != "\r" { continue }
                out.unicodeScalars.append(u)
            }
        }
        return out
    }

    // MARK: XML parsing

    private static func parseSharedStrings(_ url: URL) -> [String] {
        guard let parser = XMLParser(contentsOf: url) else { return [] }
        let d = SharedStringsDelegate()
        parser.delegate = d
        parser.parse()
        return d.items
    }

    private static func parseRels(_ url: URL) -> [String: String] {
        guard let parser = XMLParser(contentsOf: url) else { return [:] }
        let d = AttrCollector(element: "Relationship")
        parser.delegate = d
        parser.parse()
        var map: [String: String] = [:]
        for a in d.found { if let id = a["Id"], let t = a["Target"] { map[id] = t } }
        return map
    }

    private static func parseWorkbook(_ url: URL) -> [(name: String, rid: String)] {
        guard let parser = XMLParser(contentsOf: url) else { return [] }
        let d = AttrCollector(element: "sheet")
        parser.delegate = d
        parser.parse()
        return d.found.compactMap { a in
            guard let name = a["name"], let rid = a["r:id"] ?? a.first(where: { $0.key.hasSuffix(":id") })?.value else { return nil }
            return (name, rid)
        }
    }

    private static func parseSheet(_ url: URL, shared: [String]) -> [[String]] {
        guard let parser = XMLParser(contentsOf: url) else { return [] }
        let d = SheetDelegate(shared: shared)
        parser.delegate = d
        parser.parse()
        // Trim fully empty trailing columns.
        let width = d.rows.map { row in (row.lastIndex { !$0.isEmpty } ?? -1) + 1 }.max() ?? 0
        return d.rows.map { row in
            var r = Array(row.prefix(width))
            if r.count < width { r += Array(repeating: "", count: width - r.count) }
            return r
        }
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String], cwd: URL? = nil) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        if let cwd { p.currentDirectoryURL = cwd }
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let out = String(data: data, encoding: .utf8) ?? ""
        guard p.terminationStatus == 0 else { throw ConvertError.tool(out.isEmpty ? "\(tool) failed" : out) }
        return out
    }
}

private final class AttrCollector: NSObject, XMLParserDelegate {
    let element: String
    var found: [[String: String]] = []
    init(element: String) { self.element = element }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        if name == element || name.hasSuffix(":" + element) { found.append(attributes) }
    }
}

private final class SharedStringsDelegate: NSObject, XMLParserDelegate {
    var items: [String] = []
    private var current = ""
    private var inT = false
    private var inPhonetic = false
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        switch name {
        case "si": current = ""
        case "t": inT = true
        case "rPh": inPhonetic = true
        default: break
        }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inT && !inPhonetic { current += string }
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch name {
        case "si": items.append(current)
        case "t": inT = false
        case "rPh": inPhonetic = false
        default: break
        }
    }
}

private final class SheetDelegate: NSObject, XMLParserDelegate {
    let shared: [String]
    var rows: [[String]] = []
    private var rowIndex = -1
    private var col = 0
    private var type = ""
    private var text = ""
    private var capture = false
    private var nextCol = 0

    init(shared: [String]) { self.shared = shared }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        switch name {
        case "row":
            let r = (attributes["r"].flatMap(Int.init) ?? (rowIndex + 2)) - 1
            while rows.count < r { rows.append([]) }
            rows.append([])
            rowIndex = rows.count - 1
            nextCol = 0
        case "c":
            col = attributes["r"].map(XLSX.columnIndex) ?? nextCol
            type = attributes["t"] ?? ""
            text = ""
        case "v", "t":
            capture = true
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capture { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch name {
        case "v", "t": capture = false
        case "c":
            var value = text
            switch type {
            case "s": value = Int(text).flatMap { $0 < shared.count ? shared[$0] : nil } ?? ""
            case "b": value = text == "1" ? "TRUE" : "FALSE"
            default: break
            }
            guard rowIndex >= 0 else { return }
            while rows[rowIndex].count <= col { rows[rowIndex].append("") }
            rows[rowIndex][col] = value
            nextCol = col + 1
        default: break
        }
    }
}

/// RFC 4180 CSV.
enum CSV {
    static func encode(_ rows: [[String]]) -> String {
        rows.map { row in
            row.map { v in
                if v.contains(",") || v.contains("\"") || v.contains("\n") || v.contains("\r") {
                    return "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                }
                return v
            }.joined(separator: ",")
        }.joined(separator: "\r\n") + "\r\n"
    }

    static func decode(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var chars = Array(text.unicodeScalars)
        if chars.first == "\u{feff}" { chars.removeFirst() }
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" { field.unicodeScalars.append("\""); i += 1 } else { inQuotes = false }
                } else {
                    field.unicodeScalars.append(c)
                }
            } else {
                switch c {
                case "\"": inQuotes = true
                case ",": row.append(field); field = ""
                case "\r":
                    row.append(field); field = ""; rows.append(row); row = []
                    if i + 1 < chars.count && chars[i + 1] == "\n" { i += 1 }
                case "\n": row.append(field); field = ""; rows.append(row); row = []
                default: field.unicodeScalars.append(c)
                }
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }
}
