/// Edits to the parts of a record the apps show beyond the fixed form
/// fields: each event (`RESI:2`, its type, date, place and value), the notes,
/// the other names and nicknames, and any line of a note, source or media
/// record.
///
/// Every edit names what it changes by a `ref` and carries what the editor
/// was shown (`seen`). All are checked before any is applied: a part changed
/// elsewhere meanwhile is a [Conflict] (as in [Records.againstSeen]), a bad
/// value an [IllegalArgumentException], and either way nothing is written.
public enum RecordEdits {

    /// What an edit changed, for the reply: `RESI:1.date`, `1981` → `MAR 1981`.
    public struct Change: Equatable, Sendable {
        public let field: String
        public let before: String
        public let after: String
        public init(_ field: String, _ before: String, _ after: String) {
            self.field = field
            self.before = before
            self.after = after
        }
    }

    /// Checked edits, ready to apply: nothing is written until [apply()],
    /// so a caller can check several kinds of edit before applying any.
    public struct Plan {
        public let changes: [Change]
        private let writer: () -> Void

        public init(_ changes: [Change], _ writer: @escaping () -> Void) {
            self.changes = changes
            self.writer = writer
        }

        public static let NONE = Plan([], {})
        public func isEmpty() -> Bool { changes.isEmpty }
        public func apply() { writer() }
    }

    /// One edit of a listed item: change parts of `ref`, add one, or remove `ref`.
    public enum Op {
        case edit(ref: String?, seen: LinkedMap<String, String>, set: LinkedMap<String, String>)
        case add(tag: String?, set: LinkedMap<String, String>)
        case remove(ref: String?, seen: LinkedMap<String, String>)
    }

    // ---- refs ------------------------------------------------------------------

    /// `TAG:i`: the i-th (from 0) line tagged TAG directly under `rec`.
    public static func ref(_ rec: Node, _ child: Node) throws -> String {
        var i = 0
        for c in rec.children() {
            if c === child { return child.tag + ":" + String(i) }
            if c.tag == child.tag { i += 1 }
        }
        throw IllegalStateException(child.tag + " is not under " + rec.tag)
    }

    private static let REF = JRegex("([A-Z_][A-Z0-9_]*):(\\d{1,6})")

    private static func resolve(_ rec: Node, _ ref: String?, _ what: String) throws -> Node {
        guard let m = REF.matches(ref ?? "") else {
            throw IllegalArgumentException("'" + (ref ?? "null") + "' is not a " + what + " reference")
        }
        let want = Int(m.group(2)!)!
        var i = 0
        for c in rec.children() where c.tag == m.group(1)! {
            if i == want { return c }
            i += 1
        }
        throw Conflict(what + " " + ref! + " was removed meanwhile; nothing was applied")
    }

    // ---- events ----------------------------------------------------------------

    public static let EVENT_PARTS = ["type", "date", "place", "value"]

    /// Tags of the family events; the other event tags are a person's.
    public static let FAMILY_EVENTS: Set<String> = ["MARR", "DIV", "ENGA", "MARB", "MARC", "MARL", "MARS", "ANUL", "DIVF"]
    /// Tags shared by people and families.
    private static let EITHER: Set<String> = ["EVEN", "FACT", "CENS", "RESI"]
    /// Facts whose line value is the point (`1 OCCU Sailor`), not a "Y" flag.
    public static let ATTRIBUTES: Set<String> = ["OCCU", "EDUC", "RELI", "TITL", "NATI", "DSCR", "PROP", "NCHI", "NMR", "FACT"]

    public static func personEvent(_ tag: String) -> Bool {
        Event.isEventTag(tag) && (!FAMILY_EVENTS.contains(tag) || EITHER.contains(tag))
    }

    public static func familyEvent(_ tag: String) -> Bool {
        FAMILY_EVENTS.contains(tag) || EITHER.contains(tag)
    }

    /// An event's editable parts, as the API shows them in `fields`. The
    /// place is the `PLAC` line (an address-only event shows its address,
    /// but edits write a `PLAC`).
    public static func eventParts(_ ev: Node) -> LinkedMap<String, String> {
        var out = LinkedMap<String, String>()
        out["type"] = ev.text("TYPE")
        out["date"] = ev.text("DATE")
        out["place"] = ev.text("PLAC")
        out["value"] = ev.value == "Y" ? "" : ev.value.jStrip()
        return out
    }

