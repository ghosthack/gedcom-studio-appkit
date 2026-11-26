import Foundation
import GedcomCore
import Network
import Security

/// One request as [HttpServer] read it: the method, the raw target split into
/// its raw (still percent-encoded) path and query, the headers and the body.
struct HttpRequest {
    let method: String
    let rawPath: String
    let rawQuery: String?
    let headers: [(String, String)]
    let body: Data
    /// The body was longer than [HttpServer.maxBody]; `body` holds its start.
    let bodyTooLarge: Bool

    /// The first header with this name, any case (`Headers.getFirst`).
    func header(_ name: String) -> String? {
        headers.first { $0.0.caseInsensitiveCompare(name) == .orderedSame }?.1
    }

    /// `URI.toString()` of the request target, for log lines.
    var uri: String { rawQuery.map { rawPath + "?" + $0 } ?? rawPath }
}

/// What a handler answers. Headers set here go out as given; the server adds
/// `Date`, `Content-Length` and, when it closes the connection, `Connection`.
struct HttpResponse {
    var status: Int
    var headers: [(String, String)] = []
    var body = Data()
    /// For `HEAD`: no body is sent, `Content-Length` still says its size.
    var headOnly = false

    init(status: Int) { self.status = status }

    /// Sets a header, replacing one of the same name (`Headers.set`).
    mutating func set(_ name: String, _ value: String) {
        headers.removeAll { $0.0.caseInsensitiveCompare(name) == .orderedSame }
        headers.append((name, value))
    }
}

/// A small HTTP/1.1 server on Network.framework: the part of the JDK's
/// `com.sun.net.httpserver` the daemon used. An `NWListener` accepts; each
/// connection reads requests one at a time (keep-alive, `Content-Length` or
/// chunked bodies, `Expect: 100-continue`), and each request runs on a thread
/// of its own, as Java ran each exchange on a virtual thread: handlers block
/// (a long-poll waits up to a minute, a shell command waits for an editor).
///
/// TLS, when given, is Network.framework's (`NWProtocolTLS`), in place of
/// Java's `HttpsServer`.
final class HttpServer: @unchecked Sendable {
    typealias Handler = (HttpRequest) -> HttpResponse

    /// Request line plus headers, at most.
    static let maxHead = 64 * 1024
    /// Bodies larger than this are cut and flagged (the API refuses them).
    static let maxBody = 4 << 20

    private let listener: NWListener
    private let handler: Handler
    private let queue = DispatchQueue(label: "gedcom-shell-http")
    private let state = NSCondition()
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var busy = 0
    private var stopped = false
    private(set) var port = 0

