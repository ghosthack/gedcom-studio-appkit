import Foundation
import GedcomClient
import GedcomCore
@testable import GedcomDaemon
import GedcomJSON
import GedcomShell
import Testing

/// A fresh temp folder (Java's `@TempDir`), never under the user's homes.
func tempDir(_ name: String = "gsh-daemon-test") -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(name + "-" + UUID().uuidString)
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    // the real path, as the daemon reports paths (/var is /private/var)
    return URL(fileURLWithPath: try! Workspace.realPath(dir.path))
}

func write(_ text: String, to url: URL) {
    try! Data(text.utf8).write(to: url)
}

func read(_ url: URL) -> String {
    String(decoding: FileManager.default.contents(atPath: url.path) ?? Data(), as: UTF8.self)
}

/// A daemon of this process on a free port, in a home of its own, with a
/// client for it: what each Java daemon test sets up in `@BeforeEach`.
final class TestServer: @unchecked Sendable {
    let dir: URL
    let home: Home
    let log = OutputBuffer()
    var server: Server!
    var client: DaemonClient!

    init() throws {
        dir = tempDir()
        home = Home(dir.appendingPathComponent("home"))
        try startServer()
    }

    func startServer() throws {
        server = try Server(home, Server.Config("127.0.0.1", 0), PrintStream(log))
        guard try server.start() else { throw IOException("the lock is held") }
        guard let c = DaemonClient.running(home) else { throw IOException("no daemon found through daemon.json") }
        client = c
    }

    func stop() { server.stop() }

    deinit {
        server?.stop()
        try? FileManager.default.removeItem(at: dir)
    }

    /// A request without the client's conveniences: status, headers, body.
    func raw(_ method: String, _ path: String, _ token: String?) throws -> (status: Int, headers: [String: String], body: String) {
        try rawRequest(method, "http://127.0.0.1:\(server.port)" + path, token)
    }
}

