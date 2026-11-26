import Foundation
import GedcomClient
import GedcomCore
@testable import GedcomDaemon
import GedcomJSON
import GedcomShell
import Testing

/// The Swift daemon against the Java one (`core/target/gedcom-shell.jar` of the
/// gedcom-studio checkout beside this one, or `GEDCOM_SHELL_JAR`): the same
/// requests on the same files must get the same replies (status, the headers
/// that matter, and the JSON byte for byte once ids, pids, times, ports and
/// signatures are masked), and the Java shell must work attached to the Swift
/// daemon. Skipped without java or the jar. Temp homes and free ports only.
@Suite(.serialized, .enabled(if: JavaDaemon.available, "needs java and the gedcom-shell jar"))
final class CrossCompatTests {
    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../GedcomCoreTests/fixtures").standardizedFileURL

    /// One daemon of each kind, each with its own copy of every file.
    final class Pair: @unchecked Sendable {
        let swift: TestServer
        let java: JavaDaemon
        let swiftDir: URL
        let javaDir: URL

        init() throws {
            swift = try TestServer()
            java = try JavaDaemon()
            swiftDir = swift.dir.appendingPathComponent("files")
            javaDir = java.dir.appendingPathComponent("files")
            for dir in [swiftDir, javaDir] {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                for name in try FileManager.default.contentsOfDirectory(atPath: CrossCompatTests.fixtures.path) where name.hasSuffix(".ged") {
                    try FileManager.default.copyItem(at: CrossCompatTests.fixtures.appendingPathComponent(name), to: dir.appendingPathComponent(name))
                }
                write(Fixtures.COUSINS.replacingOccurrences(of: "0 @I9@ INDI\n",
                      with: "0 @I9@ INDI\n1 OBJE\n2 FILE elena.jpg\n2 _CROP\n3 LEFT 10\n3 TOP 20\n3 WIDTH 30\n3 HEIGHT 0\n")
                      .replacingOccurrences(of: "0 TRLR\n", with: "0 @M1@ OBJE\n1 FILE elena.jpg\n1 TITL Elena\n0 @M2@ OBJE\n1 FILE gone.png\n0 TRLR\n"),
                      to: dir.appendingPathComponent("cousins.ged"))
                try Data([0xFF, 0xD8, 0xFF, 0x00]).write(to: dir.appendingPathComponent("elena.jpg"))
                write(Echo.GED, to: dir.appendingPathComponent("perez.ged"))
                write(EditEverythingTests.GED, to: dir.appendingPathComponent("tomas.ged"))
            }
        }

