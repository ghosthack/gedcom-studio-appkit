import GedcomCore

final class ShowCommand: Command {
    private static let LABEL = 14

    private let opts = Options()
        .flag("r", "raw", "print the GEDCOM record as stored in the file")

    func name() -> String { "show" }
    func options() -> Options { opts }
    func takesPaths() -> Bool { true }
    func summary() -> String { "show the full record of a person, family, note, source or picture (at / : file summary)" }

    func usage() -> String {
        """
        show [-r] [PATH...]

        Shows every recorded fact in date order, the families the person belongs to, notes
        and change date. With no PATH, shows the current location; at the
        root, summarises the file (encoding, counts, date range, warnings).

          show                   current person or family
          show mother            the current person's mother
          show -r @F3@           raw GEDCOM for family F3
          show @S2@              source S2, and who cites it


        """ + opts.describe()
    }

    func run(_ args: [String], _ ctx: Context) throws {
        let o = try opts.parse(args)
        let paths = o.positionals.isEmpty ? [""] : o.positionals
        for i in 0..<paths.count {
            if i > 0 { ctx.out.println() }
            let loc = try ctx.nav.resolve(paths[i]).location
            let text: String
            switch loc {
            case .personDir(let p): text = o.has("raw") ? p.node.toString() : person(p, ctx)
            case .familyDir(let f): text = o.has("raw") ? f.node.toString() : family(f, ctx)
            case .root: text = o.has("raw") ? ctx.g().header()?.toString() ?? "" : summary(ctx)
            case .recordDir(let k, let r): text = o.has("raw") ? r.toString() : record(k, r, ctx)
            default: throw CommandException(ctx.fs().describe(loc) + " is a listing; use ls")
            }
            ctx.out.print(text)
        }
    }

    private static func sexWord(_ x: Person, _ female: String, _ male: String, _ other: String) -> String {
        x.sex == .FEMALE ? female : x.sex == .MALE ? male : other
    }

    private func person(_ p: Person, _ ctx: Context) -> String {
        let s = ctx.style
        let g = ctx.g()
        var out = ""
        ShowCommand.title(&out, p.name.display(), p.key(), s)
        ShowCommand.names(&out, p, s)
        let sex: String
        switch p.sex { case .MALE: sex = "male"; case .FEMALE: sex = "female"; default: sex = "unknown" }
        ShowCommand.field(&out, "Sex", sex, s)
        for e in Event.chronological(p.events) { ShowCommand.event(&out, e, s, ctx) }
        if let a = ShowCommand.age(p) { ShowCommand.field(&out, "Age", a, s) }
        ShowCommand.externalIds(&out, p.node, s)

        for f in g.familiesAsChild(p) {
            ShowCommand.section(&out, "Parents", f, s)
            if let x = f.husband.flatMap({ g.person($0) }) { ShowCommand.relative(&out, "father", x, s) }
            if let x = f.wife.flatMap({ g.person($0) }) { ShowCommand.relative(&out, "mother", x, s) }
            for x in f.children.filter({ $0 != p.id }).compactMap({ g.person($0) }) {
                ShowCommand.relative(&out, ShowCommand.sexWord(x, "sister", "brother", "sibling"), x, s)
            }
        }
        let half = g.halfSiblings(p)
        if !half.isEmpty {
            out += "\n" + s.heading("Half-siblings") + "\n"
            for x in half { ShowCommand.relative(&out, ShowCommand.sexWord(x, "half-sister", "half-brother", "half-sibling"), x, s) }
        }
        for f in g.familiesAsSpouse(p) {
            ShowCommand.section(&out, "Family", f, s)
            if let x = f.partnerOf(p.id).flatMap({ g.person($0) }) {
                ShowCommand.relative(&out, "spouse", x, s)
            } else {
                ShowCommand.line(&out, "spouse", s.dim("(unknown)"), s)
            }
            for e in Event.chronological(f.events) { ShowCommand.event(&out, e, s, ctx) }
            for x in f.children.compactMap({ g.person($0) }) {
                ShowCommand.relative(&out, ShowCommand.sexWord(x, "daughter", "son", "child"), x, s)
            }
        }
        ShowCommand.notes(&out, p.notes, s, ctx)
        ShowCommand.changed(&out, p.node, s)
        return out
    }