    /// True if removing the event would lose more than its type, date, place
    /// and value: notes, sources, an address, an age...
    public static func hasDetails(_ ev: Node) -> Bool {
        ev.children().contains { !["TYPE", "DATE", "PLAC"].contains($0.tag) }
    }

    public static func personEvents(_ g: Genealogy, _ p: Person, _ ops: [Op]) throws -> Plan {
        try events(g, p.node, ops, personEvent, { PersonForm.create(p.node, $0, "") })
    }

    public static func familyEvents(_ g: Genealogy, _ f: Family, _ ops: [Op]) throws -> Plan {
        try events(g, f.node, ops, familyEvent, { FamilyForm.create(f.node, $0) })
    }

    private static func events(_ g: Genealogy, _ rec: Node, _ ops: [Op], _ allowed: @escaping (String) -> Bool,
                               _ create: @escaping (String) -> Node) throws -> Plan {
        let g7 = g.isGedcom7()
        var plan: [() -> Void] = []
        var changes: [Change] = []
        var stale: [String] = []
        for op in ops {
            switch op {
            case let .edit(ref, seen, set):
                let ev = try event(rec, ref, allowed)
                let now = eventParts(ev)
                let wanted = try parts(set, now, ref ?? "null", g7, ev.tag)
                let requested = checked(now, seen, wanted, ref ?? "null", &stale)
                try requiresType(ev.tag, merged(now, requested), ref ?? "null")
                for (k, v) in requested { changes.append(Change(ref! + "." + k, now[k]!, v)) }
                plan.append { setParts(ev, requested) }
            case let .add(tagIn, set):
                let tag = tagIn?.jStrip().jUpper() ?? ""
                if !allowed(tag) { throw IllegalArgumentException("'" + (tagIn ?? "null") + "' is not an event that can be added here") }
                var empty = LinkedMap<String, String>()
                EVENT_PARTS.forEach { empty[$0] = "" }
                var wanted = try parts(set, empty, tag, g7, tag)
                wanted.removeAll { _, v in v.isEmpty }
                try requiresType(tag, merged(empty, wanted), tag)
                for (k, v) in wanted { changes.append(Change("+" + tag + "." + k, "", v)) }
                if wanted.isEmpty { changes.append(Change("+" + tag, "", "Y")) }
                let w = wanted
                plan.append { setParts(create(tag), w) }
            case let .remove(ref, seen):
                let ev = try event(rec, ref, allowed)
                let now = eventParts(ev)
                for (k, v) in seen where now.containsKey(k) && !Records.clean(v).jEquals(now[k]!) {
                    stale.append(ref! + "." + k + " is now " + shown(now[k]!) + " (was " + shown(v) + ")")
                }
                changes.append(Change("-" + ref!, ev.tag, ""))
                plan.append { rec.remove(ev) }
            }
        }
        try conflictIfStale(stale)
        return Plan(changes) { plan.forEach { $0() } }
    }

    private static func event(_ rec: Node, _ ref: String?, _ allowed: (String) -> Bool) throws -> Node {
        let ev = try resolve(rec, ref, "event")
        if !allowed(ev.tag) { throw IllegalArgumentException(ref! + " is not an event") }
        return ev
    }

    /// The requested parts, cleaned (a date in GEDCOM form), unknown parts refused.
    private static func parts(_ set: LinkedMap<String, String>, _ now: LinkedMap<String, String>, _ ref: String, _ g7: Bool,
                              _ tag: String) throws -> LinkedMap<String, String> {
        var out = LinkedMap<String, String>()
        for (k, value) in set {
            if !EVENT_PARTS.contains(k) { throw IllegalArgumentException("unknown event part '" + k + "'") }
            var v = Records.clean(value)
            if k == "date" { v = try Records.date(ref + ".date", v, now["date"], g7) }
            if k == "value" && !ATTRIBUTES.contains(tag) && v.jEqualsIgnoreCase("Y") { v = "" }
            out[k] = v
        }
        return out
    }

    private static func merged(_ now: LinkedMap<String, String>, _ requested: LinkedMap<String, String>) -> LinkedMap<String, String> {
        var m = now
        m.putAll(requested)
        return m
    }

    /// GEDCOM wants a `TYPE` on a generic event or fact: "First communion".
    private static func requiresType(_ tag: String, _ parts: LinkedMap<String, String>, _ ref: String) throws {
        if (tag == "EVEN" || tag == "FACT") && parts["type"]!.isEmpty {
            throw IllegalArgumentException(ref + ": an " + (tag == "EVEN" ? "event" : "fact") + " needs a type, such as 'First communion'")
        }
    }

