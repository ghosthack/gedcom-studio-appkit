import Foundation

/// One GEDCOM line and its sub-structures. `CONT`/`CONC` lines are folded
/// into [value] at parse time, so consumers never see them. (GEDCOM 7
/// dropped `CONC`; see [write(_:_:_:)].)
///
/// A parsed node remembers its source lines; until it is modified,
/// [write] reproduces them byte-for-byte, so saving touches only the
/// lines that were actually edited.
///
/// Nodes are compared by identity, as Java's `Node` (which has no `equals`).
public final class Node: Hashable, CustomStringConvertible, @unchecked Sendable {
    /// GEDCOM 5.5 caps lines at 255 chars; split long values well before.
    private static let MAX_VALUE = 200

    public let level: Int
    /// Cross-reference id of a record (e.g. `@I1@`), or `nil`.
    public let xref: String?
    public let tag: String
    public private(set) var value: String
    private var kids: [Node] = []
    /// Original own line plus its CONT/CONC lines, each with its own line
    /// ending; nil once modified.
    private var source: [String]?
    /// Blank or unparseable lines that followed this line inside the
    /// record (with their line endings). They are written back in place
    /// even when the line itself is rewritten.
    private var junk: [String] = []
    /// Parallel to `source`: the child line each CONT/CONC line came after
    /// in the file, or nil if it came straight after this node's own lines.
    /// A file can put one after a sub-line (`2 SOUR`, then `2 CONT`); this
    /// keeps it there when the record is written back.
    private var sourceAfter: [Node?]?

    init(_ level: Int, _ xref: String?, _ tag: String, _ value: String, _ sourceLine: String?) {
        self.level = level
        self.xref = xref
        self.tag = tag
        self.value = value
        self.source = sourceLine.map { [$0] }
        self.sourceAfter = sourceLine == nil ? nil : [nil]
    }

    /// A new, empty level-0 record, e.g. `0 @F12@ FAM`.
    public static func record(_ xref: String?, _ tag: String) -> Node {
        Node(0, xref, tag, "", nil)
    }

    /// This record under another id: the same sub-lines (still written as
    /// they were read), with only its own line made anew.
    public func renamed(_ xref: String) -> Node {
        let n = Node(level, xref, tag, value, nil)
        n.kids.append(contentsOf: kids)
        n.junk.append(contentsOf: junk)
        return n
    }

    public func children() -> [Node] { kids }

    func append(_ text: String, _ sourceLine: String) {
        value = value + text
        if source != nil {
            source!.append(sourceLine)
            sourceAfter!.append(kids.last)
        }
    }

    func add(_ child: Node) { kids.append(child) }

    func addJunk(_ line: String) { junk.append(line) }

    public static func == (a: Node, b: Node) -> Bool { a === b }
    public func hash(into h: inout Hasher) { h.combine(ObjectIdentifier(self)) }

    // ---- editing ----------------------------------------------------------

    public func setValue(_ value: String) {
        if value.jEquals(self.value) { return }
        self.value = value
        self.source = nil
        self.sourceAfter = nil
    }

    /// Creates a child line `level+1 TAG value` at `index` (clamped).
    @discardableResult
    public func insert(_ index: Int, _ tag: String, _ value: String) -> Node {
        let child = Node(level + 1, nil, tag, value, nil)
        kids.insert(child, at: max(0, min(index, kids.count)))
        return child
    }

    /// Inserts after the last existing child whose tag is in `after`,
    /// or first if there is none: keeps new lines in conventional order.
    @discardableResult
    public func insertAfter(_ after: [String], _ tag: String, _ value: String) -> Node {
        var at = 0
        for i in 0..<kids.count where after.contains(kids[i].tag) { at = i + 1 }
        return insert(at, tag, value)
    }

    /// Inserts before the first child whose tag is in `before`, or last.
    @discardableResult
    public func insertBefore(_ before: [String], _ tag: String, _ value: String) -> Node {
        for i in 0..<kids.count where before.contains(kids[i].tag) { return insert(i, tag, value) }
        return insert(kids.count, tag, value)
    }

    public func remove(_ child: Node) {
        guard let i = kids.firstIndex(where: { $0 === child }) else { return }
        kids.remove(at: i)
        if sourceAfter != nil {
            // continuation lines that followed it now follow its predecessor
            let before: Node? = i == 0 ? nil : kids[i - 1]
            sourceAfter = sourceAfter!.map { $0 === child ? before : $0 }
        }
        // lines the parser could not read that sat inside it move up to the line before
        var orphaned: [String] = []
        child.collectJunk(&orphaned)
        if orphaned.isEmpty { return }
        var keeper = self
        if i > 0 {
            keeper = kids[i - 1]
            while let last = keeper.kids.last { keeper = last }
        }
        keeper.junk.append(contentsOf: orphaned)
    }

    private func collectJunk(_ into: inout [String]) {
        into.append(contentsOf: junk)
        for c in kids { c.collectJunk(&into) }
    }

    // ---- queries ----------------------------------------------------------

