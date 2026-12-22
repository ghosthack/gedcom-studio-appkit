import Foundation

/// The second and later events and facts of a kind in the person form:
/// `residence.2.place`, `census.3.date`, `occupation.2`. `NOUN.N` is the
/// N-th line recorded with the field's tag, in file order; `NOUN.1` is the
/// plain field (`residence.1.place` is `residence.place`).
///
/// A number one past the last recorded adds one (`residence.3.place` when
/// there are two). Emptying a numbered fact removes it, and an event left
/// with no date or place is removed, unless it holds sources or notes, when
/// it is kept as `TAG Y`. The writing is [RecordEdits]'s, as for the apps'
/// event edits.
public enum Numbered {

    /// The `n`-th (from 1) record of `field`'s tag, for that field's part.
    public struct Key: Hashable, Sendable {
        public let field: PersonForm.Field
        public let n: Int

        public init(_ field: PersonForm.Field, _ n: Int) {
            self.field = field
            self.n = n
        }

        public func key() -> String {
            switch field.part {
            case .DATE: return field.noun() + "." + String(n) + ".date"
            case .PLACE: return field.noun() + "." + String(n) + ".place"
            default: return field.noun() + "." + String(n)
            }
        }

        /// The part of the event it writes: `date`, `place` or `value`.
        func part() -> String {
            switch field.part {
            case .DATE: return "date"
            case .PLACE: return "place"
            default: return "value"
            }
        }
    }

    /// A person-form field name, as [anyField] reads it: Java's `Object`,
    /// a [PersonForm.Field] or a [Key].
    public enum AnyField: Hashable, Sendable {
        case plain(PersonForm.Field)
        case numbered(Key)
    }

    /// One change, as shown after an edit: `residence.2.place`, `Lyon` → `Paris`.
    public struct Change: Equatable, Sendable {
        public let key: String
        public let before: String
        public let after: String
        public init(_ key: String, _ before: String, _ after: String) {
            self.key = key
            self.before = before
            self.after = after
        }
    }

    /// Checked changes and the plan that writes them.
    public struct Result {
        public let changes: [Change]
        public let plan: RecordEdits.Plan
        public static let NONE = Result(changes: [], plan: RecordEdits.Plan.NONE)
        public func isEmpty() -> Bool { changes.isEmpty }
    }

    private static let NUMBERED = JRegex("(.+?)\\.?(\\d{1,4})(?:\\.(date|place))?")

    /// Reads `residence.2.place`, `occupation.2`, `census.3` (the date, as
    /// `census` is) and the aliases the plain fields take (`emigrated.2`).
    public static func parse(_ name: String) -> Key? {
        let n = name.jStrip().jLower().jReplace("_", ".").jReplace("-", ".")
        guard let m = NUMBERED.matches(n), let number = Int(m.group(2)!), number >= 1 else { return nil }
        let base = m.group(1)! + (m.group(3).map { "." + $0 } ?? "")
        guard let f = PersonForm.Field.parse(base), f.tagValue != nil else { return nil }
        return Key(f, number)
    }

    /// A person-form field name: a [PersonForm.Field] (`residence.1.place`
    /// is one), or a [Key] for a second or later record.
    public static func anyField(_ name: String) -> AnyField? {
        if let plain = PersonForm.Field.parse(name) { return .plain(plain) }
        guard let k = parse(name) else { return nil }
        return k.n == 1 ? .plain(k.field) : .numbered(k)
    }

    /// The form key of a field from [anyField].
    public static func keyOf(_ field: AnyField) -> String {
        switch field {
        case .plain(let f): return f.key
        case .numbered(let k): return k.key()
        }
    }

    /// The records of `tag` on `rec`, in file order.
    static func recorded(_ rec: Node, _ tag: String?) -> [Node] {
        guard let tag else { return [] }
        return rec.children().filter { $0.tag == tag }
    }

    /// The numbered fields of the second and later records of `field`'s kind,
    /// with their values.
    static func values(_ rec: Node, _ field: PersonForm.Field) -> LinkedMap<String, String> {
        var out = LinkedMap<String, String>()
        let all = recorded(rec, PersonForm.recordedTag(rec, field))
        if all.count > 1 {
            for i in 1..<all.count { _ = out.put(Key(field, i + 1).key(), part(all[i], field)) }
        }
        return out
    }

    /// Every numbered field the person's form shows, with its value.
    public static func values(_ p: Person) -> LinkedMap<String, String> {
        var out = LinkedMap<String, String>()
        for f in PersonForm.Field.allCases where f.tagValue != nil { out.putAll(values(p.node, f)) }
        return out
    }

    private static func part(_ ev: Node, _ f: PersonForm.Field) -> String {
        switch f.part {
        case .DATE: return ev.text("DATE")
        case .PLACE: return ev.text("PLAC")
        default: return ev.value.jReplace("\n", " ")
        }
    }