        var names: [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: swiftDir.path)) ?? []).filter { $0.hasSuffix(".ged") }.sorted()
        }
    }

    /// One exchange as compared: status, the headers clients act on, and the
    /// body with what legitimately differs masked.
    struct Reply: Equatable, CustomStringConvertible {
        let status: Int
        let headers: String
        let body: String
        var description: String { "\(status) [\(headers)] \(body)" }
    }

    static func exchange(_ base: String, _ token: String?, _ method: String, _ path: String, _ body: JsonObject?,
                         mask: [(String, String)]) throws -> Reply {
        let r = try rawRequest(method, base + path, token, body: body.map { Data(Json.write(JsonValue.object($0)).utf8) })
        let headers = ["content-type", "cache-control", "www-authenticate", "content-security-policy", "x-content-type-options",
                       "x-frame-options", "referrer-policy"]
            .map { $0 + "=" + (r.headers[$0] ?? "") }.joined(separator: "; ")
        return Reply(status: r.status, headers: headers, body: CrossCompatTests.masked(r.body, mask))
    }

    /// Where two replies part: a little before, and what each says from there.
    static func difference(_ a: String, _ b: String) -> String {
        let x = Array(a), y = Array(b)
        var i = 0
        while i < x.count && i < y.count && x[i] == y[i] { i += 1 }
        let from = max(0, i - 80)
        return "  swift: …" + String(x[from..<min(x.count, i + 160)]) + "\n  java:  …" + String(y[from..<min(y.count, i + 160)])
    }

    static func masked(_ text: String, _ mask: [(String, String)]) -> String {
        var s = text
        for (from, to) in mask { s = s.replacingOccurrences(of: from, with: to) }
        s = s.jReplaceAll("\\?sig=[A-Za-z0-9_-]{32}", "?sig=SIG")
        s = s.jReplaceAll("\"instance\":\"[0-9a-f]+\"", "\"instance\":\"INSTANCE\"")
        s = s.jReplaceAll("\"pid\":\\d+", "\"pid\":0")
        s = s.jReplaceAll("\"port\":\\d+", "\"port\":0")
        s = s.jReplaceAll("\"started\":\"[^\"]*\"", "\"started\":\"T\"")
        s = s.jReplaceAll("\"home\":\"/[^\"]*\"", "\"home\":\"HOME\"")
        s = s.jReplaceAll("\\.\\d{8}-\\d{6}\\.ged", ".STAMP.ged")
        // the shell's form file is a temp file with a random name
        s = s.jReplaceAll("\"name\":\"(ged-[^\"]*)-[0-9a-f]+\\.txt\"", "\"name\":\"$1-RANDOM.txt\"")
        // Java lists a new name's parts in the order of a `Map.of`, which
        // differs from one JVM to the next: compare them sorted
        if s.contains("\"+NAME."), var o = try? Json.parseObject(s), var changes = o.array("changes") {
            let at = changes.indices.filter { changes[$0]["field"]?.string?.hasPrefix("+NAME.") == true }
            let sorted = at.map { changes[$0] }.sorted { ($0["field"]?.string ?? "") < ($1["field"]?.string ?? "") }
            for (i, x) in zip(at, sorted) { changes[i] = x }
            o["changes"] = .array(changes)
            s = Json.write(JsonValue.object(o))
        }
        return s
    }

    /// Runs `requests` on both daemons; returns the ones whose replies differ.
    static func compare(_ p: Pair, _ requests: [(String, String, JsonObject?)], ids: [String: (String, String)] = [:]) throws -> [String] {
        var diffs: [String] = []
        let sBase = "http://127.0.0.1:\(p.swift.server.port)/", jBase = "http://127.0.0.1:\(p.java.port)/"
        for (method, pathIn, body) in requests {
            var sPath = pathIn, jPath = pathIn
            var sMask = [(p.swiftDir.path, "DIR"), (p.swift.dir.path, "TMP")]
            var jMask = [(p.javaDir.path, "DIR"), (p.java.dir.path, "TMP")]
            for (name, (sid, jid)) in ids {
                sPath = sPath.replacingOccurrences(of: "{" + name + "}", with: sid)
                jPath = jPath.replacingOccurrences(of: "{" + name + "}", with: jid)
                sMask.append((sid, "ID-" + name))
                jMask.append((jid, "ID-" + name))
            }
            var sBody = body, jBody = body
            if let b = body, let path = b.string("path"), path.contains("{DIR}") {
                sBody?["path"] = .string(path.replacingOccurrences(of: "{DIR}", with: p.swiftDir.path))
                jBody?["path"] = .string(path.replacingOccurrences(of: "{DIR}", with: p.javaDir.path))
            }
            if let b = body, let path = b.string("as"), path.contains("{DIR}") {
                sBody?["as"] = .string(path.replacingOccurrences(of: "{DIR}", with: p.swiftDir.path))
                jBody?["as"] = .string(path.replacingOccurrences(of: "{DIR}", with: p.javaDir.path))
            }
            let s = try exchange(sBase, p.swift.client.token, method, sPath, sBody, mask: sMask)
            let j = try exchange(jBase, p.java.client.token, method, jPath, jBody, mask: jMask)
            if s != j { diffs.append("\(method) \(pathIn)\n" + CrossCompatTests.difference(s.description, j.description)) }
        }
        return diffs
    }

    /// Opens a file on both daemons; returns its ids (swift, java).
    static func open(_ p: Pair, _ name: String) throws -> (String, String) {
        (try p.swift.client.post("files", obj("path", p.swiftDir.appendingPathComponent(name).path)).string("id")!,
         try p.java.client.post("files", obj("path", p.javaDir.appendingPathComponent(name).path)).string("id")!)
    }

    // ---- reads -------------------------------------------------------------------

    @Test func everyReadOfEveryFileIsTheSame() throws {
        let p = try Pair()
        var diffs: [String] = []
        var all: [String: (String, String)] = [:]
        for name in p.names {
            let ids = try CrossCompatTests.open(p, name)
            all[name] = ids
            var requests: [(String, String, JsonObject?)] = [("GET", "api/v1/files/{F}", nil)]
            for sort in ["name", "born", "file"] { requests.append(("GET", "api/v1/files/{F}/people?sort=" + sort, nil)) }
            for q in ["a", "maria", "de%20la", "1850", "zz", "%C3%A9"] { requests.append(("GET", "api/v1/files/{F}/people?q=" + q, nil)) }
            requests.append(("GET", "api/v1/files/{F}/people?offset=3&limit=4&sort=born", nil))
            requests.append(("GET", "api/v1/files/{F}/families", nil))
            requests.append(("GET", "api/v1/files/{F}/families?q=a", nil))
            for kind in ["notes", "sources", "media"] { requests.append(("GET", "api/v1/files/{F}/records?kind=" + kind, nil)) }
            let people = list(try p.swift.client.get("files/\(ids.0)/people?sort=file&limit=5000")["people"]).map { str($0["key"]) }
            for key in people {
                requests.append(("GET", "api/v1/files/{F}/people/" + key, nil))
                requests.append(("GET", "api/v1/files/{F}/people/" + key + "/pedigree?depth=4", nil))
                requests.append(("GET", "api/v1/files/{F}/people/" + key + "/descendants?depth=3", nil))
            }
            for fam in list(try p.swift.client.get("files/\(ids.0)/families?limit=5000")["families"]).map({ str($0["key"]) }) {
                requests.append(("GET", "api/v1/files/{F}/families/" + fam, nil))
            }
            for kind in ["notes", "sources", "media"] {
                for r in list(try p.swift.client.get("files/\(ids.0)/records?kind=" + kind)["records"]) {
                    requests.append(("GET", "api/v1/files/{F}/records/" + str(r["key"]), nil))
                }
            }
            diffs += try CrossCompatTests.compare(p, requests, ids: ["F": ids])
        }
        diffs += try CrossCompatTests.compare(p, [("GET", "api/v1/files", nil), ("GET", "api/v1/fields", nil),
                                                  ("GET", "api/v1/daemon", nil), ("GET", "api/v1/ping", nil)], ids: all)
        XCTAssertEqual([], diffs, diffs.prefix(10).joined(separator: "\n"))
    }

    // ---- the transport, refusals and the web app ----------------------------------

    @Test func refusalsAndTheWebAppAreTheSame() throws {
        let p = try Pair()
        let ids = try CrossCompatTests.open(p, "cousins.ged")
        let photo = str(try p.swift.client.get("files/\(ids.0)/people/I9")["photo"])
        XCTAssertTrue(photo.contains("?sig="))
        var requests: [(String, String, JsonObject?)] = [
            ("GET", "", nil), ("GET", "index.html", nil), ("GET", "app.css", nil), ("GET", "js/app.js", nil), ("GET", "sw.js", nil),
            ("GET", "manifest.webmanifest", nil), ("GET", "icons/icon.svg", nil), ("GET", "some/route", nil), ("GET", "nope.js", nil),
            ("GET", "..%2F..%2Fetc%2Fpasswd", nil), ("POST", "index.html", obj()),
            ("GET", "api/v2/files", nil), ("GET", "api", nil), ("GET", "api/v1", nil), ("GET", "api/v1/nope", nil),
            ("GET", "api/v1/files/0123456789ab", nil), ("GET", "api/v1/files/{F}/nope", nil),
            ("GET", "api/v1/files/{F}/people/I99", nil), ("GET", "api/v1/files/{F}/people/I1/nope", nil),
            ("GET", "api/v1/files/{F}/people?sort=age", nil), ("GET", "api/v1/files/{F}/people?limit=x", nil),
            ("GET", "api/v1/files/{F}/people?limit=0&offset=-5", nil),
            ("GET", "api/v1/files/{F}/people/I1/pedigree?depth=99", nil), ("GET", "api/v1/files/{F}/people/I1/descendants?depth=0", nil),
            ("GET", "api/v1/files/{F}/people/I9/photos/0", nil), ("GET", "api/v1/files/{F}/people/I9/photos/1", nil),
            ("GET", "api/v1/files/{F}/people/I9/photos/x", nil), ("GET", "api/v1/files/{F}/people/I1/photos/0", nil),
            ("GET", "api/v1/files/{F}/media/M1/file", nil), ("GET", "api/v1/files/{F}/media/M2/file", nil),
            ("GET", "api/v1/files/{F}/media/N1/file", nil), ("GET", "api/v1/files/{F}/media/M1", nil),
            ("GET", "api/v1/files/{F}/families/F99", nil), ("GET", "api/v1/files/{F}/families/F1/nope", nil),
            ("GET", "api/v1/files/{F}/records", nil), ("GET", "api/v1/files/{F}/records?kind=people", nil),
            ("GET", "api/v1/files/{F}/records/S9", nil), ("GET", "api/v1/files/{F}/records/N1/x/y", nil),
            ("GET", "api/v1/files/{F}/changes?after=x", nil), ("GET", "api/v1/files/{F}/changes?after=-1&wait=0", nil),
            ("GET", "api/v1/files/{F}/changes?after=99&wait=x", nil),
            ("GET", "api/v1/files/{F}/save", nil), ("GET", "api/v1/files/{F}/people/I1/edit", nil),
            ("POST", "api/v1/files", obj()), ("POST", "api/v1/files", obj("path", "relative.ged")),
            ("POST", "api/v1/files", obj("path", "{DIR}")), ("POST", "api/v1/files", obj("path", "{DIR}/nope.ged")),
            ("POST", "api/v1/files", obj("path", 3)),
            ("POST", "api/v1/files/{F}/people/I1/edit", obj("set", obj("wings", "2"))),
            ("POST", "api/v1/files/{F}/people/I1/edit", obj("set", obj("given", 3))),
            ("POST", "api/v1/files/{F}/people/I1/edit", obj("set", "x")),
            ("POST", "api/v1/files/{F}/people/I1/edit", obj("set", obj("given", "A", "Given", "B"))),
            ("POST", "api/v1/files/{F}/people/I1/edit", obj("events", "x")),
            ("POST", "api/v1/files/{F}/people/I1/edit", obj("events", [3])),
            ("POST", "api/v1/files/{F}/people/I1/edit", obj("events", [obj("set", obj())])),
            ("POST", "api/v1/files/{F}/people/I1/edit", obj("nicknames", "x")),
            ("POST", "api/v1/files/{F}/people/I1/edit", obj("nicknames", obj("seen", []))),
            ("POST", "api/v1/files/{F}/people/I1/edit", obj("nicknames", obj("set", [1]))),
            ("POST", "api/v1/files/{F}/people/I1/add", obj("relation", "cousin", "name", "X")),
            ("POST", "api/v1/files/{F}/people/I1/add", obj("relation", "child")),
            ("POST", "api/v1/files/{F}/people/I1/add", obj("relation", "child", "name", "X", "family", "F 1")),
            ("POST", "api/v1/files/{F}/people/I1/add", obj("relation", "father", "name", "X", "family", "F1")),
            ("POST", "api/v1/files/{F}/people/I1/add", obj("relation", "spouse", "name", "X", "family", "F1")),
            ("POST", "api/v1/files/{F}/people/I1/add", obj("relation", "child", "name", "X", "fields", obj("a=b", "c"))),
            ("POST", "api/v1/files/{F}/people/I1/link", obj("person", "I99", "as", "children")),
            ("POST", "api/v1/files/{F}/people/I1/link", obj("person", "I3", "as", "../x")),
            ("POST", "api/v1/files/{F}/people/I1/unlink", obj("path", "/people")),
            ("POST", "api/v1/files/{F}/people/I1/unlink", obj("path", "children/I99")),
            ("POST", "api/v1/files/{F}/records/S9/edit", obj()), ("POST", "api/v1/files/{F}/families/F9/edit", obj()),
            ("POST", "api/v1/files/{F}/save", obj("as", "relative.ged")),
            ("POST", "api/v1/files/{F}/save", obj("as", "{DIR}/perez.ged")),
            ("POST", "api/v1/files/{F}/save", obj()),
            ("POST", "api/v1/shell/nope/run", obj()), ("GET", "api/v1/shell", nil), ("POST", "api/v1/daemon/nope", obj()),
            ("PUT", "api/v1/files/{F}", obj()), ("DELETE", "api/v1/files/{F}", nil),
        ]
        var diffs = try CrossCompatTests.compare(p, requests, ids: ["F": ids])

        // no token, a wrong one, a signed address, a tampered one
        for (path, token) in [("api/v1/files", nil), ("api/v1/files", "wrong"), ("api/v1/ping", nil)] as [(String, String?)] {
            let s = try CrossCompatTests.exchange("http://127.0.0.1:\(p.swift.server.port)/", token, "GET", path, nil, mask: [])
            let j = try CrossCompatTests.exchange("http://127.0.0.1:\(p.java.port)/", token, "GET", path, nil, mask: [])
            if s != j { diffs.append("GET \(path) token \(token ?? "none")\n  swift: \(s)\n  java:  \(j)") }
        }
        let jPhoto = str(try p.java.client.get("files/\(ids.1)/people/I9")["photo"])
        for (sp, jp) in [(photo, jPhoto), (String(photo.dropLast(2)) + "xx", String(jPhoto.dropLast(2)) + "xx")] {
            let s = try CrossCompatTests.exchange("http://127.0.0.1:\(p.swift.server.port)", nil, "GET", sp, nil, mask: [(ids.0, "ID")])
            let j = try CrossCompatTests.exchange("http://127.0.0.1:\(p.java.port)", nil, "GET", jp, nil, mask: [(ids.1, "ID")])
            if s != j { diffs.append("GET signed \(sp)\n  swift: \(s)\n  java:  \(j)") }
        }
        // a body that isn't JSON
        for (base, port, token) in [("swift", p.swift.server.port, p.swift.client.token), ("java", p.java.port, p.java.client.token)] {
            let r = try rawRequest("POST", "http://127.0.0.1:\(port)/api/v1/files", token, body: Data("{nope".utf8))
            requests = []
            if r.status != 400 || !r.body.hasPrefix("{\"error\":\"bad JSON: ") { diffs.append("\(base) bad JSON: \(r.status) \(r.body)") }
        }
        XCTAssertEqual([], diffs, diffs.prefix(10).joined(separator: "\n"))
    }

    // ---- edits, conflicts and saving ---------------------------------------------

    @Test func editsConflictsAndSavesAreTheSame() throws {
        let p = try Pair()
        let ids = try CrossCompatTests.open(p, "perez.ged")
        let f = "api/v1/files/{F}/"
        let requests: [(String, String, JsonObject?)] = [
            ("POST", f + "people/I3/edit", obj("set", obj("given", "Tomás Iker", "surname", "Fábregas", "suffix", "Jr.", "born", "abt 1930"),
                                               "seen", obj("given", "Tomás", "surname", "Pérez", "suffix", ""))),
            ("POST", f + "people/I3/edit", obj("set", obj("given", "Tomás II"), "seen", obj("given", "Tomás"))),
            ("POST", f + "people/I3/edit", obj("set", obj("born", "whenever"))),
            ("POST", f + "people/I3/edit", obj("set", obj("born", "3 mar 1931"), "seen", obj("born", "ABT 1930"))),
            ("POST", f + "people/I3/edit", obj(
                "events", [obj("ref", "RESI:0", "seen", obj("date", "1950"), "set", obj("date", "1935", "place", "Cuenca")),
                           obj("add", "EVEN", "set", obj("type", "First communion", "date", "1938")),
                           obj("add", "OCCU", "set", obj("value", "Sailor"))],
                "notes", [obj("ref", "NOTE:0", "seen", obj("text", "Likes trains."), "set", obj("text", "Likes trains\nand boats.")),
                          obj("ref", "NOTE:1", "remove", true)],
                "names", [obj("add", "", "set", obj("given", "Tomás", "surname", "Pérez Gómez", "type", "birth"))],
                "nicknames", obj("seen", [String](), "set", ["Tito", "Adri"]))),
            ("POST", f + "people/I3/edit", obj("events", [obj("ref", "RESI:0", "seen", obj("date", "1950"), "set", obj("date", "1940"))])),
            ("POST", f + "people/I3/edit", obj("events", [obj("add", "EVEN", "set", obj("date", "1990"))])),
            ("POST", f + "people/I3/edit", obj("events", [obj("add", "MARR", "set", obj("date", "1990"))])),
            ("POST", f + "people/I3/edit", obj("notes", [obj("ref", "NOTE:9", "set", obj("text", "x"))])),
            ("POST", f + "people/I4/edit", obj("set", obj("sex", "M"), "events", [obj("add", "DEAT", "set", obj())])),
            ("POST", f + "people/I6/edit", obj("events", [obj("ref", "BIRT:0", "remove", true)])),
            ("POST", f + "families/F2/edit", obj("events", [obj("ref", "MARR:0", "set", obj("date", "12 mar 1956")), obj("add", "DIV", "set", obj())],
                                                "notes", [obj("add", "", "set", obj("text", "Civil wedding."))])),
            ("POST", f + "families/F2/edit", obj("set", obj("marriage.date", "1957"), "seen", obj("marriage.date", "1955"))),
            ("POST", f + "families/F1/edit", obj("set", obj("divorced", "yes"))),
            ("POST", f + "families/F2/edit", obj("set", obj("hidden", "yes"), "seen", obj("hidden", "no"))),
            ("POST", f + "families/F1/edit", obj("set", obj("hide", "y"))),
            ("POST", f + "families/F1/edit", obj("set", obj("hidden", "perhaps"))),
            ("POST", f + "families/F1/edit", obj("set", obj("hidden", "no"))),
            ("GET", f + "people/I1/descendants?depth=3", nil),
            ("POST", f + "records/S1/edit", obj("lines", [obj("ref", "0", "set", obj("value", "Parish register of Segovia")),
                                                          obj("add", "AUTH", "set", obj("value", "Diocese"))])),
            ("POST", f + "records/S1/edit", obj("lines", [obj("ref", "0", "seen", obj("value", "Parish register"), "set", obj("value", "X"))])),
            ("POST", f + "records/N1/edit", obj("text", "Updated research note.\nSecond line.")),
            ("POST", f + "records/N1/edit", obj("seenText", "Shared research note.", "text", "Y")),
            ("POST", f + "records/M1/edit", obj("lines", [obj("ref", "1", "set", obj("value", "Portrait of Tomás"))])),
            ("POST", f + "people", obj("name", "Nina /Neri/", "sex", "F")),
            ("POST", f + "people/I7/add", obj("relation", "child", "name", "Ugo Neri", "fields", obj("born", "1990"))),
            ("POST", f + "people/I7/add", obj("relation", "spouse", "name", "Rino Neri", "sex", "M", "family", "F3")),
            ("POST", f + "people/I3/add", obj("relation", "sibling", "name", "Eva /Pérez/")),
            ("POST", f + "people/I3/add", obj("relation", "father", "name", "Pedro Pérez")),
            ("POST", f + "people/I6/link", obj("person", "I1", "as", "children")),
            ("POST", f + "people/I5/link", obj("person", "I4", "as", "siblings")),
            ("POST", f + "people/I3/unlink", obj("path", "children/I6")),
            ("POST", f + "people/I3/unlink", obj("path", "spouses/I5")),
            ("GET", f + "people/I3", nil), ("GET", f + "people/I4", nil), ("GET", f + "families/F2", nil), ("GET", f + "records/S1", nil),
            ("GET", f + "people?q=tito", nil), ("GET", f + "people?sort=born", nil), ("GET", f + "families", nil),
            ("GET", "api/v1/files/{F}", nil),
            ("POST", "api/v1/daemon/stop", obj()),
            ("POST", f + "close", obj()),
            ("POST", f + "save", obj("as", "{DIR}/copy.ged")),
            ("POST", f + "save", obj("as", "{DIR}/copy.ged")),
            ("POST", f + "save", obj()),
            ("POST", f + "save", obj()),
            ("GET", "api/v1/files/{F}", nil),
            ("POST", f + "close", obj()),
            ("GET", "api/v1/files", nil),
            ("POST", f + "forget", obj()),
            ("GET", "api/v1/files", nil),
        ]
        var diffs = try CrossCompatTests.compare(p, requests, ids: ["F": ids])
        for name in ["perez.ged", "copy.ged"] {
            let chan = "\n1 CHAN\n2 DATE [^\n]*\n3 TIME [^\n]*"
            let s = read(p.swiftDir.appendingPathComponent(name)).jReplaceAll(chan, "\n1 CHAN")
            let j = read(p.javaDir.appendingPathComponent(name)).jReplaceAll(chan, "\n1 CHAN")
            if s != j { diffs.append("saved \(name) differs:\n\(s)\n---\n\(j)") }
        }
        XCTAssertEqual([], diffs, diffs.prefix(10).joined(separator: "\n"))
    }

    // ---- shell sessions ----------------------------------------------------------

    @Test func shellSessionsAreTheSame() throws {
        let p = try Pair()
        let ids = try CrossCompatTests.open(p, "cousins.ged")
        let s0 = try p.swift.client.post("files/\(ids.0)/shell", obj("home", "I3", "color", true))
        let j0 = try p.java.client.post("files/\(ids.1)/shell", obj("home", "I3", "color", true))
        XCTAssertEqual(s0["prompt"], j0["prompt"])
        let sid = ("S", (s0.string("session")!, j0.string("session")!))
        var requests: [(String, String, JsonObject?)] = []
        for line in ["pwd", "ls", "ls -l /people", "show", "tree", "find rossi", "cd ..; pwd", "cd /families/F2; show", "show @N1@",
                     "nope", "ls /nowhere", "edit given=Marcus", "save", "help"] {
            requests.append(("POST", "api/v1/shell/{S}/run", obj("line", line)))
        }
        requests.append(("POST", "api/v1/shell/{S}/complete", obj("line", "cd /pe", "cursor", 6)))
        requests.append(("POST", "api/v1/shell/{S}/complete", obj("line", "sh")))
        requests.append(("POST", "api/v1/shell/{S}/complete", obj("line", "cd ", "cursor", 99)))
        requests.append(("POST", "api/v1/shell/{S}/run", obj("line", "cd /people/I3; edit")))
        requests.append(("POST", "api/v1/shell/{S}/run", obj("line", "pwd")))
        requests.append(("POST", "api/v1/shell/{S}/edit", obj("text", nil)))
        requests.append(("POST", "api/v1/shell/{S}/edit", obj("text", nil)))
        requests.append(("POST", "api/v1/shell/{S}/run", obj("line", "exit")))
        requests.append(("GET", "api/v1/shell/{S}", nil))
        requests.append(("DELETE", "api/v1/shell/{S}", nil))
        requests.append(("POST", "api/v1/shell/{S}/run", obj("line", "pwd")))
        let diffs = try CrossCompatTests.compare(p, requests, ids: ["F": ids, sid.0: sid.1])
        XCTAssertEqual([], diffs, diffs.prefix(10).joined(separator: "\n"))
    }

    // ---- the Swift shell on the Java daemon -------------------------------------------

    @Test func theSwiftShellWorksAttachedToTheJavaDaemon() throws {
        let p = try Pair()
        let ids = try CrossCompatTests.open(p, "cousins.ged")
        let sOut = OutputBuffer(), jOut = OutputBuffer()
        // forms come back to this editor, which renames whoever is edited
        let editor = Editor { file in
            let text = String(decoding: FileManager.default.contents(atPath: file) ?? Data(), as: UTF8.self)
            try Data(text.jReplaceFirst("(?m)^given:.*$", "given: Edited").utf8).write(to: URL(fileURLWithPath: file))
            return true
        }
        let s = try RemoteShell.open(p.swift.client, ids.0, "I3", false, PrintStream(sOut), editor)
        let j = try RemoteShell.open(p.java.client, ids.1, "I3", false, PrintStream(jOut), editor)
        XCTAssertEqual(j.prompt(), s.prompt())
        for line in ["pwd", "ls", "show", "tree", "edit", "show", "cd /nowhere", "find rossi", "save"] {
            XCTAssertEqual(try j.execute(line), try s.execute(line), line)
            XCTAssertEqual(jOut.drain().replacingOccurrences(of: p.javaDir.path, with: "DIR"),
                           sOut.drain().replacingOccurrences(of: p.swiftDir.path, with: "DIR"), line)
            XCTAssertEqual(j.prompt(), s.prompt(), line)
        }
        let sc = s.completer().complete("cd chi", 6), jc = j.completer().complete("cd chi", 6)
        XCTAssertEqual(jc.start, sc.start)
        XCTAssertEqual(jc.candidates, sc.candidates)
        XCTAssertEqual(try j.repl(LineInput.of(["ls /families", "exit"]), false), try s.repl(LineInput.of(["ls /families", "exit"]), false))
        XCTAssertEqual(jOut.drain(), sOut.drain())
        XCTAssertTrue(read(p.javaDir.appendingPathComponent("cousins.ged")).contains("1 NAME Edited /Rossi/"))
    }

    // ---- the Java shell on the Swift daemon -------------------------------------------

    @Test func theJavaShellWorksAttachedToTheSwiftDaemon() throws {
        let p = try Pair()
        let file = p.swiftDir.appendingPathComponent("cousins.ged").path
        let javaFile = p.javaDir.appendingPathComponent("cousins.ged").path
        func shell(_ home: Home, _ file: String, _ args: [String], stdin: String? = nil) throws -> (Int32, String, String) {
            try JavaDaemon.run([JavaDaemon.java!, "-jar", JavaDaemon.jar, file] + args, env: ["GEDCOM_SHELL_HOME": home.dir.path], stdin: stdin)
        }
        for args in [["-c", "pwd; ls; show"], ["-c", "edit given=Marcus occupation=Captain; show"], ["-c", "cd /nowhere"],
                     ["-H", "I9", "-c", "pwd; tree"], ["-H", "I99", "-c", "pwd"], ["--no-color", "-c", "save; ls /families"]] {
            let s = try shell(p.swift.home, file, args)
            let j = try shell(p.java.home, javaFile, args)
            XCTAssertEqual(j.0, s.0, "exit status of \(args)")
            XCTAssertEqual(j.1.replacingOccurrences(of: p.javaDir.path, with: "DIR"), s.1.replacingOccurrences(of: p.swiftDir.path, with: "DIR"),
                           "stdout of \(args)")
            XCTAssertEqual(j.2.replacingOccurrences(of: p.javaDir.path, with: "DIR"), s.2.replacingOccurrences(of: p.swiftDir.path, with: "DIR"),
                           "stderr of \(args)")
        }
        // piped input, as a script would
        let s = try shell(p.swift.home, file, [], stdin: "pwd\nls /people\nexit\n")
        let j = try shell(p.java.home, javaFile, [], stdin: "pwd\nls /people\nexit\n")
        XCTAssertEqual(j.0, s.0)
        XCTAssertEqual(j.1, s.1)
        XCTAssertTrue(read(URL(fileURLWithPath: file)).contains("1 NAME Marcus /Rossi/"), "saved by the Swift daemon")
        // status, as the Java CLI reports the Swift daemon
        let status = try JavaDaemon.run([JavaDaemon.java!, "-jar", JavaDaemon.jar, "daemon", "status"],
                                        env: ["GEDCOM_SHELL_HOME": p.swift.home.dir.path])
        XCTAssertEqual(0, status.0)
        XCTAssertTrue(status.1.contains("gedcom-shell daemon " + Server.VERSION + " at http://127.0.0.1:\(p.swift.server.port)/"), status.1)
        XCTAssertTrue(status.1.contains(file), status.1)
    }
}