    /// `wanted` less what was typed back as shown; a part changed elsewhere since is noted as stale.
    private static func checked(_ now: LinkedMap<String, String>, _ seen: LinkedMap<String, String>, _ wanted: LinkedMap<String, String>,
                                _ ref: String, _ stale: inout [String]) -> LinkedMap<String, String> {
        var out = LinkedMap<String, String>()
        for (k, value) in wanted {
            let was = seen[k].map { Records.clean($0) }
            if let was, value.jEquals(was) { continue }
            let current = now[k]!
            if let was, !current.jEquals(was) && !current.jEquals(value) {
                stale.append(ref + "." + k + " is now " + shown(current) + " (was " + shown(was) + ")")
            }
            if !current.jEquals(value) { out[k] = value }
        }
        return out
    }

    /// Writes parts in GEDCOM's order (`TYPE`, `DATE`, `PLAC`), keeping other sub-lines.
    private static func setParts(_ ev: Node, _ parts: LinkedMap<String, String>) {
        if let v = parts["type"] { line(ev, "TYPE", v, 0) }
        if let v = parts["date"] { line(ev, "DATE", v, ev.first("TYPE") != nil ? 1 : 0) }
        if let v = parts["place"] {
            let at = (ev.first("TYPE") != nil ? 1 : 0) + (ev.first("DATE") != nil ? 1 : 0)
            line(ev, "PLAC", v, at)
        }
        if let v = parts["value"] { ev.setValue(v) }
        // an event with nothing to say is still a fact: `1 DEAT Y`
        let said = ev.first("DATE") != nil || ev.first("PLAC") != nil
        if !ATTRIBUTES.contains(ev.tag) {
            if !said && ev.value.isEmpty { ev.setValue("Y") } else if said && ev.value == "Y" { ev.setValue("") }
        }
    }

    private static func line(_ parent: Node, _ tag: String, _ value: String, _ index: Int) {
        let existing = parent.first(tag)
        if value.isEmpty {
            if let existing { parent.remove(existing) }
        } else if let existing {
            existing.setValue(value)
        } else {
            parent.insert(index, tag, value)
        }
    }

    // ---- notes -----------------------------------------------------------------

    /// Edits of the notes written on a record (`1 NOTE text`). A shared note
    /// (`1 NOTE @N1@`) is only linked here: its text is edited on its own
    /// page, and removing it here unlinks it.
    public static func notes(_ g: Genealogy, _ rec: Node, _ ops: [Op]) throws -> Plan {
        var plan: [() -> Void] = []
        var changes: [Change] = []
        var stale: [String] = []
        for op in ops {
            switch op {
            case let .edit(ref, seen, set):
                let n = try note(rec, ref)
                if n.isPointer() {
                    throw IllegalArgumentException(ref! + " is the shared note " + Genealogy.key(n.value) + ": edit it on its own page")
                }
                let text = noteText(set["text"])
                let was = seen["text"]
                if let was, noteText(was).jEquals(text) { continue }
                if let was, !n.value.jEquals(noteText(was)) && !n.value.jEquals(text) {
                    stale.append(ref! + " was changed meanwhile")
                }
                changes.append(Change(ref!, n.value, text))
                plan.append(text.isEmpty ? { rec.remove(n) } : { n.setValue(text) })
            case let .add(_, set):
                let text = noteText(set["text"])
                if text.isEmpty { continue }
                changes.append(Change("+NOTE", "", text))
                plan.append { rec.insertBefore(NOTE_BEFORE, "NOTE", text) }
            case let .remove(ref, seen):
                let n = try note(rec, ref)
                if let was = seen["text"], !n.isPointer() && !n.value.jEquals(noteText(was)) {
                    stale.append(ref! + " was changed meanwhile")
                }
                changes.append(Change("-" + ref!, n.value, ""))
                plan.append { rec.remove(n) }
            }
        }
        try conflictIfStale(stale)
        return Plan(changes) { plan.forEach { $0() } }
    }

    private static let NOTE_BEFORE = ["SOUR", "OBJE", "REFN", "RIN", "EXID", "CHAN", "_UID"]

    private static func note(_ rec: Node, _ ref: String?) throws -> Node {
        let n = try resolve(rec, ref, "note")
        if n.tag != "NOTE" && n.tag != "SNOTE" { throw IllegalArgumentException(ref! + " is not a note") }
        return n
    }

