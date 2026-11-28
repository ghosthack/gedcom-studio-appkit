import Foundation
import GedcomCore
import GedcomJSON

/// The JSON shapes of the API (see `docs/api.md`). Each method reads the
/// genealogy, so call them inside [Store.read].
///
/// People, families and records are named by their `key`: the id without
/// its `@`s (`I12`, `F3`, `S1`), as in the shell's paths.
final class Views {
    private let g: Genealogy
    /// The file's address in the API: `/api/v1/files/ID`.
    private let base: String
    /// Signs an address, so an `<img>` can load a picture without the token.
    private let sign: (String) -> String

    init(_ g: Genealogy, _ base: String, _ sign: @escaping (String) -> String) {
        self.g = g
        self.base = base
        self.sign = sign
    }

    private func photoUrl(_ key: String, _ n: Int) -> String {
        sign(base + "/people/" + key + "/photos/" + String(n))
    }

    // ---- people ------------------------------------------------------------

    func summary(_ p: Person) -> JsonObject {
        let photos = g.photos(p)
        let shown = !photos.isEmpty && g.mediaPath(photos[0].file) != nil
        let crop: JsonObject? = shown ? photos[0].crop.map(Views.crop) : nil
        return Json.obj(
            "key", p.key(),
            "name", p.name.display(),
            "given", p.name.given,
            "surname", p.name.surname,
            "sex", p.sex == .UNKNOWN ? "U" : p.sex.code,
            "born", p.birth().shortForm(),
            "died", p.death().shortForm(),
            "deceased", p.isDeceased(),
            "lifespan", p.lifespan().jStrip().jReplaceAll("^\\(|\\)$", ""),
            "photo", shown ? photoUrl(p.key(), 0) : nil,
            "photoCrop", crop)
    }

    private static func crop(_ c: Photo.Crop) -> JsonObject {
        Json.obj("left", c.left, "top", c.top, "width", c.width, "height", c.height)
    }

    func summary(_ id: String?) -> JsonObject? {
        id.flatMap { g.person($0) }.map(summary)
    }

    func person(_ p: Person) throws -> JsonObject {
        var out = summary(p)
        out.put("suffix", p.name.suffix)
        out.put("otherNames", try p.node.all("NAME").dropFirst().map { n -> JsonObject in
            let parts = RecordEdits.nameParts(n)
            return Json.obj("name", Name.of(n).display(), "type", parts["type"], "ref", try RecordEdits.ref(p.node, n),
                            "fields", Views.object(parts))
        })
        out.put("nicknames", p.nicknames())
        out.put("events", try Views.chronological(p.events).map { try event($0, p.node) })

        var parents: [JsonObject] = []
        for f in g.familiesAsChild(p) {
            let siblings = f.children.filter { $0 != p.id }.compactMap { g.person($0) }.map(summary)
            parents.append(Json.obj(
                "family", f.key(),
                "father", summary(f.husband),
                "mother", summary(f.wife),
                "siblings", siblings))
        }
        out.put("parents", parents)
        out.put("halfSiblings", g.halfSiblings(p).map(summary))

        var families: [JsonObject] = []
        for f in g.familiesAsSpouse(p) {
            let partner = f.partnerOf(p.id)
            families.append(Json.obj(
                "family", f.key(),
                "role", f.husband == p.id ? "husband" : "wife",
                "partner", summary(partner),
                "married", f.event("MARR").map(event),
                "divorced", f.event("DIV") != nil,
                "hidden", f.hidden(),
                "children", f.children.compactMap { g.person($0) }.map(summary)))
        }
        out.put("families", families)
        out.put("notes", notes(p.node))
        out.put("noteItems", try noteItems(p.node))
        var photos: [JsonObject] = []
        for (i, ph) in g.photos(p).enumerated() {
            let found = g.mediaPath(ph.file) != nil
            photos.append(Json.obj(
                "url", found ? photoUrl(p.key(), i) : nil,
                "file", ph.file,
                "title", ph.title,
                "date", ph.date.description,
                "crop", ph.crop.map(Views.crop)))
        }
        out.put("photos", photos)
        out.put("records", cited(p.node))
        var fields = JsonObject()
        for (f, v) in PersonForm.values(p) { fields[f.key] = .string(v) }
        out.put("fields", fields)
        out.put("present", Views.present(p))
        return out
    }

