import Foundation
import GedcomCore

/// Where the REPL gets its lines. Returns `nil` at end of input.
///
/// Java's functional interface, as a struct around the function.
public struct LineInput {
    private let body: (String) throws -> String?

    public init(_ body: @escaping (String) throws -> String?) { self.body = body }

    public func readLine(_ prompt: String) throws -> String? { try body(prompt) }

    /// Piped or redirected input (standard input): no prompt, no editing.
    public static func standardInput() -> LineInput {
        LineInput { _ in Swift.readLine(strippingNewline: true) }
    }

    /// Lines from a list (for tests and scripts).
    public static func of(_ lines: [String]) -> LineInput {
        var rest = lines[...]
        return LineInput { _ in rest.popFirst() }
    }

    /// An interactive prompt with history (↑/↓), Tab completion and line
    /// editing; history is kept in `historyFile` across sessions. Puts the
    /// terminal in raw mode only while a line is being read, so command
    /// output and `edit`'s external editor see a normal terminal. (Java
    /// shells out to `stty`; this uses termios directly.)
    public static func terminal(_ historyFile: String?, _ out: PrintStream, _ completer: Completer?) -> LineInput {
        if !Tty.available() {
            return LineInput { prompt in
                out.print(prompt)
                out.flush()
                return Swift.readLine(strippingNewline: true)
            }
        }
        let history = History(historyFile)
        var cols = 80
        let editor = LineEditor(FileInput(), out, history, { cols }, completer)
        return LineInput { prompt in
            cols = Tty.columns()
            let saved = Tty.enterRaw()
            defer { Tty.restore(saved) }
            return editor.readLine(prompt)
        }
    }

    /// Terminal mode switching on standard input.
    public enum Tty {
        static func available() -> Bool { isatty(STDIN_FILENO) != 0 }

        /// Raw-ish mode: no line buffering, no echo, Ctrl-C/Ctrl-Z/Ctrl-S
        /// delivered as keys. Output processing stays on, so `\n` still
        /// returns the carriage for normal printing.
        static func enterRaw() -> termios? {
            var saved = termios()
            guard tcgetattr(STDIN_FILENO, &saved) == 0 else { return nil }
            var raw = saved
            raw.c_lflag &= ~tcflag_t(ICANON | ECHO | ISIG | IEXTEN)
            raw.c_iflag &= ~tcflag_t(IXON)
            withUnsafeMutablePointer(to: &raw.c_cc) { p in
                p.withMemoryRebound(to: cc_t.self, capacity: Int(NCCS)) { cc in
                    cc[Int(VMIN)] = 1
                    cc[Int(VTIME)] = 0
                }
            }
            tcsetattr(STDIN_FILENO, TCSANOW, &raw)
            return saved
        }

        static func restore(_ saved: termios?) {
            guard var s = saved else { return }
            tcsetattr(STDIN_FILENO, TCSANOW, &s)
        }

        static func columns() -> Int {
            var ws = winsize()
            if ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == 0 && ws.ws_col > 0 { return Int(ws.ws_col) }
            if let env = ProcessInfo.processInfo.environment["COLUMNS"], let n = Int(env) { return n }
            return 80
        }
    }
}
