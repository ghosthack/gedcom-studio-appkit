import Foundation
import Security

/// The daemon's state directory, `~/.gedcom-shell-swift` unless
/// `GEDCOM_SHELL_HOME` (or `Home.homeOverride`, Java's `-Dgedcom.shell.home`)
/// says otherwise. Port of `ged.daemon.Home`; the Swift port keeps its own
/// default directory so it never touches the Java install's `~/.gedcom-shell`.
///
/// | file | what |
/// |---|---|
/// | `token` | the secret every client sends (owner-only permissions) |
/// | `daemon.properties` | settings: `port`, `bind`, `tls.keystore`, `tls.password` |
/// | `daemon.lock` | held by the running daemon; the OS frees it if the daemon dies |
/// | `daemon.json` | where the running daemon listens, for clients to find it |
/// | `daemon.log` | its output when it runs in the background |
/// | `recent.json` | files opened lately, so their addresses keep working |
/// | `recovery/` | copies of unsaved edits, written if the daemon is stopped with them |
public struct Home: Equatable, Sendable {
    public let dir: URL

    public init(_ dir: URL) { self.dir = dir.standardizedFileURL }
    public init(path: String) { self.init(URL(fileURLWithPath: (path as NSString).expandingTildeInPath)) }

    /// The name of the default directory under the user's home.
    public static let defaultDirName = ".gedcom-shell-swift"

    /// Set by a process that wants a home other than the environment's (Java's
    /// `-Dgedcom.shell.home` system property). Wins over `GEDCOM_SHELL_HOME`.
    nonisolated(unsafe) public static var homeOverride: String?

    public static func fromEnvironment() -> Home {
        if let prop = homeOverride, !prop.trimmingCharacters(in: .whitespaces).isEmpty { return Home(path: prop) }
        if let env = ProcessInfo.processInfo.environment["GEDCOM_SHELL_HOME"], !env.trimmingCharacters(in: .whitespaces).isEmpty {
            return Home(path: env)
        }
        return Home(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(defaultDirName))
    }

    public var tokenFile: URL { dir.appendingPathComponent("token") }
    public var lockFile: URL { dir.appendingPathComponent("daemon.lock") }
    public var stateFile: URL { dir.appendingPathComponent("daemon.json") }
    public var logFile: URL { dir.appendingPathComponent("daemon.log") }
    public var recentFile: URL { dir.appendingPathComponent("recent.json") }
    public var settingsFile: URL { dir.appendingPathComponent("daemon.properties") }
    public var recoveryDir: URL { dir.appendingPathComponent("recovery") }

    /// Creates the directory, readable only by its owner.
    public func create() throws {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue { return }
        try FileManager.default.createDirectory(at: dir.deletingLastPathComponent(), withIntermediateDirectories: true)
        if mkdir(dir.path, 0o700) != 0 && errno != EEXIST {
            // EEXIST: made meanwhile by another process
            throw HomeError.io("can't create \(dir.path): \(String(cString: strerror(errno)))")
        }
    }

    /// The token, made on first use. It stays the same across restarts so
    /// paired browsers and apps keep working; [rotateToken] replaces it.
    public func token() throws -> String {
        if let data = FileManager.default.contents(atPath: tokenFile.path),
           let text = String(data: data, encoding: .utf8) {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.utf16.count >= 32 { return t }
        }
        return try rotateToken()
    }

    @discardableResult
    public func rotateToken() throws -> String {
        try create()
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw HomeError.io("no random bytes for the token")
        }
        let token = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        try writePrivate(tokenFile, token + "\n")
        return token
    }

    /// Writes `text` atomically to a file only its owner can read.
    public func writePrivate(_ file: URL, _ text: String) throws {
        try create()
        var template = Array(dir.appendingPathComponent("." + file.lastPathComponent + "XXXXXX.tmp").path.utf8CString)
        let fd = mkstemps(&template, 4)  // made with 0600
        if fd < 0 { throw HomeError.io("can't write \(file.path): \(String(cString: strerror(errno)))") }
        let tmp = String(cString: template)
        defer { unlink(tmp) }
        let data = Array(text.utf8)
        var off = 0
        while off < data.count {
            let n = data[off...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if n < 0 { close(fd); throw HomeError.io("can't write \(file.path): \(String(cString: strerror(errno)))") }
            off += n
        }
        close(fd)
        if rename(tmp, file.path) != 0 { throw HomeError.io("can't write \(file.path): \(String(cString: strerror(errno)))") }
    }

    /// `daemon.properties`, or no settings if it is missing or unreadable.
    public func settings() -> Properties {
        guard let data = FileManager.default.contents(atPath: settingsFile.path),
              let text = String(data: data, encoding: .utf8) else { return Properties() }
        return Properties.load(text)
    }
}

