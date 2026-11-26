import Foundation
import GedcomJSON
import Security

/// Talks to the daemon over its API: finds the running one through
/// `daemon.json`, or starts one ([ensure]). Port of `ged.client.DaemonClient`.
///
/// Used by the shell when it attaches to the daemon and by the desktop app.
/// Calls block (as in Java); run them off the main thread.
///
/// Where Java starts the daemon from its own jar (`java -cp … ged.Main daemon run
/// --background`), the Swift client runs the `gedcom-shell` executable that sits
/// next to the running one (in the app bundle, `Contents/MacOS/gedcom-shell`)
/// with the same arguments. `GEDCOM_SHELL_DAEMON_CMD` replaces that executable
/// with any command line (it is run by `/bin/sh`, with `daemon run --background`
/// appended), e.g. `java -jar /path/to/gedcom-shell.jar`.
public final class DaemonClient: @unchecked Sendable {
    /// A refusal or failure from the daemon, with its HTTP status and the
    /// whole error object (for extras such as `conflict`).
    public struct ApiException: Error, LocalizedError, CustomStringConvertible {
        public let status: Int
        public let message: String
        public let body: JsonObject
        public init(status: Int, message: String, body: JsonObject) {
            self.status = status
            self.message = message
            self.body = body
        }
        public var description: String { message }
        public var errorDescription: String? { message }
    }

    /// Not reaching the daemon, or anything else that isn't an answer from it
    /// (Java's plain `IOException`).
    public struct IOError: Error, LocalizedError, CustomStringConvertible {
        public let message: String
        public init(_ message: String) { self.message = message }
        public var description: String { message }
        public var errorDescription: String? { message }
    }

    public let base: URL
    public let token: String
    public let pid: Int64
    private let session: URLSession

    private init(base: URL, token: String, session: URLSession, pid: Int64) {
        self.base = base
        self.token = token
        self.session = session
        self.pid = pid
    }

    deinit { session.finishTasksAndInvalidate() }

    /// The daemon's own address, such as `http://127.0.0.1:7390/`.
    public var baseString: String { base.absoluteString }

    /// The address that pairs a browser: the web app, with the token in the
    /// part of the address that never leaves the browser (after `#`).
    public func pairingUrl(_ fileId: String?) -> String {
        baseString + "#pair=" + token + (fileId.map { "&open=" + $0 } ?? "")
    }

    /// The daemon that is running now, if any.
    public static func running(_ home: Home) -> DaemonClient? {
        guard let data = FileManager.default.contents(atPath: home.stateFile.path),
              let text = String(data: data, encoding: .utf8),
              let state = try? Json.parseObject(text) else { return nil }
        let scheme = state["scheme"].map(asText) ?? "http"
        let host = state["connect"].map(asText) ?? "127.0.0.1"
        guard let port = state.int("port"), let pid = state.int64("pid") else { return nil }
        guard let session = try? httpSession(scheme, state, home),
              let base = URL(string: scheme + "://" + (host.contains(":") ? "[" + host + "]" : host) + ":" + String(port) + "/"),
              let token = try? home.token() else { return nil }
        let c = DaemonClient(base: base, token: token, session: session, pid: pid)
        guard let ping = try? c.get("ping"), ping.string("app") == "gedcom-shell", ping.int64("pid") == pid else { return nil }
        return c
    }

    /// `String.valueOf` on a JSON value.
    private static func asText(_ v: JsonValue) -> String {
        if case .string(let s) = v { return s }
        return Json.write(v)
    }