    /// Checks `requested` against the person as they are and, when the form
    /// showed them, against what it showed (`seen`, by [Key.key]; a field
    /// missing from it is not checked). `fields` are the plain-field changes
    /// made with these: a first record they add can be followed by a second.
    ///
    /// Throws [Conflict] if a requested field was changed meanwhile, and
    /// [IllegalArgumentException] with a user-facing message.
    public static func diff(_ g: Genealogy, _ p: Person, _ seen: LinkedMap<String, String>,
                            _ requested: LinkedMap<Key, String>, _ fields: [PersonForm.Change]) throws -> Result {
        if requested.isEmpty { return Result.NONE }
        let rec = p.node
        let g7 = g.isGedcom7()
        // tag → number → part → value
        var tags: [String] = []
        var byTag: [String: [Int: LinkedMap<Key, String>]] = [:]
        for (k, v) in requested {
            guard let tag = PersonForm.recordedTag(rec, k.field) else {
                throw IllegalArgumentException(k.key() + ": this record's christening (CHR) is its baptism; use baptism."
                    + String(k.n) + (k.field.part == .PLACE ? ".place" : ".date"))
            }
            if byTag[tag] == nil { tags.append(tag) }
            _ = byTag[tag, default: [:]][k.n, default: LinkedMap()].put(k, v)
        }

        var changes: [Change] = []
        var ops: [RecordEdits.Op] = []
        var stale: [String] = []
        for tag in tags {
            let all = recorded(rec, tag)
            let count = all.count
            let firstAdded = count == 0 && fields.contains { tag == PersonForm.recordedTag(rec, $0.field) && !$0.after.isEmpty }
            var next = max(count, firstAdded ? 1 : 0) + 1
            let numbers = byTag[tag]!
            for n in numbers.keys.sorted() {
                let parts = numbers[n]!
                if n <= count {
                    try edit(all[n - 1], try RecordEdits.ref(rec, all[n - 1]), parts, seen, g7, &changes, &ops, &stale)
                } else {
                    var wanted = LinkedMap<String, String>()
                    for (k, v) in parts {
                        let value = try normalize(k, v, "", g7)
                        if !value.isEmpty { _ = wanted.put(k.part(), value) }
                    }
                    if wanted.isEmpty { continue } // an empty new line adds nothing
                    let first = parts.keys[0].field
                    let noun = first.noun()
                    if next == 1 {
                        throw IllegalArgumentException(noun + "." + String(n) + ": there is no " + noun + " yet; set "
                            + noun + (first.isAttribute() ? "" : ".date or " + noun + ".place") + " first")
                    }
                    if n != next {
                        throw IllegalArgumentException(noun + "." + String(n) + ": " + String(next - 1)
                            + " recorded, so the next one is " + noun + "." + String(next))
                    }
                    next += 1
                    for k in parts.keys {
                        if let v = wanted[k.part()] { changes.append(Change(k.key(), "", v)) }
                    }
                    ops.append(.add(tag: tag, set: wanted))
                }
            }
        }
        if !stale.isEmpty {
            throw Conflict("changed elsewhere meanwhile: " + stale.joined(separator: "; ") + "; nothing was applied")
        }
        if ops.isEmpty { return Result.NONE }
        return Result(changes: changes, plan: try RecordEdits.personEvents(g, p, ops))
    }

    private static func edit(_ ev: Node, _ ref: String, _ parts: LinkedMap<Key, String>, _ seen: LinkedMap<String, String>,
                             _ g7: Bool, _ changes: inout [Change], _ ops: inout [RecordEdits.Op],
                             _ stale: inout [String]) throws {
        let now = RecordEdits.eventParts(ev)
        var set = LinkedMap<String, String>()
        var rows: [Change] = []
        for (k, v) in parts {
            let current = now[k.part()] ?? ""
            let wanted = try normalize(k, v, current, g7)
            let was = seen[k.key()].map { Records.clean($0) }
            if let was, wanted == was { continue } // typed back as shown
            if let was, current != was, current != wanted {
                stale.append(k.key() + " is now " + shown(current) + " (was " + shown(was) + ")")
            }
            if current == wanted { continue }
            _ = set.put(k.part(), wanted)
            rows.append(Change(k.key(), current, wanted))
        }
        if set.isEmpty { return }
        var after = now
        after.putAll(set)
        let key = parts.keys[0]
        let noun = key.field.noun() + "." + String(key.n)
        let empty: Bool
        if key.field.isAttribute() {
            empty = (after["value"] ?? "").isEmpty
            if empty && !ev.children().isEmpty {
                throw IllegalArgumentException("can't remove the " + noun
                    + ": it has a date, place, sources or notes; edit the file directly")
            }
        } else {
            empty = ["date", "place", "type", "value"].allSatisfy { (after[$0] ?? "").isEmpty } && !RecordEdits.hasDetails(ev)
        }
        changes.append(contentsOf: rows)
        ops.append(empty ? .remove(ref: ref, seen: LinkedMap()) : .edit(ref: ref, seen: LinkedMap(), set: set))
    }

    private static func normalize(_ k: Key, _ value: String, _ current: String, _ g7: Bool) throws -> String {
        let v = Records.clean(value)
        return k.field.part == .DATE ? try Records.date(k.key(), v, current, g7) : v
    }

    private static func shown(_ v: String) -> String { v.isEmpty ? "empty" : "'" + v + "'" }
}