    static func object(_ m: LinkedMap<String, String>) -> JsonObject {
        var o = JsonObject()
        for (k, v) in m { o[k] = .string(v) }
        return o
    }

    /// The form rows (`birth`, `graduation`, `occupation`) the person has a
    /// record of, each with that record's `TYPE` (`Técnico Químico`, or
    /// ""). Forms show these rows even with nothing in them yet, so a `GRAD`
    /// with only a `TYPE` can be given a date, and name the row by its type.
    /// The form edits the first record of each tag, so the type is the first's.
    private static func present(_ p: Person) -> JsonObject {
        var out = JsonObject()
        for f in PersonForm.Field.allCases {
            guard let tag = f.tag(), let n = p.node.first(tag) else { continue }
            let dot = f.key.jIndexOf(".")
            let k = dot > 0 ? f.key.jSubstring(0, dot) : f.key
            if out[k] == nil { out[k] = .string((n.first("TYPE")?.value ?? "").jStrip()) }
        }
        return out
    }

    /// Events in date order, as a timeline shows them. Files list them in any
    /// order (often grouped by kind: all residences, then the rest).
    ///
    /// - A less precise date ties with a more precise one it could be: `1979`
    ///   keeps its place in the file next to `14 MAR 1979`.
    /// - An undated event stays after the event before it in the file; an
    ///   undated birth stays first.
    ///
    /// Each dated event carries the undated ones after it; the runs are then
    /// insertion-sorted, which is stable and needs no total order.
    static func chronological(_ events: [Event]) -> [Event] {
        var runs: [[Event]] = []
        for e in events {
            let dated = e.date.hasYear()
            if runs.isEmpty || dated || e.tag == "BIRT" { runs.append([]) }
            runs[runs.count - 1].append(e)
        }
        var sorted: [[Event]] = []
        for run in runs {
            var at = sorted.count
            let d = run[0].date
            if !d.hasYear() && run[0].tag == "BIRT" {
                at = 0
            } else if d.hasYear() {
                while at > 0 && after(sorted[at - 1][0].date, d) { at -= 1 }
            }
            sorted.insert(run, at: at)
        }
        return sorted.flatMap { $0 }
    }

    /// Whether `a` is surely later than `b`; an undated `a` (a leading run) never is.
    private static func after(_ a: GedDate, _ b: GedDate) -> Bool {
        if !a.hasYear() { return false }
        if a.astronomicalYear() != b.astronomicalYear() { return a.astronomicalYear() > b.astronomicalYear() }
        if a.month == 0 || b.month == 0 || a.month == b.month {
            return a.month != 0 && a.month == b.month && a.day != 0 && b.day != 0 && a.day > b.day
        }
        return a.month > b.month
    }

    /// An event of `rec`, with what an edit form needs: its `ref`, its
    /// editable `fields`, and whether it carries more (`details`: notes,
    /// sources, an address), which removing it would lose.
    func event(_ e: Event, _ rec: Node) throws -> JsonObject {
        var out = event(e)
        out.put("ref", try RecordEdits.ref(rec, e.node))
        out.put("fields", Views.object(RecordEdits.eventParts(e.node)))
        out.put("details", RecordEdits.hasDetails(e.node))
        return out
    }

    /// The notes on a record, one by one for editing: a shared note
    /// (`1 NOTE @N1@`, GEDCOM 7's `1 SNOTE @N1@`) names its record in
    /// `shared` and is edited there.
    func noteItems(_ rec: Node) throws -> [JsonObject] {
        try rec.notes().map { n in
            Json.obj("ref", try RecordEdits.ref(rec, n),
                     "text", n.isPointer() ? g.noteText(n.value) : n.value,
                     "shared", n.isPointer() ? Genealogy.key(n.value) : nil)
        }
    }

