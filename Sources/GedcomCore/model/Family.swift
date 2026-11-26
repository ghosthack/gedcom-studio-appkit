/// A `FAM` record: up to two partners plus children, in file order.
public struct Family: Hashable, @unchecked Sendable {
    public let id: String
    public let husband: String?
    public let wife: String?
    public let children: [String]
    public let events: [Event]
    public let notes: [String]
    public let node: Node

    public init(id: String, husband: String?, wife: String?, children: [String], events: [Event], notes: [String], node: Node) {
        self.id = id
        self.husband = husband
        self.wife = wife
        self.children = children
        self.events = events
        self.notes = notes
        self.node = node
    }

    static func of(_ n: Node) -> Family {
        Family(
            id: n.xref!,
            husband: n.links("HUSB").first?.value,
            wife: n.links("WIFE").first?.value,
            children: n.links("CHIL").map { $0.value },
            events: n.children().filter { Event.isEventTag($0.tag) }.map(Event.of),
            notes: n.notes().map { $0.value },
            node: n)
    }

    public func key() -> String { Genealogy.key(id) }

    public func event(_ tag: String) -> Event? { events.first { $0.tag == tag } }

    /// True if the record says `1 _HIDE Y` (any case): the family is left off
    /// its members' person pages until asked for. It still exists everywhere else.
    public func hidden() -> Bool {
        node.all("_HIDE").contains { $0.value.jStrip().jEqualsIgnoreCase("Y") }
    }

    /// The partner of `personId` in this family, if recorded.
    public func partnerOf(_ personId: String) -> String? {
        if husband == personId { return wife }
        if wife == personId { return husband }
        return nil
    }

    public static func == (a: Family, b: Family) -> Bool {
        a.id == b.id && a.husband == b.husband && a.wife == b.wife && a.children == b.children
            && a.events == b.events && a.notes == b.notes && a.node === b.node
    }

    public func hash(into h: inout Hasher) {
        h.combine(id)
        h.combine(node)
    }
}
