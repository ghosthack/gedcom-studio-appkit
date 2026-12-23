import Foundation

/// The second and later events and facts of a kind in a person's or a
/// family's form: `residence.2.place`, `census.3.date`, `occupation.2`,
/// `marriage.2.date`. `NOUN.N` is the N-th line recorded with the field's
/// tag, in file order; `NOUN.1` is the plain field (`residence.1.place` is
/// `residence.place`).
///
/// A number one past the last recorded adds one (`residence.3.place` when
/// there are two). Emptying a numbered fact removes it, and an event left
/// with no date or place is removed, unless it holds sources or notes, when
/// it is kept as `TAG Y`. The writing is [RecordEdits]'s, as for the apps'
/// event edits.
public enum Numbered {

    /// What numbering needs to know about a form's fields ([PersonForm.NUMBERED],
    /// [FamilyForm.NUMBERED]). Java's `Numbered.Fields<F>` interface.
    public struct Fields<F: Hashable> {
        /// The plain field a name means, with the form's aliases.
        public let parse: (String) -> F?
        /// Every field, in form order.
        public let all: [F]
        public let key: (F) -> String
        /// The event or fact the field belongs to: `census` for `census.date`.
        public let noun: (F) -> String
        /// `date`, `place` or `value` (a fact's text); nil for a field that is
        /// no part of an event or fact (a name, `deceased`).
        public let part: (F) -> String?
        /// The tag of the field's records on `rec`, or nil where it has none
        /// of its own.
        public let tag: (Node, F) -> String?
        /// Why `key` can't be numbered on `rec`, where [tag] is nil.
        public let untagged: (Node, F, String, Int) -> String

        public init(parse: @escaping (String) -> F?, all: [F], key: @escaping (F) -> String, noun: @escaping (F) -> String,
                    part: @escaping (F) -> String?, tag: @escaping (Node, F) -> String?,
                    untagged: @escaping (Node, F, String, Int) -> String = { _, _, key, _ in key + ": can't be numbered here" }) {
            self.parse = parse
            self.all = all
            self.key = key
            self.noun = noun
            self.part = part
            self.tag = tag
            self.untagged = untagged
        }
    }

    /// The `n`-th (from 1) record of `field`'s kind, for that field's part.
    public struct Key<F: Hashable>: Hashable {
        public let field: F
        public let n: Int
        public let noun: String
        public let part: String

        public func key() -> String {
            part == "value" ? noun + "." + String(n) : noun + "." + String(n) + "." + part
        }
    }

    /// A form field name, as [anyField] reads it: Java's `Object`, a plain
    /// field or a [Key].
    public enum AnyField<F: Hashable>: Hashable {
        case plain(F)
        case numbered(Key<F>)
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

    private static let NUMBERED = JRegex("(.+?)\\.?(\\d{1,4})(?:\\.(date|place|type))?")

    /// Reads `residence.2.place`, `occupation.2`, `census.3` (the date, as
    /// `census` is) and the aliases the plain fields take (`emigrated.2`).
    public static func parse<F>(_ fields: Fields<F>, _ name: String) -> Key<F>? {
        let n = name.jStrip().jLower().jReplace("_", ".").jReplace("-", ".")
        guard let m = NUMBERED.matches(n), let number = Int(m.group(2)!), number >= 1 else { return nil }
        let base = m.group(1)! + (m.group(3).map { "." + $0 } ?? "")
        guard let f = fields.parse(base), fields.part(f) != nil else { return nil }
        return key(fields, f, number)
    }

    private static func key<F>(_ fields: Fields<F>, _ f: F, _ n: Int) -> Key<F> {
        Key(field: f, n: n, noun: fields.noun(f), part: fields.part(f)!)
    }

    /// A form field name: a plain field (`residence.1.place` is one), or a
    /// [Key] for a second or later record.
    public static func anyField<F>(_ fields: Fields<F>, _ name: String) -> AnyField<F>? {
        if let plain = fields.parse(name) { return .plain(plain) }
        guard let k = parse(fields, name) else { return nil }
        return k.n == 1 ? .plain(k.field) : .numbered(k)
    }