/// A Java gedcom-shell daemon in a temp home on a free port, stopped (forced)
/// when dropped.
final class JavaDaemon: @unchecked Sendable {
    static let jar = ProcessInfo.processInfo.environment["GEDCOM_SHELL_JAR"]
        ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../gedcom-studio/core/target/gedcom-shell.jar").standardizedFileURL.path

    static let java: String? = {
        for p in ["/usr/bin/java", "/opt/homebrew/bin/java", "/usr/local/bin/java"] where FileManager.default.isExecutableFile(atPath: p) {
            // /usr/bin/java is a stub that fails without a JDK
            if let r = try? run([p, "-version"], env: [:]), r.0 == 0 { return p }
        }
        return nil
    }()

    static var available: Bool { java != nil && FileManager.default.fileExists(atPath: jar) }

    let dir: URL
    let home: Home
    let port: Int
    let client: DaemonClient

    init() throws {
        dir = tempDir("gsh-java-daemon")
        home = Home(dir.appendingPathComponent("home"))
        try home.create()
        port = JavaDaemon.freePort()
        write("port=\(port)\n", to: home.settingsFile)
        client = try DaemonClient.ensure(home, timeout: 30, command: [JavaDaemon.java!, "-jar", JavaDaemon.jar, "daemon", "run", "--background"])
    }

