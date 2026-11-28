import Foundation

/// Lets the user change a text file. Returns false if they cancelled.
///
/// Java's functional interface, as a struct around the function:
/// `Editor { file in … }`.
public struct Editor: @unchecked Sendable {
    private let body: (String) throws -> Bool

    public init(_ body: @escaping (String) throws -> Bool) { self.body = body }

    public func edit(_ file: String) throws -> Bool { try body(file) }

    /// Runs `$VISUAL`, else `$EDITOR`, else `vi`, attached to the terminal.
    /// The variable may include arguments, e.g. `EDITOR="code --wait"`. A
    /// non-zero exit status (`:cq` in vi) cancels.
    public static func external() -> Editor {
        Editor { file in
            if isatty(STDIN_FILENO) == 0 || isatty(STDOUT_FILENO) == 0 {
                throw IllegalStateException("no terminal to run an editor in; pass FIELD=VALUE instead (see: help edit)")
            }
            // "$0" keeps the path safe from word splitting; the editor
            // string itself is split by sh, so arguments in it work.
            let argv = ["/bin/sh", "-c", command() + " \"$0\"", file]
            var pid: pid_t = 0
            let cargs = argv.map { strdup($0) } + [nil]
            defer { cargs.forEach { free($0) } }
            let rc = posix_spawn(&pid, "/bin/sh", nil, nil, cargs, environ)
            if rc != 0 { throw IOException("can't run " + command() + ": " + String(cString: strerror(rc))) }
            var status: Int32 = 0
            while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
            return (status & 0x7F) == 0 && ((status >> 8) & 0xFF) == 0
        }
    }

    public static func command() -> String {
        let env = ProcessInfo.processInfo.environment
        for name in ["VISUAL", "EDITOR"] {
            if let v = env[name], !v.jIsBlank { return v.jStrip() }
        }
        return "vi"
    }
}