    /// The form key of a field from [anyField].
    public static func keyOf<F>(_ fields: Fields<F>, _ field: AnyField<F>) -> String {
        switch field {
        case .plain(let f): return fields.key(f)
        case .numbered(let k): return k.key()
        }
    }

    /// Splits fields from [anyField] into the plain ones and the numbered ones.
    public static func plain<F>(_ parsed: LinkedMap<AnyField<F>, String>) -> LinkedMap<F, String> {
        var out = LinkedMap<F, String>()
        for (f, v) in parsed { if case .plain(let p) = f { _ = out.put(p, v) } }
        return out
    }

    /// See [plain].
    public static func numbered<F>(_ parsed: LinkedMap<AnyField<F>, String>) -> LinkedMap<Key<F>, String> {
        var out = LinkedMap<Key<F>, String>()
        for (f, v) in parsed { if case .numbered(let k) = f { _ = out.put(k, v) } }
        return out
    }

    /// The records of `tag` on `rec`, in file order.
    static func recorded(_ rec: Node, _ tag: String?) -> [Node] {
        guard let tag else { return [] }
        return rec.children().filter { $0.tag == tag }
    }

    /// The numbered fields of the second and later records of `field`'s kind,
    /// with their values.
    static func values<F>(_ fields: Fields<F>, _ rec: Node, _ field: F) -> LinkedMap<String, String> {
        var out = LinkedMap<String, String>()
        guard let part = fields.part(field) else { return out }
        let all = recorded(rec, fields.tag(rec, field))
        if all.count > 1 {
            for i in 1..<all.count { _ = out.put(key(fields, field, i + 1).key(), Self.part(all[i], part)) }
        }
        return out
    }

    /// Every numbered field the form shows, with its value.
    public static func values<F>(_ fields: Fields<F>, _ rec: Node) -> LinkedMap<String, String> {
        var out = LinkedMap<String, String>()
        for f in fields.all { out.putAll(values(fields, rec, f)) }
        return out
    }

    /// The numbered lines that follow the field `last` in the form: where it
    /// ends its kind (an event's place, a fact), every later record of the
    /// kind, its fields together (`residence.2.date`, `residence.2.place`).
    static func after<F>(_ fields: Fields<F>, _ rec: Node, _ last: F) -> LinkedMap<String, String> {
        guard fields.part(last) != nil, let tag = fields.tag(rec, last) else { return LinkedMap() }
        let kind = fields.all.filter {
            fields.part($0) != nil && fields.noun($0) == fields.noun(last) && tag == fields.tag(rec, $0)
        }
        if kind.last != last { return LinkedMap() }
        let all = recorded(rec, tag)
        var out = LinkedMap<String, String>()
        for i in stride(from: 1, to: all.count, by: 1) {
            for f in kind { _ = out.put(key(fields, f, i + 1).key(), part(all[i], fields.part(f)!)) }
        }
        return out
    }

    /// An event's or fact's `type`, `date`, `place` or `value`.
    static func part(_ ev: Node, _ part: String) -> String {
        switch part {
        case "type": return ev.text("TYPE")
        case "date": return ev.text("DATE")
        case "place": return ev.text("PLAC")
        default: return ev.value.jReplace("\n", " ")
        }
    }

