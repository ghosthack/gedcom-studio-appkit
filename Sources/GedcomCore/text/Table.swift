/// Fixed-width text table. Columns size to their widest cell; a column can
/// be capped with a max width, in which case cells are truncated with `…`.
public final class Table {
    public struct Column {
        public let header: String
        public let right: Bool
        public let max: Int
        public let style: (String) -> String

        public init(_ header: String, _ right: Bool, _ max: Int, _ style: @escaping (String) -> String) {
            self.header = header
            self.right = right
            self.max = max
            self.style = style
        }

        public static func left(_ header: String) -> Column { Column(header, false, 0, { $0 }) }
        public static func right(_ header: String) -> Column { Column(header, true, 0, { $0 }) }
        public func max(_ max: Int) -> Column { Column(header, right, max, style) }
        public func style(_ style: @escaping (String) -> String) -> Column { Column(header, right, max, style) }
    }

    private let columns: [Column]
    private var rows: [[String]] = []

    public init(_ columns: [Column]) { self.columns = columns }
    public convenience init(_ columns: Column...) { self.init(columns) }

    @discardableResult
    public func row(_ cells: [String?]) -> Table {
        precondition(cells.count == columns.count, "expected \(columns.count) cells")
        var copy = cells.map { $0 ?? "" }
        for i in 0..<copy.count where columns[i].max > 0 { copy[i] = Style.truncate(copy[i], columns[i].max) }
        rows.append(copy)
        return self
    }

    @discardableResult
    public func row(_ cells: String...) -> Table { row(cells.map { Optional($0) }) }

    public func isEmpty() -> Bool { rows.isEmpty }

    public func render(_ style: Style) -> String {
        let n = columns.count
        var widths = columns.map { Style.width($0.header) }
        for r in rows { for i in 0..<n { widths[i] = Swift.max(widths[i], Style.width(r[i])) } }
        var out = ""
        line(&out, columns.map { $0.header }, widths, true, style)
        for r in rows { line(&out, r, widths, false, style) }
        return out
    }

    private func line(_ out: inout String, _ cells: [String], _ widths: [Int], _ header: Bool, _ style: Style) {
        var sb = ""
        for i in 0..<cells.count {
            let c = columns[i]
            let last = i == cells.count - 1
            let text = c.right ? Style.padLeft(cells[i], widths[i]) : last ? cells[i] : Style.pad(cells[i], widths[i])
            if i > 0 { sb += "  " }
            sb += header ? style.bold(text) : style.enabled ? c.style(text) : text
        }
        out += sb.jStripTrailing() + "\n"
    }
}
