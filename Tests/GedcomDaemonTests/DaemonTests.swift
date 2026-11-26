import Foundation
import GedcomClient
import GedcomCore
@testable import GedcomDaemon
import GedcomJSON
import GedcomShell
import Testing

/// The daemon end to end: a real server on a free port, spoken to over HTTP.
/// Port of `DaemonTest`.
@Suite final class DaemonTests {
    let t: TestServer
    var client: DaemonClient { t.client }
    let ged: URL
    var id: String

    init() throws {
        t = try TestServer()
        ged = t.dir.appendingPathComponent("cousins.ged")
        write(Fixtures.COUSINS, to: ged)
        id = try t.client.post("files", obj("path", ged.path)).string("id")!
    }

    private func f(_ rest: String) -> String { "files/" + id + "/" + rest }

    @Test func onlyOneDaemonAtATime() throws {
        let second = try Server(t.home, Server.Config("127.0.0.1", 0), PrintStream(OutputBuffer()))
        XCTAssertFalse(try second.start(), "the lock is held")
    }

    @Test func everythingButPingNeedsTheToken() throws {
        XCTAssertEqual(200, try t.raw("GET", "/api/v1/ping", nil).status)
        XCTAssertEqual(401, try t.raw("GET", "/api/v1/files", nil).status)
        XCTAssertEqual(401, try t.raw("GET", "/api/v1/files", "wrong").status)
        XCTAssertEqual(200, try t.raw("GET", "/api/v1/files", client.token).status)
        XCTAssertEqual(404, try t.raw("GET", "/api/v2/files", client.token).status)
    }

    @Test func opensAFileUnderAStableId() throws {
        let again = try client.post("files", obj("path", ged.path))
        XCTAssertEqual(.string(id), again["id"])
        XCTAssertEqual(9, again["people"])
        let files = try client.get("files")
        XCTAssertEqual(1, list(files["files"]).count)
        XCTAssertEqual(.string(try Workspace.realPath(ged.path)), list(files["recent"]).first?["path"])
        XCTAssertEqual(422, status { try self.client.post("files", obj("path", self.t.dir.appendingPathComponent("nope.ged").path)) })
    }

    @Test func searchesAndShowsPeople() throws {
        let found = try client.get(f("people?q=rossi&sort=born"))
        XCTAssertEqual(5, found["total"])
        XCTAssertEqual("Giovanni Rossi", list(found["people"]).first?["name"])
        let luca = try client.get(f("people/i7"))
        XCTAssertEqual("I7", luca["key"])
        let parents = list(luca["parents"])[0]
        XCTAssertEqual("Marco Rossi", map(parents["father"])["name"])
        XCTAssertEqual("Sofia Verdi", map(list(luca["families"])[0]["partner"])["name"])
        XCTAssertEqual("", map(luca["fields"])["occupation"])
        let pedigree = try client.get(f("people/I9/pedigree?depth=3"))
        XCTAssertEqual("Marco Rossi", map(map(pedigree["father"])["father"])["name"])
        XCTAssertEqual(404, status { try self.client.get(self.f("people/I99")) })
    }

    @Test func editsAreCheckedAgainstWhatWasSeen() throws {
        let seen = map(try client.get(f("people/I3"))["fields"])
        let r = try client.post(f("people/I3/edit"), obj("set", obj("born", "3 mar 1851", "occupation", "Sailor"), "seen", seen))
        let changes = list(r["changes"])
        XCTAssertEqual(1, changes.count, "an untouched value is no request")
        XCTAssertEqual("3 MAR 1851", changes.first?["after"])

        // another front end, still holding the old values, changes the same field
        let e = refusal { try self.client.post(self.f("people/I3/edit"), obj("set", obj("birth.date", "1851"), "seen", seen)) }
        XCTAssertEqual(409, e.status)
        XCTAssertEqual(true, e.body["conflict"])
        XCTAssertTrue(e.message.contains("birth.date is now '3 MAR 1851'"), e.message)

        XCTAssertEqual(422, status { try self.client.post(self.f("people/I3/edit"), obj("set", obj("born", "whenever"))) })
        XCTAssertEqual(422, status { try self.client.post(self.f("people/I3/edit"), obj("set", obj("wings", "2"))) })
        XCTAssertEqual(400, status { try self.client.post(self.f("people/I3/edit"), obj("set", obj("given", 3))) })
        XCTAssertEqual(true, try client.get("files/" + id)["dirty"])
    }

