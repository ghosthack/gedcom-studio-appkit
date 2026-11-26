import AppKit
import Testing
import GedcomClient
import GedcomJSON
@testable import GedcomStudioKit

/// The window against a real (Java) daemon: the logic of UiTest and EchoUiTest
/// that doesn't depend on pixels: what pages, the sidebar and the forms show and
/// send, and edits made elsewhere reaching an open page and form.
@MainActor
@Suite(.serialized, .enabled(if: TestDaemon.available, "needs java and core/target/gedcom-shell.jar"))
struct WindowTests {
    init() { Prefs.enabled = false }

    func window(_ fixture: String) async throws -> (MainWindow, Api, Model.FileInfo) {
        let (home, client) = TestDaemon.shared!
        let conn = Connection(home: home, client: client)
        let w = MainWindow(connection: conn)
        let path = TestDaemon.copyFixture(fixture)
        w.start(path)
        try await until("the file to open") { w.file != nil && w.pagesShown > 0 }
        return (w, Api(conn), w.file!)
    }

    func until(_ what: String, _ seconds: Double = 15, _ ok: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !ok() {
            if Date() > end { Issue.record(Comment(rawValue: "timed out waiting for " + what)); return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// Every string the page's text fields show.
    func texts(_ v: NSView?) -> [String] {
        guard let v else { return [] }
        var out: [String] = []
        if let t = v as? NSTextField { out.append(t.stringValue) }
        if let b = v as? NSButton { out.append(b.title) }
        for s in v.subviews { out += texts(s) }
        if let sv = v as? NSScrollView { out += texts(sv.documentView) }
        return out
    }

    func close(_ w: MainWindow, _ f: Model.FileInfo, _ api: Api) {
        w.saveState()
        _ = try? api.close(f.id, force: true)
        w.window?.close()
    }

    @Test func testOpensAtTheHomePersonWithTheSidebarFilled() async throws {
        let (w, api, f) = try await window("mediciFamily.ged")
        XCTAssertEqual(.personPage(f.home), w.current)
        try await until("the sidebar") { !w.sidebar.people.isEmpty }
        XCTAssertEqual(45, w.sidebar.people.count)
        XCTAssertEqual("45 people", w.sidebar.count.stringValue)
        XCTAssertEqual("Cosimo de' Medici the Elder", w.crumb)
        let shown = texts(w.page)
        XCTAssertTrue(shown.contains("Cosimo de' Medici the Elder"), "\(shown)")
        XCTAssertTrue(shown.contains("Contessina de' Bardi"))
        XCTAssertTrue(w.statusBar.file.stringValue.hasPrefix("45 people  ·  11 families"), w.statusBar.file.stringValue)
        close(w, f, api)
    }

    @Test func testBackAndForwardThroughPlaces() async throws {
        let (w, api, f) = try await window("mediciFamily.ged")
        var shown = w.pagesShown
        w.go(.familyPage("F1"))
        try await until("the family") { w.pagesShown > shown }
        XCTAssertEqual("Family F1", w.crumb)
        shown = w.pagesShown
        w.go(.ancestors(f.home, depth: 4))
        try await until("the chart") { w.pagesShown > shown }
        shown = w.pagesShown
        w.back()
        try await until("back") { w.pagesShown > shown }
        XCTAssertEqual(.familyPage("F1"), w.current)
        shown = w.pagesShown
        w.forward()
        try await until("forward") { w.pagesShown > shown }
        XCTAssertEqual(.ancestors(f.home, depth: 4), w.current)
        close(w, f, api)
    }

    @Test func testAMissingKeyShowsNotFound() async throws {
        let (w, api, f) = try await window("mediciFamily.ged")
        let shown = w.pagesShown
        w.go(.personPage("I999"))
        try await until("the error page") { w.pagesShown > shown }
        XCTAssertTrue(texts(w.page).contains("Not found"), "\(texts(w.page))")
        close(w, f, api)
    }

    @Test func testAnEditMadeElsewhereReachesTheOpenPageAndTheSidebar() async throws {
        let (w, api, f) = try await window("mediciFamily.ged")
        try await until("the sidebar") { !w.sidebar.people.isEmpty }
        // the shell or the web app renames the person shown
        let key = f.home
        _ = try await Screenshots.background { try api.editPerson(f.id, key, set: ["given": "Cosimo Pater"], seen: [:]) }
        try await until("the page to follow") { w.crumb.hasPrefix("Cosimo Pater") }
        try await until("the sidebar to follow") { w.sidebar.people.contains { $0.name.hasPrefix("Cosimo Pater") } }
        try await until("the unsaved count") { w.sidebar.fileDetail.stringValue.contains("1 unsaved edit") }
        close(w, f, api)
    }

    @Test func testAnUntouchedFormSendsNothingAndATypedNameIsSentWithWhatItShowed() async throws {
        let (w, api, f) = try await window("mediciFamily.ged")
        let defs = try await Screenshots.background { try api.fields() }
        let p = try await Screenshots.background { try api.person(f.id, f.home) }
        nonisolated(unsafe) var sent: JsonObject?
        let d = EditDialog(owner: w.window!, title: "Edit", subtitle: "", face: NSView(), kind: "person", replyKey: "person",
                           defs: defs.person, dates: defs.dates, content: EditDialog.Content.of(p),
                           save: { body in sent = body; return JsonObject() }, done: { _ in }, openRecord: { _ in })
        XCTAssertTrue(d.request().isEmpty)
        XCTAssertEqual("Cosimo", d.field("given"))
        d.setField("given", "Cosimo il Vecchio")
        let r = d.request()
        XCTAssertEqual("{\"given\":\"Cosimo il Vecchio\"}", Json.write(r["set"] ?? .null))
        XCTAssertEqual("{\"given\":\"Cosimo\"}", Json.write(r["seen"] ?? .null))
        d.save()
        try await until("the save") { sent != nil }
        d.dispose()
        close(w, f, api)
    }

    @Test func testAnOpenFormHearsOfAnEditElsewhere() async throws {
        let (w, api, f) = try await window("mediciFamily.ged")
        let defs = try await Screenshots.background { try api.fields() }
        let p = try await Screenshots.background { try api.person(f.id, f.home) }
        let d = EditDialog(owner: w.window!, title: "Edit", subtitle: "", face: NSView(), kind: "person", replyKey: "person",
                           defs: defs.person, dates: defs.dates, content: EditDialog.Content.of(p),
                           save: { _ in JsonObject() }, done: { _ in }, openRecord: { _ in })
        d.externalChange(EditDialog.Content.of(p))
        XCTAssertNil(d.bannerMessage)  // nothing changed: nothing said
        var changed = p
        changed.fields["given"] = "Someone else"
        d.externalChange(EditDialog.Content.of(changed))
        XCTAssertTrue(d.bannerMessage?.contains("just changed elsewhere") ?? false, d.bannerMessage ?? "nil")
        d.dispose()
        close(w, f, api)
    }

    @Test func testSavingWritesTheFileAndSaysSo() async throws {
        let (w, api, f) = try await window("test_divorce.ged")
        _ = try await Screenshots.background { try api.editPerson(f.id, f.home, set: ["occupation": "Sailor"], seen: [:]) }
        let reply = try await Screenshots.background { try api.save(f.id, force: false, as: nil) }
        XCTAssertEqual(true, reply.bool("saved"))
        let text = try String(contentsOfFile: f.path, encoding: .utf8)
        XCTAssertTrue(text.contains("OCCU Sailor"))
        close(w, f, api)
    }
}