    /// A note's text, its lines kept, trailing spaces and blank edges dropped.
    static func noteText(_ s: String?) -> String {
        guard let s else { return "" }
        return s.jReplace("\r\n", "\n").jReplace("\r", "\n").jLines().map { $0.jStripTrailing() }
            .joined(separator: "\n").jStrip()
    }

    // ---- other names and nicknames ---------------------------------------------

    public static let NAME_PARTS = ["given", "surname", "type"]

    /// A further name's parts (`NAME:1`): given, surname and type (`aka`, `married`, `birth`...).
    public static func nameParts(_ name: Node) -> LinkedMap<String, String> {
        let v = name.value
        let a = v.jIndexOf("/"), b = a < 0 ? -1 : v.jIndexOf("/", from: a + 1)
        let given = a < 0 ? v.jStrip()
            : (v.jSubstring(0, a) + (b < 0 ? "" : " " + v.jSubstring(b + 1))).jStrip().jReplaceAll("\\s+", " ")
        let surname = a < 0 ? "" : v.jSubstring(a + 1, b < 0 ? v.jLength : b).jStrip()
        var out = LinkedMap<String, String>()
        out["given"] = given
        out["surname"] = surname
        out["type"] = name.text("TYPE")
        return out
    }

    /// Edits of the person's further names (`NAME:1` on; the first is the form's).
    public static func names(_ g: Genealogy, _ p: Person, _ ops: [Op]) throws -> Plan {
        let rec = p.node
        var plan: [() -> Void] = []
        var changes: [Change] = []
        var stale: [String] = []
        for op in ops {
            switch op {
            case let .edit(ref, seen, set):
                let n = try furtherName(rec, ref)
                let now = nameParts(n)
                let wanted = try nameRequest(set)
                let requested = checked(now, seen, wanted, ref!, &stale)
                let after = merged(now, requested)
                if after["given"]!.isEmpty && after["surname"]!.isEmpty {
                    throw IllegalArgumentException(ref! + ": a name needs a given name or a surname (remove it instead)")
                }
                for (k, v) in requested { changes.append(Change(ref! + "." + k, now[k]!, v)) }
                plan.append { setName(n, after, requested) }
            case let .add(_, set):
                let wanted = try nameRequest(set)
                let after = merged(["given": "", "surname": "", "type": ""], wanted)
                if after["given"]!.isEmpty && after["surname"]!.isEmpty { continue }
                for (k, v) in after where !v.isEmpty { changes.append(Change("+NAME." + k, "", v)) }
                plan.append { setName(rec.insertAfter(["NAME"], "NAME", ""), after, after) }
            case let .remove(ref, seen):
                let n = try furtherName(rec, ref)
                let now = nameParts(n)
                for (k, v) in seen where now.containsKey(k) && !Records.clean(v).jEquals(now[k]!) {
                    stale.append(ref! + "." + k + " is now " + shown(now[k]!))
                }
                changes.append(Change("-" + ref!, n.value, ""))
                plan.append { rec.remove(n) }
            }
        }
        try conflictIfStale(stale)
        return Plan(changes) { plan.forEach { $0() } }
    }

    private static func furtherName(_ rec: Node, _ ref: String?) throws -> Node {
        let n = try resolve(rec, ref, "name")
        if n.tag != "NAME" { throw IllegalArgumentException(ref! + " is not a name") }
        if rec.first("NAME") === n { throw IllegalArgumentException(ref! + " is the main name: edit it with given and surname") }
        return n
    }

    private static func nameRequest(_ set: LinkedMap<String, String>) throws -> LinkedMap<String, String> {
        var out = LinkedMap<String, String>()
        for (k, value) in set {
            if !NAME_PARTS.contains(k) { throw IllegalArgumentException("unknown name part '" + k + "'") }
            let v = Records.clean(value)
            if v.jContains("/") { throw IllegalArgumentException(k + " can't contain '/'") }
            out[k] = v
        }
        return out
    }