    @Test func addsLinksAndUnlinksWithTheShellsRules() throws {
        let added = try client.post(f("people/I9/add"), obj("relation", "child", "name", "Nina Rossi", "sex", "F", "fields", obj("born", "1935")))
        let nina = map(added["person"])
        XCTAssertEqual("Nina Rossi", nina["name"])
        XCTAssertEqual("1935", nina["born"])
        XCTAssertEqual("Elena Rossi", map(list(nina["parents"])[0]["mother"])["name"])

        let luca = try client.get(f("people/I7"))
        XCTAssertEqual(1, list(luca["families"]).count)
        let refused = refusal { try self.client.post(self.f("people/I7/link"), obj("person", "I1", "as", "children")) }
        XCTAssertEqual(422, refused.status)
        XCTAssertTrue(refused.message.contains("ancestor"), refused.message)

        let unlinked = try client.post(f("people/I9/unlink"), obj("path", "children/" + str(nina["key"])))
        XCTAssertTrue(str(unlinked["message"]).contains("Nina Rossi"), str(unlinked["message"]))
        XCTAssertEqual(400, status { try self.client.post(self.f("people/I9/unlink"), obj("path", "../I1")) })
    }

    @Test func savesAndRefusesAFileChangedOnDisk() throws {
        _ = try client.post(f("people/I9/edit"), obj("set", obj("occupation", "Pilot")))
        let saved = try client.post(f("save"), obj())
        XCTAssertEqual(true, saved["saved"])
        XCTAssertTrue(read(ged).contains("1 OCCU Pilot"))
        XCTAssertEqual(false, try client.get("files/" + id)["dirty"])

        _ = try client.post(f("people/I9/edit"), obj("set", obj("occupation", "Doctor")))
        Thread.sleep(forTimeInterval: 1.1) // a coarse file clock must see the change
        write(read(ged) + "\n", to: ged)
        let e = refusal { try self.client.post(self.f("save"), obj()) }
        XCTAssertEqual(409, e.status)
        XCTAssertEqual(true, e.body["changedOnDisk"])
        XCTAssertEqual(true, try client.post(f("save"), obj("force", true))["saved"])
    }

    @Test func changesWakeWaitingClients() throws {
        let rev = num(try client.get("files/" + id)["revision"])
        let client = self.client, path = f("changes?after=\(rev)&wait=20")
        let got = BlockingQueue<Int64>()
        Thread.detachNewThread { got.add((try? client.getLong(path))?.int64("revision") ?? -1) }
        Thread.sleep(forTimeInterval: 0.2)
        _ = try client.post(f("people/I9/edit"), obj("set", obj("given", "Elio")))
        let woke = got.poll(10)
        XCTAssertNotNil(woke)
        XCTAssertTrue((woke ?? -1) > rev)
    }

    @Test func shellSessionsRunCommandsAndRoundTripForms() throws {
        let s = try client.post(f("shell"), obj("home", "I3")).string("session")!
        var step = try client.post("shell/" + s + "/run", obj("line", "pwd; ls"))
        XCTAssertTrue(str(step["output"]).contains("/people/I3"), str(step["output"]))
        XCTAssertEqual(false, step["exit"])

        step = try client.post("shell/" + s + "/run", obj("line", "edit"))
        let form = str(map(step["edit"])["text"])
        XCTAssertTrue(form.contains("occupation:"), form)
        step = try client.post("shell/" + s + "/edit", obj("text", form.jReplaceFirst("(?m)^occupation:.*$", "occupation: Admiral")))
        XCTAssertTrue(str(step["output"]).contains("Sailor → Admiral"), str(step["output"]))
        XCTAssertEqual("Admiral", map(try client.get(f("people/I3"))["fields"])["occupation"], "the web sees the shell's edit")

        let c = try client.post("shell/" + s + "/complete", obj("line", "cd chi", "cursor", 6))
        XCTAssertEqual("children", list(c["candidates"]).first?["text"])

        XCTAssertEqual(true, try client.post("shell/" + s + "/run", obj("line", "exit"))["exit"])
        _ = try client.delete("shell/" + s)
        XCTAssertEqual(404, status { try self.client.post("shell/" + s + "/run", obj("line", "ls")) })
    }