    /// - bind: an address to listen on; `0.0.0.0`, `::` or `[::]` mean every interface
    /// - port: 0 picks a free one (see `port` after `start`)
    init(bind: String, port: Int, tls: NWProtocolTLS.Options?, handler: @escaping Handler) throws {
        guard (0...65535).contains(port) else { throw IOException("port out of range:\(port)") }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: tls, tcp: tcp)
        let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) ?? .any
        if HttpServer.isAnyAddress(bind) {
            listener = try NWListener(using: params, on: nwPort)
        } else {
            let host = bind.hasPrefix("[") && bind.hasSuffix("]") ? String(bind.dropFirst().dropLast()) : bind
            params.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: nwPort)
            listener = try NWListener(using: params)
        }
        self.handler = handler
    }

    static func isAnyAddress(_ bind: String) -> Bool {
        bind == "0.0.0.0" || bind == "::" || bind == "[::]" || bind.isEmpty
    }

    /// Starts listening; throws if the address can't be had (a busy port).
    func start() throws {
        let ready = DispatchSemaphore(value: 0)
        let outcome = Outcome()
        listener.stateUpdateHandler = { s in
            switch s {
            case .ready: outcome.settle(nil, ready)
            case .failed(let e), .waiting(let e): outcome.settle(e, ready)
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] c in self?.accept(c) }
        listener.start(queue: queue)
        if ready.wait(timeout: .now() + 15) == .timedOut {
            listener.cancel()
            throw IOException("timed out")
        }
        if let e = outcome.error {
            listener.cancel()
            throw IOException(HttpServer.describe(e))
        }
        port = Int(listener.port?.rawValue ?? 0)
    }

    private final class Outcome: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        private(set) var error: Error?
        func settle(_ e: Error?, _ s: DispatchSemaphore) {
            lock.lock()
            defer { lock.unlock() }
            if done { return }
            done = true
            error = e
            s.signal()
        }
    }

    static func describe(_ e: Error) -> String {
        if let nw = e as? NWError {
            switch nw {
            case .posix(let code):
                if code == .EADDRINUSE { return "Address already in use" }
                if code == .EADDRNOTAVAIL { return "Can't assign requested address" }
                return String(cString: strerror(code.rawValue))
            default: return nw.debugDescription
            }
        }
        return errorMessage(e)
    }

    /// Stops accepting, waits up to `delay` seconds for requests being handled
    /// to finish, then closes every connection (`HttpServer.stop(delay)`).
    func stop(_ delay: TimeInterval) {
        state.lock()
        if stopped {
            state.unlock()
            return
        }
        stopped = true
        state.unlock()
        listener.cancel()
        let deadline = Date().addingTimeInterval(delay)
        state.lock()
        while busy > 0 && Date() < deadline { _ = state.wait(until: deadline) }
        let open = Array(connections.values)
        connections.removeAll()
        state.unlock()
        // Reset rather than close: a closed connection would leave this end in
        // TIME_WAIT, and Network.framework can't bind a port with one (it has
        // no SO_REUSEADDR), so a daemon restarted on the same port would fail
        // for half a minute. Replies are complete by now; only idle
        // keep-alive connections and long polls are cut.
        for c in open { c.forceCancel() }
    }

    // ---- connections -----------------------------------------------------------

    private func accept(_ c: NWConnection) {
        state.lock()
        if stopped {
            state.unlock()
            c.cancel()
            return
        }
        connections[ObjectIdentifier(c)] = c
        state.unlock()
        let conn = Connection(c, self)
        c.stateUpdateHandler = { [weak self] s in
            switch s {
            case .failed, .cancelled: self?.forget(c)
            default: break
            }
        }
        c.start(queue: conn.queue)
        conn.queue.async { conn.read() }
    }

    fileprivate func forget(_ c: NWConnection) {
        state.lock()
        connections.removeValue(forKey: ObjectIdentifier(c))
        state.unlock()
    }

    fileprivate func began() -> Bool {
        state.lock()
        defer { state.unlock() }
        if stopped { return false }
        busy += 1
        return true
    }

    fileprivate func ended() {
        state.lock()
        busy -= 1
        state.broadcast()
        state.unlock()
    }

    fileprivate func handle(_ r: HttpRequest) -> HttpResponse { handler(r) }

    /// One connection: reads a request, has it handled, writes the reply,
    /// and reads the next. Its state is touched only on its own queue.
    private final class Connection: @unchecked Sendable {
        let c: NWConnection
        let queue = DispatchQueue(label: "gedcom-shell-http-connection")
        unowned let server: HttpServer
        var buffer = Data()
        var continued = false
        var closed = false

        init(_ c: NWConnection, _ server: HttpServer) {
            self.c = c
            self.server = server
        }

        func read() {
            if closed { return }
            c.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [self] data, _, complete, error in
                if let data, !data.isEmpty { buffer.append(data) }
                if error != nil {
                    close()
                    return
                }
                if next() { return }
                if complete {
                    close()
                    return
                }
                read()
            }
        }

        func close() {
            if closed { return }
            closed = true
            c.cancel()
        }

        /// Ends a connection whose last reply said `Connection: close`: waits
        /// for the client to close its end first, so this end doesn't sit in
        /// TIME_WAIT holding the port (see [HttpServer.stop]); a client that
        /// doesn't close within two seconds is reset.
        func closeAfterClient() {
            if closed { return }
            queue.asyncAfter(deadline: .now() + 2) { [self] in
                if closed { return }
                closed = true
                c.forceCancel()
            }
            func drain() {
                c.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [self] _, _, complete, error in
                    if complete || error != nil { close() } else if !closed { drain() }
                }
            }
            drain()
        }

        /// Takes a whole request off the buffer and hands it on; false if
        /// more bytes are needed.
        func next() -> Bool {
            guard let headEnd = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if buffer.count > HttpServer.maxHead { fail(431, "Request Header Fields Too Large") }
                return false
            }
            let head = String(decoding: buffer[buffer.startIndex..<headEnd.lowerBound], as: UTF8.self)
            var lines = head.components(separatedBy: "\r\n")
            // tolerate blank lines before the request line (RFC 9112 2.2)
            while lines.first == "" { lines.removeFirst() }
            let requestLine = lines.isEmpty ? [] : lines.removeFirst().split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard requestLine.count == 3, requestLine[2].hasPrefix("HTTP/") else {
                fail(400, "Bad Request")
                return true
            }
            var headers: [(String, String)] = []
            for l in lines {
                guard let colon = l.firstIndex(of: ":") else { continue }
                headers.append((String(l[..<colon]).trimmingCharacters(in: .whitespaces),
                                String(l[l.index(after: colon)...]).trimmingCharacters(in: .whitespaces)))
            }
            func header(_ n: String) -> String? { headers.first { $0.0.caseInsensitiveCompare(n) == .orderedSame }?.1 }

            let bodyStart = headEnd.upperBound
            var body = Data()
            var consumed = 0
            var tooLarge = false
            if let te = header("Transfer-Encoding"), te.lowercased().contains("chunked") {
                guard let (b, used, large) = Connection.dechunk(buffer, from: bodyStart) else {
                    expectContinue(header("Expect"))
                    return false
                }
                body = b
                tooLarge = large
                consumed = used
            } else if let cl = header("Content-Length") {
                guard let n = Int(cl.trimmingCharacters(in: .whitespaces)), n >= 0 else {
                    fail(400, "Bad Request")
                    return true
                }
                let want = min(n, HttpServer.maxBody + 1)
                if buffer.distance(from: bodyStart, to: buffer.endIndex) < want {
                    expectContinue(header("Expect"))
                    return false
                }
                body = Data(buffer[bodyStart..<buffer.index(bodyStart, offsetBy: want)])
                consumed = buffer.distance(from: buffer.startIndex, to: bodyStart) + want
                tooLarge = n > HttpServer.maxBody
            } else {
                consumed = buffer.distance(from: buffer.startIndex, to: bodyStart)
            }
            buffer.removeFirst(consumed)
            continued = false

            let target = requestLine[1]
            let path: String, query: String?
            if let q = target.firstIndex(of: "?") {
                path = String(target[..<q])
                query = String(target[target.index(after: q)...])
            } else {
                path = target
                query = nil
            }
            // an absolute-form target (a proxy's): keep its path
            var rawPath = path
            if let scheme = rawPath.range(of: "://") {
                let rest = rawPath[scheme.upperBound...]
                rawPath = rest.firstIndex(of: "/").map { String(rest[$0...]) } ?? "/"
            }
            let version = requestLine[2]
            let connection = header("Connection")?.lowercased() ?? ""
            let keepAlive = !tooLarge && (version == "HTTP/1.1" ? !connection.contains("close") : connection.contains("keep-alive"))
            let request = HttpRequest(method: requestLine[0], rawPath: rawPath, rawQuery: query, headers: headers,
                                      body: body, bodyTooLarge: tooLarge)
            guard server.began() else {
                close()
                return true
            }
            let t = Thread { [self] in
                let response = server.handle(request)
                queue.async { [self] in
                    send(response, keepAlive: keepAlive, head: request.method == "HEAD") {
                        self.server.ended()
                    }
                }
            }
            t.stackSize = 8 << 20
            t.name = "gedcom-shell-request"
            t.start()
            return true
        }

        private func expectContinue(_ expect: String?) {
            if !continued, let e = expect, e.lowercased() == "100-continue" {
                continued = true
                c.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .contentProcessed { _ in })
            }
        }

        private func fail(_ status: Int, _ reason: String) {
            var r = HttpResponse(status: status)
            r.set("Content-Type", "text/plain; charset=utf-8")
            r.body = Data(reason.utf8)
            send(r, keepAlive: false, head: false) {}
        }

        private func send(_ r: HttpResponse, keepAlive: Bool, head: Bool, then: @escaping () -> Void) {
            if closed {
                then()
                return
            }
            var text = "HTTP/1.1 \(r.status) \(HttpServer.reason(r.status))\r\n"
            text += "Date: " + HttpServer.httpDate(Date()) + "\r\n"
            for (k, v) in r.headers { text += k + ": " + v + "\r\n" }
            text += "Content-Length: \(r.body.count)\r\n"
            if !keepAlive { text += "Connection: close\r\n" }
            text += "\r\n"
            var data = Data(text.utf8)
            if !head && !r.headOnly { data.append(r.body) }
            c.send(content: data, completion: .contentProcessed { [self] error in
                queue.async { [self] in
                    then()
                    if error != nil {
                        close()
                    } else if !keepAlive {
                        closeAfterClient()
                    } else if !next() {
                        read()
                    }
                }
            })
        }

        /// A chunked body from `start`: the bytes, how many bytes of `buffer`
        /// it took from its start, and whether it was cut; nil until complete.
        static func dechunk(_ buffer: Data, from start: Data.Index) -> (Data, Int, Bool)? {
            var body = Data()
            var at = start
            var large = false
            let crlf = Data("\r\n".utf8)
            while true {
                guard let lineEnd = buffer.range(of: crlf, in: at..<buffer.endIndex) else { return nil }
                let sizeText = String(decoding: buffer[at..<lineEnd.lowerBound], as: UTF8.self)
                    .split(separator: ";").first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
                guard let size = Int(sizeText, radix: 16), size >= 0 else { return nil }
                at = lineEnd.upperBound
                if size == 0 {
                    // trailers, up to an empty line
                    while true {
                        guard let end = buffer.range(of: crlf, in: at..<buffer.endIndex) else { return nil }
                        let empty = end.lowerBound == at
                        at = end.upperBound
                        if empty { break }
                    }
                    return (body, buffer.distance(from: buffer.startIndex, to: at), large)
                }
                guard buffer.distance(from: at, to: buffer.endIndex) >= size + 2 else { return nil }
                if body.count <= HttpServer.maxBody {
                    body.append(buffer[at..<buffer.index(at, offsetBy: size)])
                } else {
                    large = true
                }
                at = buffer.index(at, offsetBy: size + 2)
            }
        }
    }

    // ---- helpers -----------------------------------------------------------------

    static func reason(_ status: Int) -> String {
        switch status {
        case 100: "Continue"
        case 200: "OK"
        case 204: "No Content"
        case 304: "Not Modified"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 409: "Conflict"
        case 413: "Request Entity Too Large"
        case 422: "Unprocessable Entity"
        case 431: "Request Header Fields Too Large"
        case 500: "Internal Server Error"
        case 503: "Service Unavailable"
        default: "Status"
        }
    }

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return f
    }()
    private static let dateLock = NSLock()

    static func httpDate(_ d: Date) -> String {
        dateLock.lock()
        defer { dateLock.unlock() }
        return dateFormat.string(from: d)
    }
}
