import CommonCrypto
import Foundation
import GedcomClient
import GedcomCore
import GedcomJSON
import GedcomShell
import Network
import Security

/// The daemon: one process that holds the open GEDCOM files and serves them
/// over HTTP to the shell, the web app and the desktop app.
///
/// - **One at a time.** It holds `daemon.lock` (an OS lock, freed if the
///   process dies) for its whole life; a second one exits at once.
/// - **Found by clients** through `daemon.json`: its port, address and pid.
/// - **Token always.** Every API call needs `Authorization: Bearer TOKEN`,
///   even from this computer: `tailscale serve` and other proxies make
///   remote requests look local. Only `/api/v1/ping`, the web app's own
///   files and signed picture addresses go without it.
/// - **Nothing lost.** Stopped with unsaved edits (`stop` with force, or a
///   signal), it writes them to `recovery/` first.
///
/// Port of `ged.daemon.Server`. The JDK's `HttpServer` becomes [HttpServer]
/// on Network.framework, `FileChannel.tryLock` becomes `flock`, the JVM's
/// shutdown hook becomes handlers for SIGTERM, SIGINT and SIGHUP, and TLS takes
/// a PKCS#12 keystore only (macOS has no reader for Java's JKS).
public final class Server: @unchecked Sendable {
    /// The Swift port's default port (Java's is 7380), so both can run at once.
    public static let DEFAULT_PORT = 7390
    /// The version of gedcom-shell this port follows (Java reads it from the jar).
    public static let VERSION = "0.1.0-SNAPSHOT"

    /// Where and how to listen. `bind` is an address (`127.0.0.1`,
    /// `0.0.0.0`, a Tailscale address); `keystore` turns on HTTPS.
    public struct Config: Sendable {
        public var bind: String
        public var port: Int
        public var keystore: String?
        public var keystorePassword: String?
        public var webDir: String?

        public init(_ bind: String, _ port: Int, _ keystore: String? = nil, _ keystorePassword: String? = nil, _ webDir: String? = nil) {
            self.bind = bind
            self.port = port
            self.keystore = keystore
            self.keystorePassword = keystorePassword
            self.webDir = webDir
        }

        public static func of(_ home: Home) -> Config {
            let s = home.settings()
            let port = Int32(s.getProperty("port", String(DEFAULT_PORT)).jStrip()).map(Int.init) ?? DEFAULT_PORT
            let ks = s.getProperty("tls.keystore").flatMap { $0.jIsBlank ? nil : Api.expandHome($0.jStrip()) }
            let pw = ProcessInfo.processInfo.environment["GEDCOM_SHELL_TLS_PASSWORD"] ?? s.getProperty("tls.password")
            return Config(s.getProperty("bind", "127.0.0.1").jStrip(), port, ks, pw, nil)
        }

        var tls: Bool { keystore != nil }
    }

    private let home: Home
    private let config: Config
    private let log: PrintStream
    public let token: String
    private let signingKey: [UInt8]
    private let workspace: Workspace
    private let sessions = ShellSessions()
    private let state = NSCondition()
    private var isStopped = false
    private var stopping = false
    private var http: HttpServer?
    private var lockFd: Int32 = -1
    private var api: Api?
    public private(set) var port = 0

    public init(_ home: Home, _ config: Config, _ log: PrintStream) throws {
        self.home = home
        self.config = config
        self.log = log
        self.token = try home.token()
        self.signingKey = Server.sha256(Array(("pictures:" + token).utf8))
        self.workspace = Workspace(home)
    }