    @Test func picturesGoByTheirSignedAddressOnly() throws {
        try Data([0xFF, 0xD8, 0xFF, 0x00]).write(to: t.dir.appendingPathComponent("elena.jpg"))
        write(Fixtures.COUSINS.replacingOccurrences(of: "0 @I9@ INDI\n", with: "0 @I9@ INDI\n1 OBJE\n2 FILE elena.jpg\n"), to: ged)
        _ = try client.post(f("close"), obj("force", true))
        id = try client.post("files", obj("path", ged.path)).string("id")!
        let photo = str(try client.get(f("people/I9"))["photo"])
        XCTAssertFalse(photo.isEmpty)
        XCTAssertTrue(photo.contains("?sig="), photo)
        let ok = try t.raw("GET", photo, nil)
        XCTAssertEqual(200, ok.status)
        XCTAssertEqual("image/jpeg", ok.headers["content-type"] ?? "")
        XCTAssertEqual(401, try t.raw("GET", photo.replacingOccurrences(of: "photos/0", with: "photos/1"), nil).status,
                       "the signature is for one address")
        XCTAssertEqual(401, try t.raw("GET", String(photo.dropLast(2)) + "xx", nil).status)
        XCTAssertEqual(JsonValue.null, map(list(try client.get(f("people?q=giovanni"))["people"]).first.map { .object($0) })["photo"])
    }

    @Test func stoppingWithUnsavedEditsAsksFirstAndKeepsACopy() throws {
        _ = try client.post(f("people/I9/edit"), obj("set", obj("occupation", "Pilot")))
        XCTAssertEqual(409, status { try self.client.post("daemon/stop", obj()) })
        t.stop()
        let copies = try FileManager.default.contentsOfDirectory(atPath: t.home.recoveryDir.path)
        XCTAssertEqual(1, copies.count)
        if let copy = copies.first {
            XCTAssertTrue(read(t.home.recoveryDir.appendingPathComponent(copy)).contains("1 OCCU Pilot"))
        }
        XCTAssertFalse(read(ged).contains("Pilot"), "the file itself is untouched")
        XCTAssertFalse(FileManager.default.fileExists(atPath: t.home.stateFile.path))
    }

    @Test func fieldDefinitionsDescribeTheForms() throws {
        let fields = try client.get("fields")
        let person = list(fields["person"])
        let birth = person.first { $0["key"] == "birth.date" }
        XCTAssertNotNil(birth)
        XCTAssertEqual("date", birth?["kind"])
        XCTAssertEqual("life", birth?["group"])
        XCTAssertEqual("Birth date", birth?["label"])
        XCTAssertTrue(list(fields["family"]).contains { $0["key"] == "divorced" && $0["kind"] == "yesno" })
        let hidden = list(fields["family"]).last
        XCTAssertEqual(["hidden", "Hidden", "yesno"], [hidden?["key"], hidden?["label"], hidden?["kind"]])
    }

    @Test func theWebAppIsServedWithAStrictPolicy() throws {
        let index = try t.raw("GET", "/", nil)
        XCTAssertEqual(200, index.status)
        XCTAssertTrue((index.headers["content-security-policy"] ?? "").contains("script-src 'self'"))
        XCTAssertEqual(404, try t.raw("GET", "/../../etc/passwd.txt", nil).status)
    }

    @Test func familiesAreSearchedAndAPartnerFillsAnEmptyPlace() throws {
        let found = try client.get(f("families?q=verdi%20rossi"))
        XCTAssertEqual(["F3", "F4"], keys(list(found["families"])))

        // a family with one partner, and a new husband for it
        let nina = map(try client.post(f("people"), obj("name", "Nina /Neri/", "sex", "F"))["person"])
        let ninaKey = str(nina["key"])
        _ = try client.post(f("people/" + ninaKey + "/add"), obj("relation", "child", "name", "Ugo Neri"))
        let family = str(list(try client.get(f("people/" + ninaKey))["families"]).first?["family"])
        let r = try client.post(f("people/" + ninaKey + "/add"), obj("relation", "spouse", "name", "Rino Neri", "sex", "M", "family", family))
        XCTAssertFalse(str(r["message"]).contains("\n"), "one line: " + str(r["message"]))
        let fam = try client.get(f("families/" + family))
        XCTAssertEqual("Rino Neri", map(fam["husband"])["name"])
        XCTAssertEqual(1, list(fam["children"]).count, "the same family, not a new one")
        XCTAssertEqual(422, status { try self.client.post(self.f("people/" + ninaKey + "/add"),
                                                          obj("relation", "spouse", "name", "X Y", "family", family)) })
    }