    private static func httpSession(_ scheme: String, _ state: JsonObject, _ home: Home) throws -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 3 * 3600
        config.timeoutIntervalForResource = 8 * 3600
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.connectionProxyDictionary = [:]
        var delegate: PinnedTrust?
        if scheme == "https", let ks = state.string("keystore") {
            // trust exactly the daemon's own certificate, whatever name it carries
            let pw = ProcessInfo.processInfo.environment["GEDCOM_SHELL_TLS_PASSWORD"]
                ?? home.settings().getProperty("tls.password") ?? ""
            delegate = PinnedTrust(certificates: try keystoreCertificates(ks, pw))
        }
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    /// The certificates in a PKCS#12 keystore (Java also reads JKS; macOS can't).
    private static func keystoreCertificates(_ path: String, _ password: String) throws -> [Data] {
        if path.lowercased().hasSuffix(".jks") {
            throw IOError("can't read the daemon's certificate: JKS keystores are not supported here; use PKCS12")
        }
        guard let data = FileManager.default.contents(atPath: path) else {
            throw IOError("can't read the daemon's certificate: \(path) is not readable")
        }
        var items: CFArray?
        let status = SecPKCS12Import(data as CFData, [kSecImportExportPassphrase as String: password] as CFDictionary, &items)
        guard status == errSecSuccess, let list = items as? [[String: Any]] else {
            throw IOError("can't read the daemon's certificate: " + (SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"))
        }
        var certs: [Data] = []
        for item in list {
            if let chain = item[kSecImportItemCertChain as String] as? [SecCertificate] {
                certs += chain.map { SecCertificateCopyData($0) as Data }
            }
            if let identity = item[kSecImportItemIdentity as String] {
                var cert: SecCertificate?
                if SecIdentityCopyCertificate(identity as! SecIdentity, &cert) == errSecSuccess, let cert {
                    certs.append(SecCertificateCopyData(cert) as Data)
                }
            }
        }
        return certs
    }

    /// Accepts a server whose certificate is one of ours, by its bytes.
    private final class PinnedTrust: NSObject, URLSessionDelegate, @unchecked Sendable {
        let certificates: [Data]
        init(certificates: [Data]) { self.certificates = certificates }

        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
                  let trust = challenge.protectionSpace.serverTrust else {
                completionHandler(.performDefaultHandling, nil)
                return
            }
            let chain = (SecTrustCopyCertificateChain(trust) as? [SecCertificate]) ?? []
            if let leaf = chain.first, certificates.contains(SecCertificateCopyData(leaf) as Data) {
                completionHandler(.useCredential, URLCredential(trust: trust))
            } else {
                completionHandler(.cancelAuthenticationChallenge, nil)
            }
        }
    }

    /// The command that runs the daemon: `GEDCOM_SHELL_DAEMON_CMD`, or the
    /// `gedcom-shell` executable next to this one, or `gedcom-shell` on the PATH.
    public static func daemonCommand() -> [String] {
        let args = ["daemon", "run", "--background"]
        if let cmd = ProcessInfo.processInfo.environment["GEDCOM_SHELL_DAEMON_CMD"],
           !cmd.trimmingCharacters(in: .whitespaces).isEmpty {
            return ["/bin/sh", "-c", "exec " + cmd + " \"$@\"", "gedcom-shell"] + args
        }
        if let exe = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            let sibling = exe.deletingLastPathComponent().appendingPathComponent("gedcom-shell")
            if FileManager.default.isExecutableFile(atPath: sibling.path) { return [sibling.path] + args }
        }
        return ["/usr/bin/env", "gedcom-shell"] + args
    }