public enum HomeError: Error, LocalizedError, CustomStringConvertible {
    case io(String)
    public var description: String { if case .io(let m) = self { return m }; return "" }
    public var errorDescription: String? { description }
}

/// `java.util.Properties` as `Properties.load(Reader)` reads it: `key=value`,
/// `key:value` or `key value`, `#`/`!` comments, `\` line continuations and
/// escapes (`\t \n \r \f \uXXXX`, anything else stands for itself).
public struct Properties: Equatable, Sendable {
    public private(set) var values: [String: String] = [:]

    public init(_ values: [String: String] = [:]) { self.values = values }

    public func getProperty(_ key: String) -> String? { values[key] }
    public func getProperty(_ key: String, _ defaultValue: String) -> String { values[key] ?? defaultValue }
    public mutating func setProperty(_ key: String, _ value: String) { values[key] = value }
    public subscript(key: String) -> String? { values[key] }

    public static func load(_ text: String) -> Properties {
        var p = Properties()
        // natural lines → logical lines
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var i = 0
        while i < lines.count {
            var line = lines[i].drop(while: { $0 == " " || $0 == "\t" || $0 == "\u{c}" })
            i += 1
            if line.isEmpty || line.first == "#" || line.first == "!" { continue }
            var logical = String(line)
            while endsWithOddBackslashes(logical) && i <= lines.count {
                logical.removeLast()
                if i == lines.count { break }
                line = lines[i].drop(while: { $0 == " " || $0 == "\t" || $0 == "\u{c}" })
                i += 1
                logical += line
            }
            let (k, v) = split(logical)
            p.values[unescape(k)] = unescape(v)
        }
        return p
    }

    private static func endsWithOddBackslashes(_ s: String) -> Bool {
        var n = 0
        for c in s.reversed() { if c == "\\" { n += 1 } else { break } }
        return n % 2 == 1
    }

    private static func split(_ s: String) -> (String, String) {
        let chars = Array(s)
        var i = 0
        var key = ""
        while i < chars.count {
            let c = chars[i]
            if c == "\\" && i + 1 < chars.count { key.append(c); key.append(chars[i + 1]); i += 2; continue }
            if c == "=" || c == ":" || c == " " || c == "\t" || c == "\u{c}" { break }
            key.append(c)
            i += 1
        }
        // skip whitespace, then one separator, then whitespace
        while i < chars.count && (chars[i] == " " || chars[i] == "\t" || chars[i] == "\u{c}") { i += 1 }
        if i < chars.count && (chars[i] == "=" || chars[i] == ":") { i += 1 }
        while i < chars.count && (chars[i] == " " || chars[i] == "\t" || chars[i] == "\u{c}") { i += 1 }
        return (key, String(chars[i...]))
    }

    private static func unescape(_ s: String) -> String {
        guard s.contains("\\") else { return s }
        var out = String.UnicodeScalarView()
        let u = Array(s.unicodeScalars)
        var i = 0
        while i < u.count {
            let c = u[i]
            i += 1
            if c != "\\" || i >= u.count { out.append(c); continue }
            let e = u[i]
            i += 1
            switch e {
            case "t": out.append("\t")
            case "n": out.append("\n")
            case "r": out.append("\r")
            case "f": out.append("\u{c}")
            case "u":
                let hex = String(String.UnicodeScalarView(u[i..<min(i + 4, u.count)]))
                if let v = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(v) { out.append(scalar) }
                i += 4
            default: out.append(e)
            }
        }
        return String(out)
    }
}