    @Test func changesSayWhichDaemonCounted() throws {
        let c = try client.get(f("changes?after=-1&wait=0"))
        XCTAssertEqual(try client.get("daemon")["instance"], c["instance"])
        XCTAssertEqual(c["instance"], try client.get("files/" + id)["instance"])
        XCTAssertEqual(400, status { try self.client.get(self.f("changes?after=x")) })
    }

    @Test func summariesCarryThePhotoCrop() throws {
        try Data([0xFF, 0xD8]).write(to: t.dir.appendingPathComponent("group.jpg"))
        write(Fixtures.COUSINS.replacingOccurrences(of: "0 @I9@ INDI\n",
              with: "0 @I9@ INDI\n1 OBJE\n2 FILE group.jpg\n2 _CROP\n3 LEFT 10\n3 TOP 20\n3 WIDTH 30\n3 HEIGHT 40\n"), to: ged)
        _ = try client.post(f("close"), obj("force", true))
        id = try client.post("files", obj("path", ged.path)).string("id")!
        let elena = list(try client.get(f("people?q=elena"))["people"])[0]
        XCTAssertEqual(.object(["left": 10, "top": 20, "width": 30, "height": 40]), elena["photoCrop"])
    }

    // ---- beyond the Java test: the transport and the files it keeps ---------------

    @Test func repliesCarryTheHeadersJavaSends() throws {
        let r = try t.raw("GET", "/api/v1/files", client.token)
        XCTAssertEqual("application/json; charset=utf-8", r.headers["content-type"])
        XCTAssertEqual("no-store", r.headers["cache-control"])
        XCTAssertEqual("nosniff", r.headers["x-content-type-options"])
        XCTAssertEqual("DENY", r.headers["x-frame-options"])
        XCTAssertEqual("no-referrer", r.headers["referrer-policy"])
        let unauthorized = try t.raw("GET", "/api/v1/files", nil)
        XCTAssertEqual("Bearer", unauthorized.headers["www-authenticate"])
        XCTAssertEqual("{\"error\":\"a token is needed: open the address `gedcom-shell daemon pair` prints\"}", unauthorized.body)
        let js = try t.raw("GET", "/js/app.js", nil)
        XCTAssertEqual("text/javascript; charset=utf-8", js.headers["content-type"])
        XCTAssertEqual("public, max-age=300", js.headers["cache-control"])
        XCTAssertEqual("no-cache", try t.raw("GET", "/sw.js", nil).headers["cache-control"])
        XCTAssertEqual(200, try t.raw("GET", "/some/route", nil).status, "the app routes in the page")
        XCTAssertEqual(405, try t.raw("POST", "/index.html", nil).status)
        let bad = try rawRequest("POST", "http://127.0.0.1:\(t.server.port)/api/v1/files", client.token, body: Data("{nope".utf8))
        XCTAssertEqual(400, bad.status)
        XCTAssertTrue(bad.body.hasPrefix("{\"error\":\"bad JSON: "), bad.body)
    }

    @Test func daemonJsonAndRecentJsonAreJavasFormats() throws {
        let state = try Json.parseObject(read(t.home.stateFile))
        XCTAssertEqual(["app", "api", "version", "instance", "pid", "started", "bind", "port", "scheme", "home", "connect"], state.keys)
        XCTAssertEqual(.int(Int64(getpid())), state["pid"])
        XCTAssertEqual(.int(Int64(t.server.port)), state["port"])
        XCTAssertEqual("127.0.0.1", state["connect"])
        XCTAssertEqual(.array([.string(try Workspace.realPath(ged.path))]), try Json.parse(read(t.home.recentFile)))
        // the id is the first 6 bytes of the real path's SHA-256
        XCTAssertEqual(id, Workspace.idOf(try Workspace.realPath(ged.path)))
        XCTAssertEqual(12, id.count)
        XCTAssertEqual(["id", "name", "path", "gedcom", "encoding", "people", "families", "records", "dirty", "dirtyCount",
                        "changedOnDisk", "revision", "instance", "home", "warnings"], try client.get("files/" + id).keys)
    }

    @Test func aRecentFileOpensAgainByItsId() throws {
        _ = try client.post(f("close"), obj())
        XCTAssertEqual(0, list(try client.get("files")["files"]).count)
        XCTAssertEqual(false, list(try client.get("files")["recent"]).first?["open"])
        XCTAssertEqual("Elena Rossi", try client.get(f("people/I9"))["name"], "asking for it by id opens it")
        _ = try client.post(f("forget"), obj())
        t.stop()
        try t.startServer()
        XCTAssertEqual(404, status { try self.client.get(self.f("people/I9")) }, "forgotten")
    }
}