    /// GEDCOM 7's explicit null pointer: `1 HUSB @VOID@` says "no one".
    public static let VOID = "@VOID@"

    /// True for a `@VOID@` pointer, which links to nothing.
    public func isVoid() -> Bool { value == Node.VOID }

    public func isPointer() -> Bool {
        value.jLength > 2 && value.jStartsWith("@") && value.jEndsWith("@") && !value.jStartsWith("@#")
    }

    public func all(_ tag: String) -> [Node] { kids.filter { $0.tag == tag } }

    public func first(_ tag: String) -> Node? { kids.first { $0.tag == tag } }

    /// Children with `tag` that point somewhere: `@VOID@` pointers are left out.
    public func links(_ tag: String) -> [Node] { all(tag).filter { !$0.isVoid() } }

    /// Notes in file order: `NOTE` (text, or a pointer to a NOTE record)
    /// and GEDCOM 7's `SNOTE` (a pointer to a shared note record).
    public func notes() -> [Node] {
        kids.filter { ($0.tag == "NOTE" || $0.tag == "SNOTE") && !$0.isVoid() }
    }

    /// Value of the first child with `tag`, or `""`.
    public func text(_ tag: String) -> String { first(tag)?.value ?? "" }

    // ---- output -----------------------------------------------------------

    /// Renders this node and its descendants as GEDCOM lines. With `conc`
    /// (GEDCOM 5.5/5.5.1), long regenerated values are split over `CONC`
    /// lines; without it (GEDCOM 7, which has no `CONC`), each line of a
    /// value is written whole. Unmodified lines are copied as read either way.
    public func write(_ out: inout String, _ newline: String, _ conc: Bool = true) {
        guard source != nil else {
            writeOwnLines(&out, newline, conc)
            for line in junk { out += line }
            for c in kids { c.write(&out, newline, conc) }
            return
        }
        writeSource(&out, nil)
        for line in junk { out += line }
        for c in kids {
            c.write(&out, newline, conc)
            writeSource(&out, c)
        }
    }

    /// The original lines placed after `after` (nil: own line and the
    /// continuation lines straight after it).
    private func writeSource(_ out: inout String, _ after: Node?) {
        let src = source!, at = sourceAfter!
        for i in 0..<src.count where at[i] === after { out += src[i] } // has its own ending
    }

    private func writeOwnLines(_ out: inout String, _ newline: String, _ conc: Bool) {
        var head = String(level)
        if let xref { head += " " + xref }
        head += " " + tag
        let lines = value.jSplitOn(0x0A)
        for i in 0..<lines.count {
            let prefix = i == 0 ? head : String(level + 1) + " CONT"
            let chunks = conc ? Node.chunks(lines[i]) : [lines[i]]
            out += prefix
            if !chunks[0].isEmpty { out += " " + chunks[0] }
            out += newline
            for c in chunks.dropFirst() {
                out += String(level + 1) + " CONC " + c + newline
            }
        }
    }

    /// Splits for CONC, never right before or after a space (some readers
    /// trim leading/trailing spaces from CONC values).
    private static func chunks(_ line: String) -> [String] {
        var out: [String] = []
        var rest = Array(line.utf16)
        while rest.count > MAX_VALUE {
            var cut = MAX_VALUE
            // ...nor inside a character: an emoji's two halves, or a letter and its accent
            while cut > MAX_VALUE / 2 && (rest[cut] == 0x20 || rest[cut - 1] == 0x20
                    || JChar.isLowSurrogate(rest[cut])
                    || JChar.isNonSpacingMark(codePointAt(rest, cut))) {
                cut -= 1
            }
            out.append(String(utf16CodeUnits: Array(rest[0..<cut]), count: cut))
            rest = Array(rest[cut...])
        }
        out.append(String(utf16CodeUnits: rest, count: rest.count))
        return out
    }

    private static func codePointAt(_ u: [UInt16], _ i: Int) -> UInt32 {
        let c = u[i]
        if JChar.isHighSurrogate(c), i + 1 < u.count, JChar.isLowSurrogate(u[i + 1]) {
            return 0x10000 + ((UInt32(c) - 0xD800) << 10) + (UInt32(u[i + 1]) - 0xDC00)
        }
        return UInt32(c)
    }

    /// The record as GEDCOM text, with `\n` line endings.
    public var description: String {
        var sb = ""
        write(&sb, "\n")
        return sb.jReplace("\r\n", "\n").jReplace("\r", "\n")
    }

    /// Java's `toString()`.
    public func toString() -> String { description }
}

extension String {
    /// `split(String.valueOf(c), -1)` for one UTF-16 unit: every piece, the
    /// empty ones at either end included.
    func jSplitOn(_ c: UInt16) -> [String] {
        var out: [String] = []
        var cur: [UInt16] = []
        for u in utf16 {
            if u == c {
                out.append(String(utf16CodeUnits: cur, count: cur.count))
                cur.removeAll(keepingCapacity: true)
            } else {
                cur.append(u)
            }
        }
        out.append(String(utf16CodeUnits: cur, count: cur.count))
        return out
    }
}
