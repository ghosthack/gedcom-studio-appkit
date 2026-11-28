import AppKit
import GedcomClient
import GedcomJSON

/// A development tool, not a test (port of the Java `Screenshots`): renders
/// the main window, the charts and the dialogs to PNGs, in the light and the
/// dark theme, against a running daemon (started if needed, from
/// `GEDCOM_SHELL_HOME`). It draws the views itself, so it needs no screen
/// recording permission.
///
/// `"Gedcom Studio" --screenshots OUT_DIR FILE.ged`
@MainActor
enum Screenshots {
    static func run(_ out: URL, _ gedFile: String) async throws {
        Prefs.enabled = false
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let home = Home.fromEnvironment()
        let client = try await background { try DaemonClient.ensure(home, timeout: 25) }
        let conn = Connection(home: home, client: client)
        let api = Api(conn)
        let info = try await background { try api.open(gedFile) }
        let id = info.id
        let families = try await background { try api.families(id) }
        let sources = try await background { try api.records(id, kind: "sources", q: nil) }
        let notes = try await background { try api.records(id, kind: "notes", q: nil) }
        let media = try await background { try api.records(id, kind: "media", q: nil) }

        let win = MainWindow(connection: conn)
        win.showWindow(nil)
        win.window!.setFrame(NSRect(x: 60, y: 60, width: 1280, height: 820), display: true)
        win.start(gedFile)
        await settle(2.5)
        for theme in [Theme.light, Theme.dark] {
            let t = theme == .light ? "light" : "dark"
            win.setTheme(theme)
            await settle(1)
            let home = info.home
            await nav(win, .personPage(home))
            await settle(1.5)  // let the pictures arrive
            shoot(win.window!, out.appendingPathComponent("main-\(t).png"))
            await nav(win, .ancestors(home, depth: 4))
            shoot(win.window!, out.appendingPathComponent("pedigree-\(t).png"))
            await nav(win, .descendants(home, depth: 3))
            shoot(win.window!, out.appendingPathComponent("descendants-\(t).png"))
            if let f = families.first {
                await nav(win, .familyPage(f.key))
                shoot(win.window!, out.appendingPathComponent("family-\(t).png"))
            }
            if let m = media.first {
                await nav(win, .recordPage(m.key))
                shoot(win.window!, out.appendingPathComponent("media-\(t).png"))
            }
            if let s = sources.first {
                await nav(win, .recordPage(s.key))
                shoot(win.window!, out.appendingPathComponent("source-\(t).png"))
            }
            await nav(win, .recordList("families"))
            shoot(win.window!, out.appendingPathComponent("families-\(t).png"))
            await nav(win, .warnings)
            shoot(win.window!, out.appendingPathComponent("warnings-\(t).png"))
            await nav(win, .welcome)
            shoot(win.window!, out.appendingPathComponent("welcome-\(t).png"))

            // a search, and a toast
            await nav(win, .personPage(home))
            win.sidebar.search.stringValue = "john"
            win.sidebar.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            await settle(1.2)
            win.toast.show("added Ana Bianchi I7 · given: Ana · surname: Bianchi · sex: F\nAna Bianchi I7 is now a child of Marco Bianchi in F2",
                           error: false, action: "Open Ana") {}
            await settle(0.5)
            shoot(win.window!, out.appendingPathComponent("search-toast-\(t).png"))
            win.sidebar.search.stringValue = ""
            win.sidebar.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            win.toast.dismiss()

            // the edit dialogs: a person's with a refused date, a family's, a source's and a note's
            let defs = try await background { try api.fields() }
            let person = try await background { try api.person(id, home) }
            let d = EditDialog(owner: win.window!, title: "Edit " + person.summary.displayName,
                               subtitle: "Changes go to the daemon right away; save the file (⌘S) to write them.",
                               face: EditDialog.face(win.images, person.summary), kind: "person", replyKey: "person",
                               defs: defs.person, dates: defs.dates, content: EditDialog.Content.of(person),
                               save: { _ in JsonObject() }, done: { _ in }, openRecord: { _ in })
            d.present()
            let resi = person.events.first { $0.tag == "RESI" }
            d.showRefusal((resi?.ref ?? "BIRT:0") + ".date: 'sometime in june' is not a GEDCOM date; use 12 JUN 1850, JUN 1850, 1850, ABT 1850, …")
            await settle(0.8)
            shoot(d.window!, out.appendingPathComponent("edit-\(t).png"))
            d.dispose()
            await settle(0.4)
            if let fk = families.first?.key {
                let family = try await background { try api.family(id, fk) }
                let fd = EditDialog(owner: win.window!, title: "Edit " + family.title, subtitle: "Family \(fk).",
                                    face: NSImageView(image: Icons.tinted("family", 32, Ui.accent)), kind: "family", replyKey: "family",
                                    defs: defs.family, dates: defs.dates, content: EditDialog.Content.of(family),
                                    save: { _ in JsonObject() }, done: { _ in }, openRecord: { _ in })
                fd.present()
                fd.addNewEvent("EVEN")
                await settle(0.5)
                shoot(fd.window!, out.appendingPathComponent("edit-family-\(t).png"))
                fd.dispose()
                await settle(0.4)
            }
            for key in [sources.first?.key, notes.first?.key].compactMap({ $0 }) {
                let rec = try await background { try api.record(id, key) }
                let rd = RecordEditDialog(owner: win.window!, record: rec, save: { _ in JsonObject() }, done: { _ in })
                rd.present()
                await settle(0.5)
                shoot(rd.window!, out.appendingPathComponent("edit-\(key)-\(t).png"))
                rd.dispose()
                await settle(0.4)
            }

            // add a relative, link an existing person
            let add = RelativeDialogs.AddRelative(owner: win.window!, images: win.images, person: person, relation: "child",
                                                  dates: defs.dates, adder: { _, _, _, _, _ in throw DaemonClient.IOError("no") },
                                                  done: { _ in })
            add.present()
            await settle(0.5)
            shoot(add.window!, out.appendingPathComponent("add-relative-\(t).png"))
            add.dispose()
            await settle(0.4)
            let link = RelativeDialogs.Link(owner: win.window!, images: win.images, person: person,
                                            search: { q in try api.people(id, q: q, sort: "name", limit: 300) },
                                            linker: { _, _ in throw DaemonClient.IOError("no") }, done: { _ in })
            link.present()
            await settle(1.5)
            shoot(link.window!, out.appendingPathComponent("link-\(t).png"))
            link.dispose()
            await settle(0.4)

            if !person.photos.isEmpty {
                let pv = PhotoViewer(owner: win.window!, images: win.images, photos: person.photos, index: 0, title: person.summary.displayName)
                pv.show()
                await settle(1.5)
                shoot(pv.window!, out.appendingPathComponent("photo-\(t).png"))
                pv.dispose()
            }
        }
        win.saveState()
    }

    static func background<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in
            Bg.run(work, { c.resume(returning: $0) }, { c.resume(throwing: $0) })
        }
    }

    static func nav(_ w: MainWindow, _ p: Place) async {
        let before = w.pagesShown
        w.go(p)
        for _ in 0..<60 where w.pagesShown == before { await settle(0.1) }
        await settle(0.6)
    }

    static func settle(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
    }

    /// Draws the window's views (with the title bar and toolbar when AppKit lets
    /// them be cached) into a PNG at twice the size.
    static func shoot(_ w: NSWindow, _ file: URL) {
        let root = w.contentView?.superview ?? w.contentView!
        root.layoutSubtreeIfNeeded()
        root.displayIfNeeded()
        guard let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { return }
        root.cacheDisplay(in: root.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) { try? data.write(to: file) }
        print("wrote " + file.path)
    }
}