    private func family(_ f: Family, _ ctx: Context) -> String {
        let s = ctx.style
        let g = ctx.g()
        var out = ""
        ShowCommand.title(&out, ctx.fs().familyTitle(f), f.key(), s)
        if let x = f.husband.flatMap({ g.person($0) }) { ShowCommand.relative(&out, "husband", x, s) }
        if let x = f.wife.flatMap({ g.person($0) }) { ShowCommand.relative(&out, "wife", x, s) }
        for e in Event.chronological(f.events) { ShowCommand.event(&out, e, s, ctx) }
        ShowCommand.externalIds(&out, f.node, s)
        if !f.children.isEmpty {
            out += "\n" + s.heading("Children") + "\n"
            for x in f.children.compactMap({ g.person($0) }) {
                ShowCommand.relative(&out, ShowCommand.sexWord(x, "daughter", "son", "child"), x, s)
            }
        }
        ShowCommand.notes(&out, f.notes, s, ctx)
        ShowCommand.changed(&out, f.node, s)
        return out
    }

    private func summary(_ ctx: Context) -> String {
        let s = ctx.style
        let g = ctx.g()
        var out = ""
        ShowCommand.title(&out, g.source() ?? "(in memory)", "", s)
        if let h = g.header() {
            if let n = h.first("SOUR") {
                ShowCommand.field(&out, "Created by", (n.text("NAME").isEmpty ? n.value : n.text("NAME"))
                    + (n.text("VERS").isEmpty ? "" : " " + n.text("VERS")), s)
            }
            if let n = h.first("GEDC") { ShowCommand.field(&out, "GEDCOM", (n.text("VERS") + " " + n.text("FORM")).jStrip(), s) }
            if !h.text("DATE").isEmpty { ShowCommand.field(&out, "Exported", h.text("DATE"), s) }
        }
        let enc = g.encoding()
        ShowCommand.field(&out, "Encoding", enc.detected + (enc.mismatch() ? s.yellow("  (header says " + enc.declared + ")") : ""), s)

        let people = g.people()
        func count(_ x: Person.Sex) -> String { String(people.filter { $0.sex == x }.count) }
        ShowCommand.field(&out, "People", String(people.count) + "  (" + count(.MALE) + " male, "
            + count(.FEMALE) + " female, " + count(.UNKNOWN) + " unknown)", s)
        ShowCommand.field(&out, "Families", String(g.families().count), s)
        for k in RecordKind.allCases {
            let n = g.records(k).count
            if n > 0 { ShowCommand.field(&out, k.dirName.jSubstring(0, 1).jUpper() + k.dirName.jSubstring(1), String(n), s) }
        }
        let years = people.map { $0.birth() }.filter { $0.hasYear() }.map { $0.year }
        if let lo = years.min(), let hi = years.max() { ShowCommand.field(&out, "Births", String(lo) + " – " + String(hi), s) }
        if !g.warnings().isEmpty {
            ShowCommand.field(&out, "Warnings", s.yellow(String(g.warnings().count)), s)
            for w in g.warnings().prefix(10) { out += " ".jRepeat(ShowCommand.LABEL + 2) + s.dim(w) + "\n" }
        }
        return out
    }

    private static let LABELS: [String: String] = [
        "TITL": "Title", "AUTH": "Author", "PUBL": "Publication", "ABBR": "Short title",
        "TEXT": "Text", "REPO": "Repository", "CALN": "Call number", "FILE": "File",
        "FORM": "Format", "MEDI": "Medium", "TYPE": "Type", "DATE": "Date",
        "PLAC": "Place", "DATA": "Data", "EVEN": "Events", "AGNC": "Agency",
        "REFN": "Reference", "LANG": "Language", "MIME": "Format", "SOUR": "Source",
        "OBJE": "Media", "PAGE": "Page", "QUAY": "Quality", "RIN": "Record number",
        "_UID": "Unique id", "UID": "Unique id",
    ]

