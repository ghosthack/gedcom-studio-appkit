import Foundation
import GedcomCore

/// A small readline: reads keys from a terminal already in raw mode and
/// keeps the edited line drawn after the prompt.
///
/// | Key                    | Action                                  |
/// |------------------------|-----------------------------------------|
/// | ↑ / ↓, Ctrl-P / Ctrl-N | previous / next command in history      |
/// | ← / →, Ctrl-B / Ctrl-F | move the cursor                         |
/// | Home / End, Ctrl-A / E | start / end of line                     |
/// | Backspace / Delete     | delete before / under the cursor        |
/// | Ctrl-U / Ctrl-K        | delete to start / end of line           |
/// | Ctrl-W                 | delete the previous word                |
/// | Tab                    | complete the word; list the choices     |
/// | Ctrl-L                 | clear the screen                        |
/// | Ctrl-C                 | discard the line                        |
/// | Ctrl-D                 | end of input on an empty line           |
///
/// Lines wider than the terminal wrap; the editor tracks which row the
/// cursor is on so redraws stay in place.
public final class LineEditor {
    /// How long after Esc the rest of a key sequence may take to arrive.
    private static let ESC_WAIT: TimeInterval = 0.05

    private let input: ByteInput
    private var pushedBack: Int?
    private let out: PrintStream
    private let history: History
    private let columns: () -> Int
    private let completer: Completer? // nil: Tab inserts spaces

    /// Longest list Tab prints; the rest are counted.
    static let MAX_LISTED = 100

    // per-line state
    private var buf: [UInt16] = []
    private var cursor = 0       // index into buf (UTF-16 units, kept on code point boundaries)
    private var histIndex = 0    // == history.size() while editing the new line
    private var draft = ""       // the new line, saved while browsing history
    private var prompt = ""
    private var cursorRow = 0    // terminal row of the cursor, relative to the prompt's first row

    public init(_ input: ByteInput, _ out: PrintStream, _ history: History, _ columns: @escaping () -> Int, _ completer: Completer? = nil) {
        self.input = input
        self.out = out
        self.history = history
        self.columns = columns
        self.completer = completer
    }

    private func read() -> Int {
        if let b = pushedBack { pushedBack = nil; return b }
        return input.read()
    }

    private func available() -> Int { (pushedBack == nil ? 0 : 1) + input.available() }

    private var text: String { String(utf16CodeUnits: buf, count: buf.count) }

    /// Returns the line (without newline), `""` after Ctrl-C, or `nil` at
    /// end of input. The line is added to history.
    public func readLine(_ prompt: String) -> String? {
        self.prompt = prompt
        buf.removeAll()
        cursor = 0
        histIndex = history.size()
        draft = ""
        cursorRow = 0
        out.print(prompt)
        out.flush()

        while true {
            let b = read()
            switch b {
            case -1:
                if buf.isEmpty { return finish(nil) }
                return finish(text)
            case 13, 10:
                let line = text
                history.add(line)
                return finish(line)
            case 3: // Ctrl-C
                moveToEnd()
                out.print("^C")
                return finish("")
            case 4: // Ctrl-D
                if buf.isEmpty { return finish(nil) }
                deleteForward()
            case 1: setCursor(0)                        // Ctrl-A
            case 5: setCursor(buf.count)                // Ctrl-E
            case 2: setCursor(prevBoundary(cursor))     // Ctrl-B
            case 6: setCursor(nextBoundary(cursor))     // Ctrl-F
            case 16: recall(-1)                         // Ctrl-P
            case 14: recall(+1)                         // Ctrl-N
            case 127, 8: deleteBackward()               // Backspace
            case 11: edit { buf.removeSubrange(cursor...) }                         // Ctrl-K
            case 21: edit { buf.removeSubrange(0..<cursor); cursor = 0 }            // Ctrl-U
            case 23: edit { deleteWord() }                                          // Ctrl-W
            case 12: out.print("\u{1B}[H\u{1B}[2J"); cursorRow = 0; redraw()       // Ctrl-L
            case 27: escape()
            case 9:
                if completer == nil { insert(Array("  ".utf16)) } else { complete() }
            default:
                if b >= 0x20 { insert(decodeUtf8(b)) }
            }
        }
    }

    private func finish(_ line: String?) -> String? {
        moveToEnd()
        out.print("\r\n")
        out.flush()
        return line
    }

    // ---- key handling -----------------------------------------------------