    private static func setName(_ n: Node, _ after: LinkedMap<String, String>, _ changed: LinkedMap<String, String>) {
        let given = after["given"]!
        let surname = after["surname"]!
        if changed.containsKey("given") || changed.containsKey("surname") {
            // words written after the surname (`María /López/ de Pérez`) are shown at the end of
            // `given`; they go back after the surname while they still end it
            let v = n.value
            let a = v.jIndexOf("/"), b = a < 0 ? -1 : v.jIndexOf("/", from: a + 1)
            let tail = b < 0 ? "" : v.jSubstring(b + 1).jStrip().jReplaceAll("\\s+", " ")
            let keepTail = !tail.isEmpty && !surname.isEmpty && (given.jEquals(tail) || given.jEndsWith(" " + tail))
            let front = keepTail ? given.jSubstring(0, given.jLength - tail.jLength).jStrip() : given
            n.setValue(surname.isEmpty ? given : (front + " /" + surname + "/" + (keepTail ? " " + tail : "")).jStrip())
        }
        if changed.containsKey("given"), let x = n.first("GIVN") { if given.isEmpty { n.remove(x) } else { x.setValue(given) } }
        if changed.containsKey("surname"), let x = n.first("SURN") { if surname.isEmpty { n.remove(x) } else { x.setValue(surname) } }
        if changed.containsKey("type") { line(n, "TYPE", after["type"]!, 0) }
    }

    /// Replaces the nicknames (`NICK` under the first name) with `wanted`.
    /// `seen` is the list the editor showed; another change since is a conflict.
    public static func nicknames(_ p: Person, _ seen: [String]?, _ wanted: [String]) throws -> Plan {
        let rec = p.node
        let now = p.nicknames()
        var want: [String] = []
        for w in wanted.map(Records.clean) where !w.isEmpty && !want.contains(where: { $0.jEquals(w) }) { want.append(w) }
        if want == now { return Plan.NONE }
        if let seen, seen.map(Records.clean) != now {
            throw Conflict("changed elsewhere meanwhile: nicknames are now " + (now.isEmpty ? "empty" : "'" + now.joined(separator: ", ") + "'") + "; nothing was applied")
        }
        guard let name = rec.first("NAME") else { throw IllegalArgumentException("give a name before nicknames") }
        let w = want
        return Plan([Change("nicknames", now.joined(separator: ", "), want.joined(separator: ", "))]) {
            for n in rec.all("NAME") { n.all("NICK").forEach { n.remove($0) } }
            for nick in w { name.insertAfter(["NPFX", "GIVN", "NICK"], "NICK", nick) }
        }
    }

    // ---- lines of notes, sources and media -------------------------------------

    /// A line's place in a record: the indexes of its ancestors' children,
    /// from the record down (`3.1` is the second line under the fourth).
    public static func path(_ rec: Node, _ line: Node) throws -> String {
        var out: [Int] = []
        if !pathTo(rec, line, &out) { throw IllegalStateException("not in the record") }
        return out.map(String.init).joined(separator: ".")
    }

    private static func pathTo(_ at: Node, _ target: Node, _ out: inout [Int]) -> Bool {
        let kids = at.children()
        for i in 0..<kids.count {
            out.append(i)
            if kids[i] === target || pathTo(kids[i], target, &out) { return true }
            out.removeLast()
        }
        return false
    }

    private static let PATH = JRegex("\\d{1,5}(\\.\\d{1,5}){0,8}")
    private static let TAG = JRegex("_?[A-Z][A-Z0-9_]{0,30}")
    /// Lines whose value the reader works out, not the person editing.
    private static let STRUCTURAL: Set<String> = ["CHAN", "CONT", "CONC"]

    private static func line(_ rec: Node, _ path: String?) throws -> Node {
        guard let path, PATH.isMatch(path) else { throw IllegalArgumentException("'" + (path ?? "null") + "' is not a line reference") }
        var n = rec
        for i in path.jSplit("\\.") {
            let k = Int(i)!
            if k >= n.children().count { throw Conflict("line " + path + " was removed meanwhile; nothing was applied") }
            n = n.children()[k]
        }
        return n
    }

    /// Whether the apps may change a line's value: not a link to a record and
    /// not a change stamp. (Links and stamps can still be removed.)
    public static func editableLine(_ n: Node) -> Bool {
        !n.isPointer() && !STRUCTURAL.contains(n.tag) && !n.children().contains { $0.tag == "CHAN" }
    }