func rawRequest(_ method: String, _ url: String, _ token: String?, body: Data? = nil) throws -> (status: Int, headers: [String: String], body: String) {
    var r = URLRequest(url: URL(string: url)!)
    r.httpMethod = method
    r.httpBody = body
    if body != nil { r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
    if let token { r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    let session = URLSession(configuration: config)
    defer { session.finishTasksAndInvalidate() }
    let done = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var result: (Data?, URLResponse?, Error?)
    session.dataTask(with: r) { d, res, e in
        result = (d, res, e)
        done.signal()
    }.resume()
    done.wait()
    if let e = result.2 { throw e }
    let res = result.1 as! HTTPURLResponse
    var headers: [String: String] = [:]
    for (k, v) in res.allHeaderFields { headers[String(describing: k).lowercased()] = String(describing: v) }
    return (res.statusCode, headers, String(decoding: result.0 ?? Data(), as: UTF8.self))
}

// ---- JSON as the Java tests read it ---------------------------------------------

/// `(Map<String, Object>) o`.
func map(_ v: JsonValue?) -> JsonObject {
    guard let o = v?.object else {
        Issue.record("not an object: \(String(describing: v))")
        return JsonObject()
    }
    return o
}

/// `(List<Map<String, Object>>) o`.
func list(_ v: JsonValue?) -> [JsonObject] {
    guard let a = v?.array else {
        Issue.record("not a list: \(String(describing: v))")
        return []
    }
    return a.map { $0.object ?? JsonObject() }
}

func keys(_ l: [JsonObject]) -> [JsonValue] { l.map { $0["key"] ?? .null } }

func str(_ v: JsonValue?) -> String { v?.string ?? "" }

func num(_ v: JsonValue?) -> Int64 { v?.int64 ?? -1 }

/// `Json.obj(...)` as a JSON value, for request bodies and comparisons.
func obj(_ kv: Any?...) -> JsonObject {
    var m = JsonObject()
    var i = 0
    while i < kv.count {
        m[kv[i] as! String] = JsonValue(any: kv[i + 1])
        i += 2
    }
    return m
}

/// The status of a refusal the call threw.
func status(_ call: () throws -> Any) -> Int {
    do {
        _ = try call()
        Issue.record("expected the daemon to refuse")
        return 0
    } catch let e as DaemonClient.ApiException {
        return e.status
    } catch {
        Issue.record("unexpected error \(error)")
        return 0
    }
}

/// The refusal the call threw.
func refusal(_ call: () throws -> Any) -> DaemonClient.ApiException {
    do {
        _ = try call()
    } catch let e as DaemonClient.ApiException {
        return e
    } catch {
        Issue.record("unexpected error \(error)")
    }
    Issue.record("expected the daemon to refuse")
    return DaemonClient.ApiException(status: 0, message: "", body: JsonObject())
}

/// `text.lines()`.
func lines(_ s: String) -> [String] { s.jLines() }

enum Fixtures {
    /// Small hand-built tree used across tests.
    ///
    /// ```
    ///   Giovanni Rossi (1820) ∞ Lucia Bianchi (1825)          [F1]
    ///          │
    ///   ┌──────┴────────────┐
    ///   Marco (1850)     Anna (1852)
    ///   ∞ José Pérez [F2]   ∞ Paolo Verdi [F3]
    ///   │                   │
    ///   Luca (1880)  ∞  Sofia (1882)    ← first cousins     [F4]
    ///          │
    ///        Elena (1910)
    /// ```
    static let COUSINS = """
        0 HEAD
        1 CHAR UTF-8
        1 GEDC
        2 VERS 5.5.1
        0 @I1@ INDI
        1 NAME Giovanni /Rossi/
        1 SEX M
        1 BIRT
        2 DATE 3 MAR 1820
        2 PLAC Genova, Italia
        1 DEAT
        2 DATE ABT 1890
        1 FAMS @F1@
        0 @I2@ INDI
        1 NAME Lucia /Bianchi/
        1 SEX F
        1 BIRT
        2 DATE 1825
        1 FAMS @F1@
        0 @I3@ INDI
        1 NAME Marco /Rossi/
        1 SEX M
        1 BIRT
        2 DATE 12 JUN 1850
        2 PLAC Genova, Italia
        1 OCCU Sailor
        1 FAMC @F1@
        1 FAMS @F2@
        1 NOTE @N1@
        1 CHAN
        2 DATE 16 JUN 2007
        3 TIME 17:07:01
        0 @I4@ INDI
        1 NAME Anna /Rossi/
        1 SEX F
        1 BIRT
        2 DATE 1852
        1 FAMC @F1@
        1 FAMS @F3@
        0 @I5@ INDI
        1 NAME José /Pérez/
        1 SEX F
        1 BIRT
        2 DATE 1855
        2 PLAC Sevilla, España
        1 FAMS @F2@
        0 @I6@ INDI
        1 NAME Paolo /Verdi/
        1 SEX M
        1 FAMS @F3@
        0 @I7@ INDI
        1 NAME Luca /Rossi/
        1 SEX M
        1 BIRT
        2 DATE 1880
        1 FAMC @F2@
        1 FAMS @F4@
        0 @I8@ INDI
        1 NAME Sofia /Verdi/
        1 SEX F
        1 BIRT
        2 DATE 1882
        1 FAMC @F3@
        1 FAMS @F4@
        0 @I9@ INDI
        1 NAME Elena /Rossi/
        1 SEX F
        1 BIRT
        2 DATE 7 JAN 1910
        1 DEAT
        2 DATE 2 JAN 1990
        1 FAMC @F4@
        0 @F1@ FAM
        1 HUSB @I1@
        1 WIFE @I2@
        1 CHIL @I3@
        1 CHIL @I4@
        1 MARR
        2 DATE 1848
        0 @F2@ FAM
        1 HUSB @I3@
        1 WIFE @I5@
        1 CHIL @I7@
        0 @F3@ FAM
        1 HUSB @I6@
        1 WIFE @I4@
        1 CHIL @I8@
        0 @F4@ FAM
        1 HUSB @I7@
        1 WIFE @I8@
        1 CHIL @I9@
        0 @N1@ NOTE Went to sea
        1 CONT at fifteen.
        0 TRLR

        """
}
