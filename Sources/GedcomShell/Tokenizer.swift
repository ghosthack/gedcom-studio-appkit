import GedcomCore

/// POSIX-ish word splitting: whitespace separates words, `'...'` and
/// `"..."` quote, `\` escapes, `;` separates commands, `#` starts a comment.
public enum Tokenizer {
    /// Splits a line into commands, each a list of words.
    public static func split(_ line: String) throws -> [[String]] {
        var commands: [[String]] = []
        var words: [String] = []
        var word: [UInt16] = []
        var inWord = false
        var quote: UInt16 = 0
        let u = Array(line.utf16)
        func text() -> String { String(utf16CodeUnits: word, count: word.count) }
        var i = 0
        while i < u.count {
            let c = u[i]
            if quote != 0 {
                if c == quote { quote = 0 }
                else if c == 0x5C && quote == 0x22 && i + 1 < u.count { i += 1; word.append(u[i]) }
                else { word.append(c) }
            } else if c == 0x27 || c == 0x22 {
                quote = c
                inWord = true
            } else if c == 0x5C && i + 1 < u.count {
                i += 1
                word.append(u[i])
                inWord = true
            } else if JChar.isWhitespace(c) || c == 0x3B {
                if inWord { words.append(text()) }
                word.removeAll()
                inWord = false
                if c == 0x3B && !words.isEmpty {
                    commands.append(words)
                    words.removeAll()
                }
            } else if c == 0x23 && !inWord {
                break
            } else if c == 0x7C || c == 0x3E || c == 0x3C {
                throw CommandException("pipes and redirection aren't supported (quote " + String(utf16CodeUnits: [c], count: 1) + " to use it literally)")
            } else {
                word.append(c)
                inWord = true
            }
            i += 1
        }
        if quote != 0 { throw CommandException("unterminated " + String(utf16CodeUnits: [quote], count: 1) + " quote") }
        if inWord { words.append(text()) }
        if !words.isEmpty { commands.append(words) }
        return commands
    }
}