    /// A note, source or picture: its text or fields, then who uses it.
    private func record(_ kind: RecordKind, _ rec: Node, _ ctx: Context) -> String {
        let s = ctx.style
        let g = ctx.g()
        var out = ""
        let note = kind == .NOTES
        ShowCommand.title(&out, note ? "Note" : Genealogy.recordTitle(rec), Genealogy.key(rec.xref!), s)
        if note { out += (rec.value.jIsBlank ? s.dim("(empty)") : rec.value) + "\n" }
        var notes: [String] = []
        for c in rec.children() {
            switch c.tag {
            case "CHAN", "CONT", "CONC", "EXID": break
            case "NOTE", "SNOTE": if !c.isVoid() { notes.append(c.value) }
            case "FILE": ShowCommand.field(&out, "File", ShowCommand.file(c, g, s), s)
            case "TITL": if kind == .NOTES { ShowCommand.field(&out, "Title", c.value, s) }
            default: ShowCommand.fields(&out, c, 0, g, s)
            }
        }
        ShowCommand.externalIds(&out, rec, s)
        ShowCommand.notes(&out, notes, s, ctx)
        let users = g.usersOf(rec)
        out += "\n" + s.heading("Used by") + "\n"
        if users.isEmpty { out += "  " + s.dim("nobody") + "\n" }
        for u in users {
            switch u.tag {
            case "INDI": if let p = g.person(u.xref!) { ShowCommand.relative(&out, "person", p, s) }
            case "FAM":
                if let f = g.family(u.xref!) {
                    ShowCommand.line(&out, "family", s.dim(Style.pad(f.key(), 6)) + " " + ctx.fs().familyTitle(f), s)
                }
            default:
                if let k = RecordKind.of(u.tag) {
                    ShowCommand.line(&out, k.member, s.dim(Style.pad(Genealogy.key(u.xref!), 6)) + " " + Genealogy.recordTitle(u), s)
                }
            }
        }
        ShowCommand.changed(&out, rec, s)
        return out
    }

    /// A field and the lines under it, one level indented per level down.
    /// Pointers to notes, sources and pictures show what they point at.
    private static func fields(_ out: inout String, _ n: Node, _ depth: Int, _ g: Genealogy, _ s: Style) {
        let label = LABELS[n.tag] ?? n.tag
        var value = n.value
        if n.isPointer() {
            value = s.dim(Genealogy.key(n.value)) + " " + (g.pointed(n.value).map(Genealogy.recordTitle) ?? s.yellow("(missing)"))
        }
        if depth == 0 {
            field(&out, label, value, s)
        } else {
            out += "  ".jRepeat(depth) + s.dim(Style.pad(label, LABEL - 2 * depth)) + "  "
                + value.jReplace("\n", "\n" + " ".jRepeat(LABEL + 2)) + "\n"
        }
        for c in n.children() { fields(&out, c, depth + 1, g, s) }
    }

    /// A picture's file: as written, with its format, and whether it is there.
    private static func file(_ f: Node, _ g: Genealogy, _ s: Style) -> String {
        var parts = f.value.jStrip()
        let form = (f.first("FORM")?.value ?? "").jStrip()
        if !form.isEmpty { parts += "  " + s.dim("(" + form + ")") }
        if !f.text("TITL").jIsBlank { parts += "\n" + f.text("TITL").jStrip() }
        let web = f.value.jStrip().jMatches("(?i)[a-z][a-z0-9+.-]+://.*")
        if !web && g.mediaPath(f.value.jStrip()) == nil { parts += "  " + s.yellow("(not found)") }
        return parts
    }

    // ---- formatting helpers ---------------------------------------------

    /// Nicknames and other names (married, birth, aka...), one per line. A
    /// name that differs from one already shown only by accents or case
    /// (`Jose` beside `José`) is a spelling kept for searching and is
    /// skipped; `find` matches both either way.
    private static func names(_ out: inout String, _ p: Person, _ s: Style) {
        let nicks = p.nicknames()
        if !nicks.isEmpty { field(&out, nicks.count == 1 ? "Nickname" : "Nicknames", nicks.joined(separator: ", "), s) }
        var seen = Set<[UInt16]>()
        seen.insert(Array(Genealogy.fold(p.name.full()).utf16))
        var lines: [String] = []
        for o in p.otherNames() {
            if !seen.insert(Array(Genealogy.fold(o.name.full()).utf16)).inserted { continue }
            let type = o.type.jLower()
            // "aka" and "other" say no more than the heading does
            lines.append(o.name.full() + (type.isEmpty || type == "aka" || type == "other" ? "" : "  " + s.dim("(" + type + ")")))
        }
        if !lines.isEmpty { field(&out, "Also known as", lines.joined(separator: "\n"), s) }
    }

