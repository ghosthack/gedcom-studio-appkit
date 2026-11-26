import GedcomCore

/// Supplies Tab completions to the [LineEditor].
///
/// Java's functional interface, as a struct around the function.
public struct Completer: @unchecked Sendable {
    private let body: (String, Int) -> Result

    public init(_ body: @escaping (String, Int) -> Result) { self.body = body }

    /// What the word before `cursor` (a UTF-16 offset) in `line` could
    /// become. `start` is where that word begins in `line` (including any
    /// opening quote) and `word` is its text as the shell will read it
    /// (quotes and escapes removed).
    public func complete(_ line: String, _ cursor: Int) -> Result { body(line, cursor) }

    public struct Result {
        public let start: Int
        public let word: String
        public let candidates: [Candidate]
        public init(_ start: Int, _ word: String, _ candidates: [Candidate]) {
            self.start = start
            self.word = word
            self.candidates = candidates
        }
        public static func none(_ cursor: Int) -> Result { Result(cursor, "", []) }
    }

    /// `text` replaces the word; `suffix` follows it once the choice is
    /// unique (`/` to keep walking a path, a space to start the next word).
    /// `display` is how it is listed when there is a choice to make, and
    /// `note` an optional explanation printed after it.
    public struct Candidate: Equatable, CustomStringConvertible {
        public let text: String
        public let suffix: String
        public let display: String
        public let note: String
        public init(_ text: String, _ suffix: String, _ display: String, _ note: String) {
            self.text = text
            self.suffix = suffix
            self.display = display
            self.note = note
        }
        public init(_ text: String, _ suffix: String) { self.init(text, suffix, text + suffix, "") }
        public var description: String { "Candidate[text=\(text), suffix=\(suffix), display=\(display), note=\(note)]" }
    }

    /// Backslash-escapes characters the [Tokenizer] would otherwise read
    /// as quoting, separators or comments.
    public static func escape(_ s: String) -> String {
        var out: [UInt16] = []
        let special = Array(" \t'\"\\;#|<>".utf16)
        for c in s.utf16 {
            if special.contains(c) { out.append(0x5C) }
            out.append(c)
        }
        return String(utf16CodeUnits: out, count: out.count)
    }
}