    /// ESC [ A, ESC O A (application mode), ESC [ 3 ~, ESC [ 1 ; 5 C ...
    private func escape() {
        // Esc on its own sends nothing more, and reading on would take the next
        // key typed for part of a sequence. A key sequence follows at once, though
        // over a slow link (ssh) not always in the same packet: give it a moment.
        let until = Date().addingTimeInterval(LineEditor.ESC_WAIT)
        while available() == 0 {
            if Date() >= until { return }
            Thread.sleep(forTimeInterval: 0.002)
        }
        let b = read()
        if b != 0x5B && b != 0x4F { return } // Alt-key: ignore
        var p = ""
        var c = read()
        while c >= 0 && (c >= 0x30 && c <= 0x39 || c == 0x3B) {
            p.unicodeScalars.append(Unicode.Scalar(UInt8(c)))
            c = read()
        }
        switch c {
        case 0x41: recall(-1)
        case 0x42: recall(+1)
        case 0x43: setCursor(p.hasSuffix(";5") || p.hasSuffix(";3") ? wordRight() : nextBoundary(cursor))
        case 0x44: setCursor(p.hasSuffix(";5") || p.hasSuffix(";3") ? wordLeft() : prevBoundary(cursor))
        case 0x48: setCursor(0)
        case 0x46: setCursor(buf.count)
        case 0x7E:
            switch p {
            case "1", "7": setCursor(0)
            case "4", "8": setCursor(buf.count)
            case "3": deleteForward()
            default: break
            }
        default: break
        }
    }

    /// Tab: a single candidate replaces the word (plus `/` or a space);
    /// several extend it as far as they agree, and when they don't agree
    /// any further they are listed under the prompt.
    private func complete() {
        let r = completer!.complete(text, cursor)
        let cands = r.candidates
        if cands.isEmpty {
            out.print("\u{07}")
            out.flush()
            return
        }
        if cands.count == 1 {
            let c = cands[0]
            replaceWord(r.start, Completer.escape(c.text))
            if !c.suffix.isEmpty {
                let s = Array(c.suffix.utf16)
                if cursor + s.count <= buf.count && Array(buf[cursor..<(cursor + s.count)]) == s { setCursor(cursor + s.count) }
                else { insert(s) }
            }
            return
        }
        let common = LineEditor.commonPrefix(cands.map { $0.text })
        if common.jLength > r.word.jLength && common.jStartsWithIgnoreCase(r.word) {
            replaceWord(r.start, Completer.escape(common))
        } else {
            list(cands)
        }
    }

    private func replaceWord(_ start: Int, _ t: String) {
        let u = Array(t.utf16)
        buf.replaceSubrange(start..<cursor, with: u)
        cursor = start + u.count
        redraw()
    }

    /// Case-insensitive common prefix, spelled as in the first string.
    private static func commonPrefix(_ texts: [String]) -> String {
        let first = Array(texts[0].utf16)
        var n = first.count
        for t in texts {
            let u = Array(t.utf16)
            var i = 0
            while i < n && i < u.count && JChar.toLower(first[i]) == JChar.toLower(u[i]) { i += 1 }
            n = i
        }
        if n > 0 && n < first.count && JChar.isHighSurrogate(first[n - 1]) { n -= 1 }
        return String(utf16CodeUnits: Array(first[0..<n]), count: n)
    }

    /// Prints the candidates in columns (one per line when they carry
    /// notes) below the line, then draws the prompt again.
    private func list(_ cands: [Completer.Candidate]) {
        moveToEnd()
        out.print("\r\n")
        let cols = self.cols()
        let shown = Array(cands.prefix(LineEditor.MAX_LISTED))
        let notes = shown.contains { !$0.note.isEmpty }
        let width = (shown.map { Style.width($0.display) }.max() ?? 0) + 2
        if notes {
            for c in shown { out.print((c.note.isEmpty ? c.display : Style.pad(c.display, width) + c.note) + "\r\n") }
        } else {
            let perRow = max(1, cols / width)
            let rows = (shown.count + perRow - 1) / perRow
            for row in 0..<rows {
                var line = ""
                for col in 0..<perRow {
                    let i = col * rows + row
                    if i < shown.count { line += Style.pad(shown[i].display, width) }
                }
                out.print(line.jStripTrailing() + "\r\n")
            }
        }
        if cands.count > shown.count { out.print("… " + String(cands.count - shown.count) + " more\r\n") }
        cursorRow = 0
        redraw()
    }