    private static func title(_ out: inout String, _ title: String, _ key: String, _ s: Style) {
        out += s.bold(title)
        if !key.isEmpty { out += "  " + s.dim(key) }
        out += "\n" + s.dim("─".jRepeat(max(20, Style.width(title) + key.jLength + 2))) + "\n"
    }

    private static func field(_ out: inout String, _ label: String, _ value: String, _ s: Style) {
        out += s.cyan(Style.pad(label, LABEL)) + "  " + value.jReplace("\n", "\n" + " ".jRepeat(LABEL + 2)) + "\n"
    }

    private static func line(_ out: inout String, _ label: String, _ value: String, _ s: Style) {
        out += "  " + s.dim(Style.pad(label, LABEL - 2)) + "  " + value + "\n"
    }

    private static func relative(_ out: inout String, _ label: String, _ p: Person, _ s: Style) {
        line(&out, label, s.dim(Style.pad(p.key(), 6)) + " " + p.label(), s)
    }

    private static func section(_ out: inout String, _ heading: String, _ f: Family, _ s: Style) {
        out += "\n" + s.heading(heading) + "  " + s.dim(f.key()) + "\n"
    }

    private static func event(_ out: inout String, _ e: Event, _ s: Style, _ ctx: Context) {
        var parts: [String] = []
        if !e.detail.isEmpty && e.detail != "Y" { parts.append(e.detail) }
        if !e.type.isEmpty { parts.append(e.type) }
        if !e.date.isEmpty() { parts.append(e.date.raw) }
        if !e.place.isEmpty { parts.append(e.place) }
        let value = parts.isEmpty ? s.dim("yes") : parts.joined(separator: ", ")
        field(&out, e.label(), value, s)
        for n in e.node.notes() {
            out += " ".jRepeat(LABEL + 2) + s.dim(ctx.g().noteText(n.value).jReplace("\n", " ")) + "\n"
        }
    }

    private static func notes(_ out: inout String, _ notes: [String], _ s: Style, _ ctx: Context) {
        if notes.isEmpty { return }
        out += "\n" + s.heading("Notes") + "\n"
        for n in notes { out += "  " + ctx.g().noteText(n).jReplace("\n", "\n  ") + "\n" }
    }

    /// GEDCOM 7 `EXID`s, one per line: `123  (http://example.com/ids)`.
    private static func externalIds(_ out: inout String, _ n: Node, _ s: Style) {
        let ids = n.all("EXID").map { x in x.value + (x.text("TYPE").isEmpty ? "" : "  " + s.dim("(" + x.text("TYPE") + ")")) }
        if !ids.isEmpty { field(&out, "External ids", ids.joined(separator: "\n"), s) }
    }

    private static func changed(_ out: inout String, _ n: Node, _ s: Style) {
        guard let c = n.first("CHAN") else { return }
        let text = c.first("DATE").map { ($0.value + " " + $0.text("TIME")).jStrip() } ?? ""
        if !text.isEmpty { out += "\n" + s.dim("changed " + text) + "\n" }
    }

    /// Age at death (or "~N" when only years are known). Living people get
    /// no age: we can't tell "alive" from "death not recorded".
    static func age(_ p: Person) -> String? {
        let b = p.birth()
        let d = p.death()
        if !b.hasYear() || !d.hasYear() { return nil }
        var years = d.astronomicalYear() - b.astronomicalYear()
        let exact = b.qualifier == .EXACT && d.qualifier == .EXACT && b.day > 0 && d.day > 0
        if exact && (d.month < b.month || d.month == b.month && d.day < b.day) { years -= 1 }
        if years < 0 { return nil }
        return (exact ? "" : "~") + String(years) + " at death"
    }
}
