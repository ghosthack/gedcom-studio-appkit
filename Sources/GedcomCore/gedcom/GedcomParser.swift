import Foundation

/// Turns GEDCOM text into a forest of [Node]s, one root per level-0 record.
///
/// This layer knows nothing about people or families; it only understands
/// the line grammar `LEVEL [@XREF@] TAG [VALUE]`. Keeping the full tree
/// means no data is dropped and the raw record can always be shown.
public enum GedcomParser {
    /// The value follows a single space, or a tab, which some programs write.
    private static let LINE = JRegex("^\\s*(\\d{1,2})\\s+(?:(@[^@\\s]+@)\\s+)?(\\S+)(?:[ \\t](.*))?$")

    /// How the file was laid out, so it can be written back unchanged.
    /// `rawRecords` is parallel to `records`: each record's exact text,
    /// including any blank or unparseable lines that followed it, and each
    /// line's own ending (files that mix `\r\n` and `\n` keep the mix).
    /// `newline` is the file's most common ending, used for new lines.
    public struct Layout: Sendable {
        public let prefix: String
        public let rawRecords: [String]
        public let newline: String
        public let finalNewline: Bool
    }

    public struct Result {
        public let records: [Node]
        public let encoding: Charsets.Decoded
        public let warnings: [String]
        public let layout: Layout
    }

    public static func parse(file: String) throws -> Result {
        let bytes = try readBytes(file)
        let decoded = Charsets.decode(bytes)
        let result = parse(decoded.text)
        return Result(records: result.records, encoding: decoded, warnings: result.warnings, layout: result.layout)
    }

    static func readBytes(_ file: String) throws -> [UInt8] {
        guard let data = FileManager.default.contents(atPath: file) else {
            throw IOException(file + (FileManager.default.fileExists(atPath: file) ? ": cannot read" : ": no such file"))
        }
        return [UInt8](data)
    }

    public static func parse(_ text: String) -> Result {
        var records: [Node] = []
        var warnings: [String] = []
        var stack: [Node] = [] // top is last
        var lines: [String] = []
        var endings: [String] = []
        // split into lines, each with its own ending (\r\n, \r, \n, or none at the end)
        let u = Array(text.utf16)
        var i = 0
        var start = 0
        while i < u.count {
            let c = u[i]
            if c == 13 || c == 10 {
                lines.append(String(utf16CodeUnits: Array(u[start..<i]), count: i - start))
                if c == 13 && i + 1 < u.count && u[i + 1] == 10 {
                    endings.append("\r\n")
                    i += 2
                } else {
                    endings.append(c == 13 ? "\r" : "\n")
                    i += 1
                }
                start = i
                continue
            }
            i += 1
        }
        if start < u.count {
            lines.append(String(utf16CodeUnits: Array(u[start...]), count: u.count - start))
            endings.append("")
        }
        let finalNewline = endings.isEmpty || !endings.last!.isEmpty // an empty file gains one
        let newline = mostCommon(endings)
        var starts: [Int] = []
        // Blank or unparseable lines seen since the last good line, and that
        // line's node. Inside a record they are kept where they were, after
        // the line they followed; after a record's last line they trail the
        // record (see `Genealogy.recordText`).
        var junk: [String] = []
        var last: Node? = nil
        for i in 0..<lines.count {
            let line = lines[i]
            // the line as it is in the file, with its own ending
            let whole = line + (endings[i].isEmpty ? newline : endings[i])
            let lineNo = i + 1
            if line.jIsBlank {
                junk.append(whole)
                continue
            }
            guard let m = LINE.matches(line) else {
                warnings.append("line " + String(lineNo) + ": unparseable: " + line.jStrip())
                junk.append(whole)
                continue
            }
            let level = Int(m.group(1)!)!
            let tag = m.group(3)!
            let value = m.group(4) ?? ""

            while let top = stack.last, top.level >= level { stack.removeLast() }
            let parent = stack.last

            if level > 0 && parent == nil {
                warnings.append("line " + String(lineNo) + ": orphaned level " + String(level) + " line")
                continue
            }
            if level > 0, let last { junk.forEach { last.addJunk($0) } }
            junk.removeAll()
            if let parent, tag == "CONT" || tag == "CONC" {
                parent.append(tag == "CONT" ? "\n" + value : value, whole)
                last = parent
                continue
            }
            let node = Node(level, m.group(2), tag, value, whole)
            if let parent {
                parent.add(node)
            } else {
                records.append(node)
                starts.append(i)
            }
            stack.append(node)
            last = node
        }
        let prefix = joined(lines, endings, 0, starts.first ?? lines.count, newline)
        var raw: [String] = []
        for r in 0..<starts.count {
            raw.append(joined(lines, endings, starts[r], r + 1 < starts.count ? starts[r + 1] : lines.count, newline))
        }
        return Result(records: records, encoding: Charsets.Decoded(text, "", "text", false), warnings: warnings,
                      layout: Layout(prefix: prefix, rawRecords: raw, newline: newline, finalNewline: finalNewline))
    }

    /// Lines `from..to` with their own endings. The file's last line, if
    /// unterminated, gets `newline` here; [Genealogy.render] drops it again
    /// so the file still ends without one.
    private static func joined(_ lines: [String], _ endings: [String], _ from: Int, _ to: Int, _ newline: String) -> String {
        var sb = ""
        if from < to {
            for i in from..<to { sb += lines[i] + (endings[i].isEmpty ? newline : endings[i]) }
        }
        return sb
    }

    /// The most frequent line ending; the first one seen wins a tie, `\n` if none.
    private static func mostCommon(_ endings: [String]) -> String {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for e in endings where !e.isEmpty {
            if counts[e] == nil { order.append(e) }
            counts[e, default: 0] += 1
        }
        var best: String? = nil
        for e in order where best == nil || counts[e]! > counts[best!]! { best = e }
        return best ?? "\n"
    }
}