    /// The running daemon, starting one if there is none.
    ///
    /// Throws `IOError` if it didn't come up within `timeout` (the message ends
    /// with the last lines of its log).
    public static func ensure(_ home: Home, timeout: TimeInterval, command: [String]? = nil) throws -> DaemonClient {
        if let found = running(home) { return found }
        try home.create()
        var env = ProcessInfo.processInfo.environment
        // Java passes -Dgedcom.shell.home only when it was given one; the Swift
        // client always names the home, so a daemon of either port (whose defaults
        // differ) writes daemon.json where this client looks for it.
        env["GEDCOM_SHELL_HOME"] = home.dir.path
        let pid = try spawn(command ?? daemonCommand(), env: env, log: home.logFile)
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let found = running(home) { return found }
            var status: Int32 = 0
            if waitpid(pid, &status, WNOHANG) == pid {
                // exited: like Java, only a failure counts (another daemon may have won the race)
                let code = (status & 0x7f) == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
                if code != 0 { throw IOError("the daemon did not start:\n" + logTail(home)) }
            }
            if Date() > deadline {
                throw IOError("the daemon did not answer within \(Int(timeout)) s; see \(home.logFile.path)\n" + logTail(home))
            }
            usleep(100_000)
        }
    }

    /// Starts `command` in its own session (so the terminal's hang-up and Ctrl-C
    /// don't reach it), in the home directory, output appended to `log`.
    private static func spawn(_ command: [String], env: [String: String], log: URL) throws -> pid_t {
        let fd = open(log.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        if fd < 0 { throw IOError("can't write \(log.path): \(String(cString: strerror(errno)))") }
        defer { close(fd) }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, fd, 1)
        posix_spawn_file_actions_adddup2(&actions, fd, 2)
        posix_spawn_file_actions_addchdir_np(&actions, FileManager.default.homeDirectoryForCurrentUser.path)
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        let argv = command.map { strdup($0) } + [nil]
        let envp = env.map { strdup($0.key + "=" + $0.value) } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
        var pid: pid_t = 0
        let rc = posix_spawn(&pid, command[0], &actions, &attr, argv, envp)
        if rc != 0 { throw IOError("can't start the daemon (\(command[0])): \(String(cString: strerror(rc)))") }
        return pid
    }

    private static func logTail(_ home: Home) -> String {
        guard let data = FileManager.default.contents(atPath: home.logFile.path),
              let text = String(data: data, encoding: .utf8) else { return "(no log)" }
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        return lines.suffix(8).joined(separator: "\n")
    }

    // ---- calls -----------------------------------------------------------------

    public func get(_ path: String) throws -> JsonObject {
        try send(request(uri(path), "GET"), timeout: 30)
    }

    /// A GET that may wait a while: the daemon holds `changes` up to a minute.
    /// `cancel` stops it early (Java interrupts the waiting thread), throwing
    /// `IOError("interrupted")`.
    public func getLong(_ path: String, cancel: Cancel? = nil) throws -> JsonObject {
        try send(request(uri(path), "GET"), timeout: 90, cancel: cancel)
    }

    /// Stops a call in flight from another thread.
    public final class Cancel: @unchecked Sendable {
        private let lock = NSLock()
        private var task: URLSessionTask?
        private var cancelled = false

        public init() {}

        public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

        public func cancel() {
            lock.lock()
            cancelled = true
            let t = task
            lock.unlock()
            t?.cancel()
        }

        /// Starts `t` unless already cancelled.
        func attach(_ t: URLSessionTask) {
            lock.lock()
            task = t
            let c = cancelled
            lock.unlock()
            if c { t.cancel() }
        }
    }

    public func post(_ path: String, _ body: JsonObject) throws -> JsonObject {
        var r = request(uri(path), "POST")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(Json.write(JsonValue.object(body)).utf8)
        return try send(r, timeout: 7 * 3600)
    }

    public func delete(_ path: String) throws -> JsonObject {
        try send(request(uri(path), "DELETE"), timeout: 30)
    }

    /// Raw bytes of an address the API gave (a picture), or nil.
    public func bytes(_ absolutePath: String) throws -> Data? {
        guard let url = URL(string: absolutePath, relativeTo: base) else { return nil }
        var r = request(url, "GET")
        r.timeoutInterval = 60
        let (data, response) = try perform(r)
        return response.statusCode == 200 ? data : nil
    }

    private func uri(_ path: String) -> URL {
        URL(string: "api/v1/" + path, relativeTo: base)!.absoluteURL
    }

    private func request(_ url: URL, _ method: String) -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        return r
    }

    /// `a/b` with each part made safe for an address.
    public static func path(_ parts: String...) -> String {
        parts.map(encode).joined(separator: "/")
    }

    /// `URLEncoder.encode(s, UTF_8)` with spaces as `%20`: everything but
    /// letters, digits and `.-*_` is percent-encoded.
    public static func encode(_ s: String) -> String {
        var out = ""
        for b in s.utf8 {
            switch b {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"),
                 UInt8(ascii: "."), UInt8(ascii: "-"), UInt8(ascii: "*"), UInt8(ascii: "_"):
                out.append(Character(Unicode.Scalar(b)))
            default:
                out += String(format: "%%%02X", b)
            }
        }
        return out
    }

    private func send(_ request: URLRequest, timeout: TimeInterval, cancel: Cancel? = nil) throws -> JsonObject {
        var r = request
        r.timeoutInterval = timeout
        let (data, res) = try perform(r, cancel: cancel)
        let status = res.statusCode
        let body: JsonObject
        do {
            body = try Json.parseObject(String(decoding: data, as: UTF8.self))
        } catch {
            throw ApiException(status: status, message: "unreadable reply from the daemon (HTTP \(status))", body: JsonObject())
        }
        if status >= 400 {
            let message = body["error"].map(DaemonClient.asText) ?? "HTTP \(status)"
            throw ApiException(status: status, message: message, body: body)
        }
        return body
    }

    /// One blocking request.
    private func perform(_ request: URLRequest, cancel: Cancel? = nil) throws -> (Data, HTTPURLResponse) {
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: (Data?, URLResponse?, Error?) = (nil, nil, nil)
        let task = session.dataTask(with: request) { d, r, e in
            result = (d, r, e)
            done.signal()
        }
        cancel?.attach(task)
        task.resume()
        done.wait()
        if let e = result.2 {
            if let u = e as? URLError, [.cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet].contains(u.code) {
                throw IOError("the daemon is not running (or not reachable at \(baseString))")
            }
            if let u = e as? URLError, u.code == .cancelled { throw IOError("interrupted") }
            throw IOError((e as NSError).localizedDescription)
        }
        guard let res = result.1 as? HTTPURLResponse else { throw IOError("no reply from the daemon") }
        return (result.0 ?? Data(), res)
    }
}