    func event(_ e: Event) -> JsonObject {
        Json.obj(
            "tag", e.tag,
            "label", e.label(),
            "type", e.type,
            "date", e.date.description,
            "year", e.date.hasYear() ? e.date.astronomicalYear() : nil,
            "place", e.place,
            // a bare `1 DEAT Y` says the event happened; its `Y` is no value to show
            "value", e.detail == "Y" ? "" : e.detail.jStrip())
    }

    /// The notes written on a record, shared ones (`@N1@`) read through.
    private func notes(_ rec: Node) -> [String] {
        rec.notes().map { g.noteText($0.value) }.filter { !$0.jIsBlank }
    }

    /// The notes, sources and media a record points at anywhere inside it.
    private func cited(_ rec: Node) -> [JsonObject] {
        var ids = LinkedMap<String, Bool>()
        Views.collect(rec, &ids)
        var out: [JsonObject] = []
        for id in ids.keys {
            if let r = g.record(id), let k = RecordKind.of(r.tag) {
                out.append(Json.obj("key", Genealogy.key(r.xref ?? ""), "kind", k.dirName, "title", Views.title(r)))
            }
        }
        return out
    }

    private static let RELATIONS: Set<String> = ["FAMC", "FAMS", "HUSB", "WIFE", "CHIL"]

    private static func collect(_ n: Node, _ into: inout LinkedMap<String, Bool>) {
        for c in n.children() {
            if c.isPointer() && !c.isVoid() && !RELATIONS.contains(c.tag) { _ = into.putIfAbsent(c.value, true) }
            collect(c, &into)
        }
    }

    private static func title(_ r: Node) -> String {
        let t = Genealogy.recordTitle(r)
        return t.jIsBlank ? Genealogy.key(r.xref ?? "") : t
    }

    // ---- families ----------------------------------------------------------

    func familyTitle(_ f: Family) -> String {
        let names = [f.husband, f.wife].compactMap { $0.flatMap { g.person($0) }?.name.display() }
        return names.isEmpty ? "(no partners)" : names.joined(separator: " & ")
    }

    func familySummary(_ f: Family) -> JsonObject {
        let marr = f.event("MARR")?.date ?? GedDate.EMPTY
        return Json.obj("key", f.key(), "title", familyTitle(f), "married", marr.shortForm(), "children", f.children.count)
    }

    func family(_ f: Family) throws -> JsonObject {
        var out = familySummary(f)
        out.put("husband", summary(f.husband))
        out.put("wife", summary(f.wife))
        out.put("children", f.children.compactMap { g.person($0) }.map(summary))
        out.put("events", try Views.chronological(f.events).map { try event($0, f.node) })
        out.put("notes", notes(f.node))
        out.put("noteItems", try noteItems(f.node))
        out.put("records", cited(f.node))
        var fields = JsonObject()
        for (k, v) in FamilyForm.values(f) { fields[k.key] = .string(v) }
        out.put("fields", fields)
        return out
    }

    // ---- notes, sources, media --------------------------------------------

    private static let LABELS: [String: String] = [
        "TITL": "Title", "AUTH": "Author", "PUBL": "Publication",
        "ABBR": "Short title", "TEXT": "Text", "REPO": "Repository",
        "CALN": "Call number", "FILE": "File", "FORM": "Format",
        "MEDI": "Medium", "TYPE": "Type", "DATE": "Date",
        "PLAC": "Place", "DATA": "Data", "EVEN": "Events",
        "AGNC": "Agency", "REFN": "Reference", "LANG": "Language",
        "MIME": "Format", "SOUR": "Source", "OBJE": "Media",
        "PAGE": "Page", "QUAY": "Quality", "RIN": "Record number",
        "_UID": "Unique id", "UID": "Unique id", "NOTE": "Note",
        "CHAN": "Changed",
    ]