    /// Edits of a note, source or media record: its own text (a note's) and its lines.
    ///
    /// - `text`: the record's own value (a note's text), with what was seen;
    /// - an [Op.edit] sets `value` of the line at `ref` (a path), an
    ///   [Op.remove] removes it (with what lies under it), an [Op.add]
    ///   adds `tag` with `value` under `set.under` (a path, or "" for the
    ///   record itself), last among its siblings.
    public static func lines(_ g: Genealogy, _ rec: Node, _ seenText: String?, _ text: String?, _ ops: [Op]) throws -> Plan {
        var plan: [() -> Void] = []
        var changes: [Change] = []
        var stale: [String] = []
        if let text {
            let t = noteText(text)
            if let seenText, !noteText(seenText).jEquals(rec.value) && !rec.value.jEquals(t) { stale.append("the text was changed meanwhile") }
            if !t.jEquals(rec.value) {
                if rec.tag == "NOTE" && t.isEmpty { throw IllegalArgumentException("a note needs some text") }
                changes.append(Change("text", rec.value, t))
                plan.append { rec.setValue(t) }
            }
        }
        // resolve every line before changing any, so paths mean what the editor saw
        for op in ops {
            switch op {
            case let .edit(ref, seen, set):
                let n = try line(rec, ref)
                if !editableLine(n) { throw IllegalArgumentException("line " + ref! + " (" + n.tag + ") can't be edited") }
                let isText = n.tag == "TEXT" || n.tag == "NOTE"
                var v = isText ? noteText(set["value"]) : Records.clean(set["value"] ?? "")
                if n.tag == "DATE" { v = try Records.date("line " + ref!, v, n.value, g.isGedcom7()) }
                let was = seen["value"]
                if let was, (isText ? noteText(was) : Records.clean(was)).jEquals(v) { continue }
                if let was, !n.value.jEquals(was) && !n.value.jEquals(v) {
                    stale.append("line " + ref! + " (" + n.tag + ") is now " + shown(n.value) + " (was " + shown(was) + ")")
                }
                if v.isEmpty && n.children().isEmpty { throw IllegalArgumentException("line " + ref! + ": empty (remove it instead)") }
                changes.append(Change(ref! + " " + n.tag, n.value, v))
                let value = v
                plan.append { n.setValue(value) }
            case let .remove(ref, seen):
                let n = try line(rec, ref)
                if let was = seen["tag"], was != n.tag { stale.append("line " + ref! + " is now " + n.tag + " (was " + was + ")") }
                let parent = try parentOf(rec, ref!)
                changes.append(Change("-" + ref! + " " + n.tag, n.value, ""))
                plan.append { parent.remove(n) }
            case let .add(tagIn, set):
                let tag = tagIn?.jStrip().jUpper() ?? ""
                if !TAG.isMatch(tag) || STRUCTURAL.contains(tag) {
                    throw IllegalArgumentException("'" + (tagIn ?? "null") + "' is not a tag that can be added")
                }
                let under = set["under"] ?? ""
                let parent = under.isEmpty ? rec : try line(rec, under)
                var v = Records.clean(set["value"] ?? "")
                if tag == "DATE" { v = try Records.date(tag, v, "", g.isGedcom7()) }
                if v.isEmpty { throw IllegalArgumentException(tag + " needs a value") }
                if v.jStartsWith("@") { throw IllegalArgumentException("links to records can't be added here") }
                changes.append(Change("+" + (under.isEmpty ? "" : under + " ") + tag, "", v))
                let value = v
                plan.append { parent.insertBefore(["CHAN"], tag, value) }
            }
        }
        try conflictIfStale(stale)
        return Plan(changes) { plan.forEach { $0() } }
    }

    private static func parentOf(_ rec: Node, _ path: String) throws -> Node {
        let dot = path.jLastIndexOf(".")
        return dot < 0 ? rec : try line(rec, path.jSubstring(0, dot))
    }

    // ---- applying --------------------------------------------------------------

    /// Applies checked plans to a person's record, stamps it, and returns the re-read person.
    @discardableResult
    public static func apply(_ g: Genealogy, _ p: Person, _ plans: [Plan]) -> Person {
        plans.forEach { $0.apply() }
        Records.touch(p.node, g.isGedcom7())
        return g.updated(p)
    }

    @discardableResult
    public static func apply(_ g: Genealogy, _ f: Family, _ plans: [Plan]) -> Family {
        plans.forEach { $0.apply() }
        Records.touch(f.node, g.isGedcom7())
        return g.updated(f)
    }

    public static func apply(_ g: Genealogy, _ record: Node, _ plan: Plan) {
        plan.apply()
        Records.touch(record, g.isGedcom7())
        g.updated(record)
    }

    // ---- shared ----------------------------------------------------------------

    private static func conflictIfStale(_ stale: [String]) throws {
        if !stale.isEmpty {
            throw Conflict("changed elsewhere meanwhile: " + stale.joined(separator: "; ") + "; nothing was applied")
        }
    }

    private static func shown(_ v: String) -> String { v.isEmpty ? "empty" : "'" + v + "'" }
}