    /// Checks `requested` against the record as it is and, when the form
    /// showed it, against what it showed (`seen`, by [Key.key]; a field
    /// missing from it is not checked). `plainAfter` holds the new values of
    /// the plain fields changed with these: a first record they add can be
    /// followed by a second. `writer` makes the plan from the event edits
    /// ([RecordEdits.personEvents], [RecordEdits.familyEvents]).
    ///
    /// Throws [Conflict] if a requested field was changed meanwhile, and
    /// [IllegalArgumentException] with a user-facing message.
    public static func diff<F>(_ rec: Node, _ fields: Fields<F>, _ g7: Bool, _ seen: LinkedMap<String, String>,
                               _ requested: LinkedMap<Key<F>, String>, _ plainAfter: LinkedMap<F, String>,
                               _ writer: ([RecordEdits.Op]) throws -> RecordEdits.Plan) throws -> Result {
        if requested.isEmpty { return Result.NONE }
        // tag → number → field → value
        var tags: [String] = []
        var byTag: [String: [Int: LinkedMap<Key<F>, String>]] = [:]
        for (k, v) in requested {
            guard let tag = fields.tag(rec, k.field) else {
                throw IllegalArgumentException(fields.untagged(rec, k.field, k.key(), k.n))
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
            let firstAdded = count == 0 && plainAfter.entries.contains { tag == fields.tag(rec, $0.key) && !$0.value.isEmpty }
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
                        if !value.isEmpty { _ = wanted.put(k.part, value) }
                    }
                    if wanted.isEmpty { continue } // an empty new line adds nothing
                    let first = parts.keys[0]
                    let noun = first.noun
                    if next == 1 {
                        let set = Typed.`is`(tag) ? noun + ".type and " + (tag == "FACT" ? noun : noun + ".date")
                            : noun + (first.part == "value" ? "" : ".date or " + noun + ".place")
                        throw IllegalArgumentException(noun + "." + String(n) + ": there is no " + noun + " yet; set " + set + " first")
                    }
                    if n != next {
                        throw IllegalArgumentException(noun + "." + String(n) + ": " + String(next - 1)
                            + " recorded, so the next one is " + noun + "." + String(next))
                    }
                    if Typed.`is`(tag) { _ = try Typed.check(tag, noun + "." + String(n), wanted, nil) }
                    next += 1
                    for k in parts.keys {
                        if let v = wanted[k.part] { changes.append(Change(k.key(), "", v)) }
                    }
                    ops.append(.add(tag: tag, set: wanted))
                }
            }
        }
        if !stale.isEmpty {
            throw Conflict("changed elsewhere meanwhile: " + stale.joined(separator: "; ") + "; nothing was applied")
        }
        if ops.isEmpty { return Result.NONE }
        return Result(changes: changes, plan: try writer(ops))
    }

    private static func edit<F>(_ ev: Node, _ ref: String, _ parts: LinkedMap<Key<F>, String>, _ seen: LinkedMap<String, String>,
                                _ g7: Bool, _ changes: inout [Change], _ ops: inout [RecordEdits.Op],
                                _ stale: inout [String]) throws {
        let now = RecordEdits.eventParts(ev)
        var set = LinkedMap<String, String>()
        var rows: [Change] = []
        for (k, v) in parts {
            let current = now[k.part] ?? ""
            let wanted = try normalize(k, v, current, g7)
            let was = seen[k.key()].map { Records.clean($0) }
            if let was, wanted == was { continue } // typed back as shown
            if let was, current != was, current != wanted {
                stale.append(k.key() + " is now " + shown(current) + " (was " + shown(was) + ")")
            }
            if current == wanted { continue }
            _ = set.put(k.part, wanted)
            rows.append(Change(k.key(), current, wanted))
        }
        if set.isEmpty { return }
        var after = now
        after.putAll(set)
        let key = parts.keys[0]
        let noun = key.noun + "." + String(key.n)
        let empty: Bool
        if Typed.`is`(ev.tag) {
            empty = try Typed.check(ev.tag, noun, after, ev)
        } else if key.part == "value" {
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

    private static func normalize<F>(_ k: Key<F>, _ value: String, _ current: String, _ g7: Bool) throws -> String {
        let v = Records.clean(value)
        return k.part == "date" ? try Records.date(k.key(), v, current, g7) : v
    }

    private static func shown(_ v: String) -> String { v.isEmpty ? "empty" : "'" + v + "'" }
}