    /// Takes the lock and starts listening. Returns false, having done
    /// nothing, if another daemon has the lock.
    ///
    /// Throws if the port can't be had.
    public func start() throws -> Bool {
        try home.create()
        let fd = open(home.lockFile.path, O_CREAT | O_WRONLY | O_CLOEXEC, 0o666)
        if fd < 0 { throw IOException(home.lockFile.path + ": " + String(cString: strerror(errno))) }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return false
        }
        lockFd = fd
        do {
            let server = try HttpServer(bind: config.bind, port: config.port, tls: config.tls ? try tlsOptions() : nil) { [weak self] r in
                guard let self else { return HttpResponse(status: 503) }
                return self.exchange(r)
            }
            try server.start()
            http = server
            port = server.port
        } catch {
            releaseLock()
            throw error
        }
        // a new one each start: revisions start over with the daemon, and clients must know
        var random = [UInt8](repeating: 0, count: 8)
        _ = SecRandomCopyBytes(kSecRandomDefault, random.count, &random)
        let instance = random.map { String(format: "%02x", $0) }.joined()
        let about = Json.obj("app", "gedcom-shell", "api", Api.VERSION, "version", Server.VERSION, "instance", instance,
                             "pid", Int64(getpid()), "started", Server.instantNow(),
                             "bind", config.bind, "port", port, "scheme", config.tls ? "https" : "http",
                             "home", home.dir.path)
        api = Api(workspace, sessions, { [weak self] in self?.sign($0) ?? $0 }, { [weak self] in self?.stop() }, about)
        var daemonState = about
        daemonState.put("connect", connectHost())
        if let k = config.keystore { daemonState.put("keystore", Server.absolute(k)) }
        try home.writePrivate(home.stateFile, Json.write(JsonValue.object(daemonState)) + "\n")
        ShutdownHook.add(self)
        log.println("gedcom-shell daemon " + Server.VERSION + " listening on " + url() + " (pid \(getpid()))")
        if !Server.isLoopback(config.bind) && !config.tls {
            log.println("note: listening beyond this computer without TLS. Over Tailscale the traffic is encrypted;"
                + " on other networks set tls.keystore (see docs/daemon.md).")
        }
        return true
    }

    /// The address clients on this computer use.
    private func connectHost() -> String {
        let b = config.bind
        if b == "0.0.0.0" || b == "::" || b == "[::]" || Server.isLoopback(b) { return "127.0.0.1" }
        return b
    }

    /// `InetAddress.getByName(host).isLoopbackAddress()`: the first address the
    /// name resolves to is 127.0.0.0/8 or ::1.
    static func isLoopback(_ hostIn: String) -> Bool {
        var host = hostIn
        if host.hasPrefix("[") && host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if host.isEmpty { return true } // Java: an empty name is the loopback address
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else { return false }
        defer { freeaddrinfo(res) }
        guard let sa = first.pointee.ai_addr else { return false }
        if first.pointee.ai_family == AF_INET {
            return sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) >> 24 == 127 }
        }
        if first.pointee.ai_family == AF_INET6 {
            return sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { p in
                var a = p.pointee.sin6_addr
                return withUnsafeBytes(of: &a) { b in b.prefix(15).allSatisfy { $0 == 0 } && b[15] == 1 }
            }
        }
        return false
    }

    public func url() -> String {
        (config.tls ? "https" : "http") + "://" + connectHost() + ":" + String(port) + "/"
    }

    /// Waits until the daemon stops.
    public func await() {
        state.lock()
        while !isStopped { state.wait() }
        state.unlock()
    }

    /// Stops listening, saves recovery copies of unsaved edits, and lets
    /// the next daemon start. Safe to call more than once.
    public func stop() {
        state.lock()
        if stopping {
            // another call is at it: let this one return once it is done, so a
            // caller can start the next daemon right after (Java returns at once)
            while !isStopped { state.wait() }
            state.unlock()
            return
        }
        stopping = true
        state.unlock()
        defer {
            releaseLock()
            ShutdownHook.remove(self)
            state.lock()
            isStopped = true
            state.broadcast()
            state.unlock()
        }
        http?.stop(1)
        let copies = workspace.recover()
        for c in copies { log.println("unsaved edits written to " + c) }
        // only ours: a newer daemon may have written its own
        if let data = FileManager.default.contents(atPath: home.stateFile.path) {
            let text = String(decoding: data, as: UTF8.self)
            if text.contains("\"pid\":\(getpid()),") { unlink(home.stateFile.path) }
        }
        log.println("gedcom-shell daemon stopped")
    }

    private func releaseLock() {
        if lockFd >= 0 {
            flock(lockFd, LOCK_UN)
            close(lockFd)
            lockFd = -1
        }
    }

    /// The keystore as Network.framework's TLS options. Only PKCS#12: Java
    /// also reads JKS keystores, which nothing on macOS can (convert one with
    /// `keytool -importkeystore -deststoretype PKCS12`).
    private func tlsOptions() throws -> NWProtocolTLS.Options {
        let ks = config.keystore!
        if ks.lowercased().hasSuffix(".jks") {
            throw IOException("can't use \(ks) for TLS: JKS keystores are not supported by this daemon; convert it to PKCS12 with "
                + "keytool -importkeystore -srckeystore \(ks) -destkeystore daemon.p12 -deststoretype PKCS12")
        }
        guard let data = FileManager.default.contents(atPath: ks) else { throw IOException(ks) }
        var options: [String: Any] = [kSecImportExportPassphrase as String: config.keystorePassword ?? ""]
        if #available(macOS 15.0, *) { options[kSecImportToMemoryOnly as String] = true }
        var items: CFArray?
        let status = SecPKCS12Import(data as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess, let list = items as? [[String: Any]] else {
            let why = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
            throw IOException("can't use \(ks) for TLS: \(why)")
        }
        guard let found = list.lazy.compactMap({ $0[kSecImportItemIdentity as String] }).first,
              let identity = sec_identity_create(found as! SecIdentity) else {
            throw IOException("can't use \(ks) for TLS: it holds no private key with its certificate")
        }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, identity)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        return tls
    }

    // ---- requests ------------------------------------------------------------

    private func exchange(_ r: HttpRequest) -> HttpResponse {
        var res: HttpResponse
        do {
            res = r.rawPath.hasPrefix("/api/") ? try api(r) : try staticFile(r, r.rawPath)
        } catch {
            log.println("error serving " + r.uri + ": " + String(describing: error))
            res = Server.json(500, Server.error("internal error"))
        }
        res.headers.insert(contentsOf: [("X-Content-Type-Options", "nosniff"), ("Referrer-Policy", "no-referrer"),
                                        ("X-Frame-Options", "DENY")], at: 0)
        if r.method == "HEAD" { res.headOnly = true }
        return res
    }

    private func api(_ ex: HttpRequest) throws -> HttpResponse {
        let rawPath = ex.rawPath
        var segments: [String] = []
        for s in rawPath.dropFirst().split(separator: "/", omittingEmptySubsequences: true) {
            segments.append(try Server.urlDecode(String(s)))
        }
        // api, v1, ...
        if segments.count < 2 || segments[1] != "v\(Api.VERSION)" {
            return Server.json(404, Server.error("this daemon speaks /api/v\(Api.VERSION)"))
        }
        let path = Array(segments[2...])
        let query = try Server.query(ex.rawQuery)
        let method = ex.method.uppercased()
        if path.count == 1 && path[0] == "ping" {
            return Server.json(200, Json.obj("app", "gedcom-shell", "api", Api.VERSION, "version", Server.VERSION, "pid", Int64(getpid())))
        }
        let signed = method == "GET" && query.containsKey("sig")
            && Server.constantTimeEquals(Array(sign(rawPath).utf8), Array((rawPath + "?sig=" + query["sig"]!).utf8))
        if !signed && !authorized(ex) {
            var res = Server.json(401, Server.error("a token is needed: open the address `gedcom-shell daemon pair` prints"))
            res.set("WWW-Authenticate", "Bearer")
            return res
        }
        var body = JsonObject()
        if method == "POST" || method == "PUT" {
            if ex.bodyTooLarge { return Server.json(400, Server.error("bad JSON: request too large")) }
            do {
                body = try Json.parseObject(String(decoding: ex.body, as: UTF8.self))
            } catch {
                return Server.json(400, Server.error("bad JSON: " + errorMessage(error)))
            }
        }
        guard let api else { return Server.json(503, Server.error("the daemon is stopping")) }
        do {
            let reply = try api.handle(Api.Request(method, path, query, body))
            switch reply {
            case .json(let status, let b): return Server.json(status, b)
            case .file(let file):
                if signed || authorized(ex) { return try Server.file(file, "private, max-age=3600") }
                return Server.json(401, Server.error("not allowed"))
            }
        } catch let e as Api.Failure {
            var err = Server.error(e.message)
            for (k, v) in e.extra { err[k] = v }
            return Server.json(e.status, err)
        } catch {
            log.println("internal error on " + method + " " + rawPath + ": " + String(describing: error))
            let name = Server.simpleName(error)
            let message = errorMessage(error)
            return Server.json(500, Server.error("internal error (" + name + (message.isEmpty ? "" : ": " + message)
                + "); nothing was lost, the edits are still held"))
        }
    }

    /// Java's `getClass().getSimpleName()` for an error.
    static func simpleName(_ e: Error) -> String {
        String(describing: type(of: e)).components(separatedBy: ".").last ?? "Error"
    }

    private func authorized(_ ex: HttpRequest) -> Bool {
        guard let h = ex.header("Authorization"), h.utf16.count >= 7, h.prefix(7).lowercased() == "bearer " else { return false }
        return Server.constantTimeEquals(Array(String(h.dropFirst(7)).jStrip().utf8), Array(token.utf8))
    }

    /// `MessageDigest.isEqual`: compares in time that doesn't depend on where
    /// the two differ.
    static func constantTimeEquals(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        var diff = UInt8(a.count == b.count ? 0 : 1)
        if b.isEmpty { return a.isEmpty }
        for i in 0..<a.count { diff |= a[i] ^ b[i % b.count] }
        return diff == 0
    }

    /// `path?sig=…`: lets that one address be fetched without the token.
    func sign(_ path: String) -> String {
        var mac = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        let bytes = Array(path.utf8)
        CCHmac(CCHmacAlgorithm(kCCHmacAlgSHA256), signingKey, signingKey.count, bytes, bytes.count, &mac)
        let sig = Data(mac).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return path + "?sig=" + sig.prefix(32)
    }

    static func sha256(_ bytes: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256(bytes, CC_LONG(bytes.count), &out)
        return out
    }

    /// `URLDecoder.decode(s, UTF_8)`: `+` is a space, `%XX` a byte; throws on a
    /// malformed escape, as Java does.
    static func urlDecode(_ s: String) throws -> String {
        guard s.contains("%") || s.contains("+") else { return s }
        var out = [UInt8]()
        let u = Array(s.utf8)
        var i = 0
        while i < u.count {
            let c = u[i]
            if c == UInt8(ascii: "+") {
                out.append(UInt8(ascii: " "))
                i += 1
            } else if c == UInt8(ascii: "%") {
                guard i + 2 < u.count else { throw IllegalArgumentException("URLDecoder: Incomplete trailing escape (%) pattern") }
                guard Character(Unicode.Scalar(u[i + 1])).isHexDigit, Character(Unicode.Scalar(u[i + 2])).isHexDigit,
                      let v = UInt8(String(decoding: u[(i + 1)...(i + 2)], as: UTF8.self), radix: 16) else {
                    throw IllegalArgumentException("URLDecoder: Illegal hex characters in escape (%) pattern")
                }
                out.append(v)
                i += 3
            } else {
                out.append(c)
                i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func query(_ raw: String?) throws -> LinkedMap<String, String> {
        var out = LinkedMap<String, String>()
        guard let raw else { return out }
        for pair in raw.components(separatedBy: "&") {
            if pair.isEmpty { continue }
            if let eq = pair.firstIndex(of: "=") {
                _ = out.putIfAbsent(try urlDecode(String(pair[..<eq])), try urlDecode(String(pair[pair.index(after: eq)...])))
            } else {
                _ = out.putIfAbsent(try urlDecode(pair), "")
            }
        }
        return out
    }

    static func error(_ message: String) -> JsonObject { Json.obj("error", message) }

    static func json(_ status: Int, _ body: JsonObject) -> HttpResponse {
        var r = HttpResponse(status: status)
        r.body = Data(Json.write(JsonValue.object(body)).utf8)
        r.set("Content-Type", "application/json; charset=utf-8")
        r.set("Cache-Control", "no-store")
        return r
    }

    private static func file(_ file: String, _ cache: String) throws -> HttpResponse {
        guard let data = FileManager.default.contents(atPath: file) else { throw IOException(file) }
        var r = HttpResponse(status: 200)
        r.set("Content-Type", contentType((file as NSString).lastPathComponent))
        r.set("Cache-Control", cache)
        r.body = data
        return r
    }

    static func contentType(_ name: String) -> String {
        let n = name.jLower()
        let ext = n.jLastIndexOf(".") >= 0 ? n.jSubstring(n.jLastIndexOf(".") + 1) : n
        switch ext {
        case "html": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "webmanifest": return "application/manifest+json; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "bmp": return "image/bmp"
        case "tif", "tiff": return "image/tiff"
        case "heic": return "image/heic"
        case "ico": return "image/x-icon"
        case "pdf": return "application/pdf"
        case "txt": return "text/plain; charset=utf-8"
        default: return "application/octet-stream"
        }
    }

    // ---- the web app ---------------------------------------------------------

    private static let CSP = "default-src 'self'; img-src 'self' data: blob:; style-src 'self'; script-src 'self'; "
        + "connect-src 'self'; manifest-src 'self'; worker-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"

    private func staticFile(_ ex: HttpRequest, _ rawPath: String) throws -> HttpResponse {
        if ex.method != "GET" && ex.method != "HEAD" { return Server.json(405, Server.error("use GET")) }
        var path = try Server.urlDecode(rawPath)
        if path == "/" || path.isEmpty { path = "/index.html" }
        if path.contains("..") || path.contains("\\") || path.contains("\0") { return Server.json(404, Server.error("not found")) }
        var bytes: Data?
        if let web = config.webDir {
            let f = URL(fileURLWithPath: web).appendingPathComponent(String(path.dropFirst())).standardizedFileURL.path
            var isDir: ObjCBool = false
            if f.hasPrefix(web) && FileManager.default.fileExists(atPath: f, isDirectory: &isDir) && !isDir.boolValue {
                bytes = FileManager.default.contents(atPath: f)
            }
        } else if let dir = Server.webResources() {
            let f = dir.appendingPathComponent(String(path.dropFirst())).path
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: f, isDirectory: &isDir) && !isDir.boolValue {
                bytes = FileManager.default.contents(atPath: f)
            }
        }
        guard let bytes else {
            // the app routes in the page (#/...), so any other address gets it too
            if !path.contains(".") { return try staticFile(ex, "/") }
            return Server.json(404, Server.error("not found"))
        }
        var r = HttpResponse(status: 200)
        r.set("Content-Type", Server.contentType(path))
        r.set("Cache-Control", path == "/sw.js" || path == "/index.html" ? "no-cache" : "public, max-age=300")
        r.set("Content-Security-Policy", Server.CSP)
        r.body = bytes
        return r
    }

    /// The web app's folder in this module's resources (`Resources/web`, as
    /// Java serves `/ged/web` from the jar). Looked for beside the executable
    /// and in an app bundle's Resources before `Bundle.module`, whose own lookup
    /// stops the process when the bundle is missing.
    static func webResources() -> URL? {
        webLock.lock()
        defer { webLock.unlock() }
        if let cached = webCache { return cached }
        let name = "GedcomStudio_GedcomDaemon.bundle"
        var candidates: [URL] = []
        if let r = Bundle.main.resourceURL { candidates.append(r.appendingPathComponent(name)) }
        candidates.append(Bundle.main.bundleURL.appendingPathComponent(name))
        if let exe = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            candidates.append(exe.deletingLastPathComponent().appendingPathComponent(name))
        }
        for c in candidates {
            let web = c.appendingPathComponent("web")
            if FileManager.default.fileExists(atPath: web.appendingPathComponent("index.html").path) {
                webCache = web
                return web
            }
            let nested = c.appendingPathComponent("Contents/Resources/web")
            if FileManager.default.fileExists(atPath: nested.appendingPathComponent("index.html").path) {
                webCache = nested
                return nested
            }
        }
        webCache = Bundle.module.url(forResource: "web", withExtension: nil)
        return webCache
    }

    nonisolated(unsafe) private static var webCache: URL?
    private static let webLock = NSLock()

    // ---- small helpers ----------------------------------------------------------

    /// `Instant.now().toString()`: UTC, with as many fraction digits as needed
    /// in groups of three (`2026-11-26T10:15:30.123456Z`).
    static func instantNow() -> String {
        var tv = timeval()
        gettimeofday(&tv, nil)
        var t = time_t(tv.tv_sec)
        var tm = tm()
        gmtime_r(&t, &tm)
        var s = String(format: "%04d-%02d-%02dT%02d:%02d:%02d", Int(tm.tm_year) + 1900, Int(tm.tm_mon) + 1, Int(tm.tm_mday),
                       Int(tm.tm_hour), Int(tm.tm_min), Int(tm.tm_sec))
        let micros = Int(tv.tv_usec)
        if micros != 0 {
            s += micros % 1000 == 0 ? String(format: ".%03d", micros / 1000) : String(format: ".%06d", micros)
        }
        return s + "Z"
    }

    /// `Path.toAbsolutePath()` of a path as given.
    static func absolute(_ p: String) -> String {
        p.hasPrefix("/") ? p : FileManager.default.currentDirectoryPath + "/" + p
    }
}

/// The JVM's shutdown hook: SIGTERM, SIGINT and SIGHUP stop every running
/// daemon of this process (writing recovery copies of unsaved edits), then
/// end it as the JVM would (status 128 + the signal). Signals already ignored,
/// as `daemon run --background` ignores the terminal's, stay ignored.
enum ShutdownHook {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var servers: [ObjectIdentifier: Server] = [:]
    nonisolated(unsafe) private static var sources: [DispatchSourceSignal] = []

    static func add(_ s: Server) {
        lock.lock()
        defer { lock.unlock() }
        servers[ObjectIdentifier(s)] = s
        if !sources.isEmpty { return }
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            var old = sigaction()
            sigaction(sig, nil, &old)
            if let h = old.__sigaction_u.__sa_handler, unsafeBitCast(h, to: Int.self) == 1 { continue } // SIG_IGN
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .global())
            src.setEventHandler {
                lock.lock()
                let all = Array(servers.values)
                lock.unlock()
                for s in all { s.stop() }
                exit(128 + sig)
            }
            src.resume()
            sources.append(src)
        }
    }

    static func remove(_ s: Server) {
        lock.lock()
        servers.removeValue(forKey: ObjectIdentifier(s))
        lock.unlock()
    }
}
