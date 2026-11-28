/// An `INDI` record. Relationship lookups live in [Genealogy], which owns
/// the indexes; a Person only knows the family ids it points at.
public struct Person: Hashable, @unchecked Sendable {
    public let id: String
    public let name: Name
    public let sex: Sex
    public let events: [Event]
    public let childOf: [String]
    public let spouseIn: [String]
    public let notes: [String]
    public let node: Node

    public init(id: String, name: Name, sex: Sex, events: [Event], childOf: [String], spouseIn: [String], notes: [String], node: Node) {
        self.id = id
        self.name = name
        self.sex = sex
        self.events = events
        self.childOf = childOf
        self.spouseIn = spouseIn
        self.notes = notes
        self.node = node
    }

    public enum Sex: CaseIterable, Hashable, Sendable {
        case MALE, FEMALE, UNKNOWN

        public var code: String {
            switch self { case .MALE: "M"; case .FEMALE: "F"; case .UNKNOWN: "?" }
        }

        /// Java's `name()`.
        public var name: String {
            switch self { case .MALE: "MALE"; case .FEMALE: "FEMALE"; case .UNKNOWN: "UNKNOWN" }
        }

        static func parse(_ v: String) -> Sex {
            switch v.jStrip().jUpper() {
            case "M": return .MALE
            case "F": return .FEMALE
            default: return .UNKNOWN
            }
        }
    }

    static func of(_ n: Node) -> Person {
        let events = n.children().filter { Event.isEventTag($0.tag) }.map(Event.of)
        return Person(
            id: n.xref!,
            name: n.first("NAME").map(Name.of) ?? Name.EMPTY,
            sex: Sex.parse(n.text("SEX")),
            events: events,
            childOf: n.links("FAMC").map { $0.value },
            spouseIn: n.links("FAMS").map { $0.value },
            notes: n.notes().map { $0.value },
            node: n)
    }

    /// A name besides the main one, with its GEDCOM `TYPE` (`aka`, `married`,
    /// `birth`, ...; empty when not given). Where GEDCOM 7 explains the type
    /// in words (`TYPE OTHER` with `PHRASE stage name`), `type` is those words.
    public struct OtherName: Hashable, Sendable {
        public let name: Name
        public let type: String
        public init(_ name: Name, _ type: String) {
            self.name = name
            self.type = type
        }
    }

    /// Every `NAME` after the first, in file order.
    public func otherNames() -> [OtherName] {
        node.all("NAME").dropFirst()
            .map { n in
                OtherName(Name.of(n), (n.first("TYPE").map { t in t.text("PHRASE").jIsBlank ? t.value : t.text("PHRASE") } ?? "").jStrip())
            }
            .filter { !$0.name.full().isEmpty }
    }

    /// `NICK` values from all of the person's names, without repeats.
    public func nicknames() -> [String] {
        var out: [String] = []
        for n in node.all("NAME") {
            for nick in n.all("NICK") {
                let v = nick.value.jStrip()
                if !v.isEmpty && !out.contains(where: { $0.jEquals(v) }) { out.append(v) }
            }
        }
        return out
    }

    /// Main name, other names and nicknames, for searching.
    public func allNames() -> String {
        var parts = [name.full()]
        otherNames().forEach { parts.append($0.name.full()) }
        parts.append(contentsOf: nicknames())
        return parts.joined(separator: " ")
    }

    public func event(_ tag: String) -> Event? { events.first { $0.tag == tag } }

    public func birth() -> GedDate { firstDated(["BIRT", "CHR", "BAPM"]) }

    public func death() -> GedDate { firstDated(["DEAT", "BURI", "CREM"]) }

    /// The date of the first of these events that has one: an undated
    /// `BIRT` (place only) doesn't hide a dated christening.
    private func firstDated(_ tags: [String]) -> GedDate {
        // a date that names a year first; failing that, whatever was written (a phrase)
        for known in [true, false] {
            for tag in tags {
                if let d = events.filter({ $0.tag == tag }).map({ $0.date })
                    .first(where: { known ? $0.hasYear() : !$0.isEmpty() }) {
                    return d
                }
            }
        }
        return GedDate.EMPTY
    }

    public func isDeceased() -> Bool { event("DEAT") != nil || event("BURI") != nil || event("CREM") != nil }

    /// Bare id without the `@` delimiters, used as the entry name in paths.
    public func key() -> String { Genealogy.key(id) }

    /// `Name (1850–1920)` style label.
    public func label() -> String { name.display() + lifespan() }

    public func lifespan() -> String {
        let b = birth().shortForm()
        let d = death().shortForm()
        if b.isEmpty && d.isEmpty { return isDeceased() ? " (†)" : "" }
        if d.isEmpty { return " (" + (isDeceased() ? b + "–†" : "b. " + b) + ")" }
        return " (" + b + "–" + d + ")"
    }

    public static func == (a: Person, b: Person) -> Bool {
        a.id == b.id && a.name == b.name && a.sex == b.sex && a.events == b.events && a.childOf == b.childOf
            && a.spouseIn == b.spouseIn && a.notes == b.notes && a.node === b.node
    }

    public func hash(into h: inout Hasher) {
        h.combine(id)
        h.combine(node)
    }
}