    private func decodeUtf8(_ first: Int) -> [UInt16] {
        let extra = first >= 0xF0 ? 3 : first >= 0xE0 ? 2 : first >= 0xC0 ? 1 : 0
        if first >= 0x80 && extra == 0 { return [0xFFFD] }
        var bytes = [UInt8(first)]
        for _ in 0..<extra {
            let b = read()
            if b < 0 { break }
            if b & 0xC0 != 0x80 {
                // not a continuation byte: the character was cut short, and this is the next key
                pushedBack = b
                return [0xFFFD]
            }
            bytes.append(UInt8(b))
        }
        return Array(String(decoding: bytes, as: UTF8.self).utf16)
    }

    private func recall(_ direction: Int) {
        let target = histIndex + direction
        if target < 0 || target > history.size() { return }
        if histIndex == history.size() { draft = text }
        histIndex = target
        let t = target == history.size() ? draft : history.get(target)
        buf = Array(t.utf16)
        cursor = buf.count
        redraw()
    }

    private func insert(_ s: [UInt16]) {
        buf.insert(contentsOf: s, at: cursor)
        cursor += s.count
        redraw()
    }

    private func deleteBackward() {
        if cursor == 0 { return }
        let from = prevBoundary(cursor)
        edit { buf.removeSubrange(from..<cursor); cursor = from }
    }

    private func deleteForward() {
        if cursor >= buf.count { return }
        let to = nextBoundary(cursor)
        edit { buf.removeSubrange(cursor..<to) }
    }

    private func deleteWord() {
        let from = wordLeft()
        buf.removeSubrange(from..<cursor)
        cursor = from
    }

    private func wordLeft() -> Int {
        var i = cursor
        while i > 0 && buf[i - 1] == 0x20 { i -= 1 }
        while i > 0 && buf[i - 1] != 0x20 { i -= 1 }
        return i
    }

    private func wordRight() -> Int {
        var i = cursor
        while i < buf.count && buf[i] == 0x20 { i += 1 }
        while i < buf.count && buf[i] != 0x20 { i += 1 }
        return i
    }

    private func prevBoundary(_ i: Int) -> Int {
        if i == 0 { return 0 }
        return i >= 2 && JChar.isLowSurrogate(buf[i - 1]) && JChar.isHighSurrogate(buf[i - 2]) ? i - 2 : i - 1
    }

    private func nextBoundary(_ i: Int) -> Int {
        if i >= buf.count { return buf.count }
        return i + 1 < buf.count && JChar.isHighSurrogate(buf[i]) && JChar.isLowSurrogate(buf[i + 1]) ? i + 2 : i + 1
    }

    private func edit(_ change: () -> Void) {
        change()
        redraw()
    }

    private func setCursor(_ i: Int) {
        if i == cursor { return }
        cursor = i
        placeCursor()
    }

    // ---- drawing ----------------------------------------------------------

    private func cols() -> Int { max(10, columns()) }

    /// Repaints prompt + buffer from the prompt's first row.
    private func redraw() {
        let cols = self.cols()
        if cursorRow > 0 { out.print("\u{1B}[" + String(cursorRow) + "A") }
        out.print("\r\u{1B}[J")
        out.print(prompt)
        out.print(text)
        let end = cells(buf.count, cols)
        // At an exact multiple of the width the terminal defers wrapping;
        // force it so the cursor really is on the next row.
        if end > 0 && end % cols == 0 { out.print("\r\n") }
        cursorRow = end / cols
        placeCursor()
    }

    /// Moves the terminal cursor from wherever it is (row `cursorRow`) to
    /// the position of `cursor` in the buffer.
    private func placeCursor() {
        let cols = self.cols()
        let at = cells(cursor, cols)
        let row = at / cols
        let col = at % cols
        if row < cursorRow { out.print("\u{1B}[" + String(cursorRow - row) + "A") }
        if row > cursorRow { out.print("\u{1B}[" + String(row - cursorRow) + "B") }
        out.print("\r")
        if col > 0 { out.print("\u{1B}[" + String(col) + "C") }
        cursorRow = row
        out.flush()
    }

    /// Screen cells from the start of the prompt to position `upTo` of the
    /// buffer. A double-width character that doesn't fit at the end of a row
    /// is moved whole to the next one, leaving a blank cell behind.
    private func cells(_ upTo: Int, _ cols: Int) -> Int {
        var at = Style.width(prompt)
        var i = 0
        while i < upTo {
            let n = nextBoundary(i)
            let w = Style.width(String(utf16CodeUnits: Array(buf[i..<n]), count: n - i))
            if w > 1 && at % cols + w > cols { at += cols - at % cols }
            at += w
            i = n
        }
        return at
    }

    private func moveToEnd() {
        cursor = buf.count
        placeCursor()
    }
}