    func recordSummary(_ kind: RecordKind, _ r: Node) -> JsonObject {
        var out = Json.obj("key", Genealogy.key(r.xref ?? ""), "kind", kind.dirName, "title", Views.title(r), "usedBy", g.usersOf(r).count)
        if kind == .MEDIA {
            let file = r.all("FILE").first { !$0.value.jIsBlank }
            let onDisk = file != nil && g.mediaPath(file!.value.jStrip()) != nil
            out.put("file", onDisk ? sign(base + "/media/" + Genealogy.key(r.xref ?? "") + "/file") : nil)
            out.put("mime", onDisk ? Server.contentType(file!.value.jStrip()).jReplaceFirst(";.*", "") : nil)
        }
        return out
    }

    func record(_ kind: RecordKind, _ r: Node) throws -> JsonObject {
        var out = recordSummary(kind, r)
        out.put("text", kind == .NOTES ? r.value : "")
        var fields: [JsonObject] = []
        for c in r.children() { try field(&fields, r, c, 0) }
        out.put("fields", fields)
        var users: [JsonObject] = []
        for u in g.usersOf(r) {
            switch u.tag {
            case "INDI":
                if let p = g.person(u.xref ?? "") {
                    users.append(Json.obj("kind", "person", "key", p.key(), "title", p.label(), "person", summary(p)))
                }
            case "FAM":
                if let f = g.family(u.xref ?? "") {
                    users.append(Json.obj("kind", "family", "key", f.key(), "title", familyTitle(f)))
                }
            default:
                if let k = RecordKind.of(u.tag) {
                    users.append(Json.obj("kind", k.dirName, "key", Genealogy.key(u.xref ?? ""), "title", Views.title(u)))
                }
            }
        }
        out.put("users", users)
        if kind != .MEDIA {
            out.put("file", nil)
            out.put("mime", nil)
        }
        return out
    }

    private func field(_ out: inout [JsonObject], _ root: Node, _ n: Node, _ depth: Int) throws {
        var value = n.value
        var link: String?, linkKind: String?
        if n.isPointer() {
            let target = g.pointed(n.value)
            value = target.map(Views.title) ?? "(missing " + Genealogy.key(n.value) + ")"
            if let target {
                link = Genealogy.key(n.value)
                linkKind = RecordKind.of(target.tag)?.dirName
            }
        }
        out.append(Json.obj("label", Views.LABELS[n.tag] ?? n.tag, "tag", n.tag, "value", value, "depth", depth,
                            "link", link, "linkKind", linkKind, "ref", try RecordEdits.path(root, n),
                            "editable", RecordEdits.editableLine(n)))
        for c in n.children() { try field(&out, root, c, depth + 1) }
    }

    // ---- trees -------------------------------------------------------------

    /// `p` with their ancestors `up` generations deep.
    func pedigree(_ p: Person, _ up: Int) -> JsonObject {
        var out = summary(p)
        if up > 0 {
            out.put("father", g.father(p).map { pedigree($0, up - 1) })
            out.put("mother", g.mother(p).map { pedigree($0, up - 1) })
        }
        return out
    }

    /// `p` with their partners' families and descendants `down` generations deep.
    func descendants(_ p: Person, _ down: Int, _ seen: inout Set<String>) -> JsonObject {
        var out = summary(p)
        if !seen.insert(p.id).inserted { return out } // a loop in the file
        if down > 0 {
            var families: [JsonObject] = []
            for f in g.familiesAsSpouse(p) {
                var children: [JsonObject] = []
                for c in f.children.compactMap({ g.person($0) }) { children.append(descendants(c, down - 1, &seen)) }
                families.append(Json.obj(
                    "family", f.key(),
                    "partner", summary(f.partnerOf(p.id)),
                    "married", f.event("MARR").map(event),
                    "divorced", f.event("DIV") != nil,
                    "hidden", f.hidden(),
                    "children", children))
            }
            out.put("families", families)
        }
        return out
    }
}