    deinit {
        _ = try? client.post("daemon/stop", obj("force", true))
        for _ in 0..<50 where DaemonClient.running(home) != nil { usleep(100_000) }
        try? FileManager.default.removeItem(at: dir)
    }

    static func freePort() -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) } }
        _ = withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
        return Int(UInt16(bigEndian: addr.sin_port))
    }

    /// Runs a command to its end: status, stdout, stderr.
    static func run(_ argv: [String], env: [String: String], stdin: String? = nil) throws -> (Int32, String, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: argv[0])
        p.arguments = Array(argv.dropFirst())
        var environment = ProcessInfo.processInfo.environment
        for (k, v) in env { environment[k] = v }
        environment.removeValue(forKey: "GEDCOM_SHELL_STANDALONE")
        p.environment = environment
        let out = Pipe(), err = Pipe(), input = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = stdin == nil ? FileHandle.nullDevice : input
        try p.run()
        if let stdin {
            input.fileHandleForWriting.write(Data(stdin.utf8))
            try input.fileHandleForWriting.close()
        }
        nonisolated(unsafe) var o = Data(), e = Data()
        let g = DispatchGroup()
        g.enter()
        DispatchQueue.global().async { o = out.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        g.enter()
        DispatchQueue.global().async { e = err.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        g.wait()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: o, as: UTF8.self), String(decoding: e, as: UTF8.self))
    }
}
