/// The pointer pairs that make relationships: a family's `HUSB`/`WIFE`/
/// `CHIL` lines and the matching `FAMS`/`FAMC` lines on each person. Every
/// operation changes both sides together, so the file never says one thing
/// in the family and another in the person.
///
/// Operations throw [IllegalArgumentException] with a user-facing message
/// when the link already exists or the slot is taken.
public enum Links {

    public enum Slot: CaseIterable, Hashable, Sendable {
        case HUSB, WIFE

        public var word: String { self == .HUSB ? "husband" : "wife" }

        /// Java's `name()`: the GEDCOM tag.
        public var name: String { self == .HUSB ? "HUSB" : "WIFE" }

        /// The slot that fits `p`'s sex, or nil if their sex is unknown.
        public static func of(_ p: Person) -> Slot? {
            switch p.sex {
            case .MALE: return .HUSB
            case .FEMALE: return .WIFE
            default: return nil
            }
        }

        public func other() -> Slot { self == .HUSB ? .WIFE : .HUSB }
    }

    /// Refuses a parent–child link that would make someone their own
    /// ancestor (or their own parent).
    public static func refuseLoop(_ g: Genealogy, _ parent: Person, _ child: Person) throws {
        if parent.id == child.id {
            throw IllegalArgumentException(parent.name.display() + " can't be their own parent or child")
        }
        if g.ancestors(parent).contains(where: { $0.id == child.id }) {
            throw IllegalArgumentException(child.name.display() + " is an ancestor of " + parent.name.display()
                + ", so can't also be their child")
        }
    }

    /// Makes `child` a child of `f`.
    public static func addChild(_ g: Genealogy, _ fIn: Family, _ childIn: Person) throws {
        let f = try fresh(g, fIn)
        let child = try fresh(g, childIn)
        for id in [f.husband, f.wife].compactMap({ $0 }) {
            if let parent = g.person(id), parent.id != child.id { try refuseLoop(g, parent, child) }
        }
        if f.children.contains(child.id) {
            throw IllegalArgumentException(child.name.display() + " is already a child in " + f.key())
        }
        if f.husband == child.id || f.wife == child.id {
            throw IllegalArgumentException(child.name.display() + " is a partner in " + f.key() + ", not a child")
        }
        f.node.insertAfter(["HUSB", "WIFE", "CHIL"], "CHIL", child.id)
        let rec = child.node
        if rec.first("FAMC") != nil { rec.insertAfter(["FAMC"], "FAMC", f.id) } else { rec.insertBefore(PersonForm.TRAILING_TAGS, "FAMC", f.id) }
        done(g, f, child)
    }

    /// Puts `p` in the empty `slot` of `f`.
    public static func setPartner(_ g: Genealogy, _ fIn: Family, _ slot: Slot, _ pIn: Person) throws {
        let f = try fresh(g, fIn)
        let p = try fresh(g, pIn)
        if let current = slot == .HUSB ? f.husband : f.wife {
            let who = g.person(current)?.label() ?? current
            throw IllegalArgumentException(f.key() + " already has a " + slot.word + ": " + who)
        }
        if f.husband == p.id || f.wife == p.id {
            throw IllegalArgumentException(p.name.display() + " is already a partner in " + f.key())
        }
        if f.children.contains(p.id) {
            throw IllegalArgumentException(p.name.display() + " is a child in " + f.key() + ", not a partner")
        }
        for id in f.children {
            if let child = g.person(id) { try refuseLoop(g, p, child) }
        }
        if let empty = f.node.all(slot.name).first(where: { $0.isVoid() }) {
            empty.setValue(p.id) // GEDCOM 7: fill `HUSB @VOID@`
        } else if slot == .HUSB {
            f.node.insert(0, "HUSB", p.id)
        } else {
            f.node.insertAfter(["HUSB"], "WIFE", p.id)
        }
        let rec = p.node
        if rec.first("FAMS") != nil { rec.insertAfter(["FAMS"], "FAMS", f.id) }
        else if rec.first("FAMC") != nil { rec.insertAfter(["FAMC"], "FAMS", f.id) }
        else { rec.insertBefore(PersonForm.TRAILING_TAGS, "FAMS", f.id) }
        done(g, f, p)
    }

    /// Takes `child` out of `f`'s children.
    public static func removeChild(_ g: Genealogy, _ fIn: Family, _ childIn: Person) throws {
        let f = try fresh(g, fIn)
        let child = try fresh(g, childIn)
        remove(f.node, "CHIL", child.id)
        remove(child.node, "FAMC", f.id)
        done(g, f, child)
    }

    /// Takes `p` out of `f`'s partners; the family and its children stay.
    public static func removePartner(_ g: Genealogy, _ fIn: Family, _ pIn: Person) throws {
        let f = try fresh(g, fIn)
        let p = try fresh(g, pIn)
        remove(f.node, "HUSB", p.id)
        remove(f.node, "WIFE", p.id)
        remove(p.node, "FAMS", f.id)
        done(g, f, p)
    }

    /// True once a family connects nobody (one member or none) and records
    /// nothing else worth keeping (events, notes, sources).
    public static func isDisposable(_ f: Family) -> Bool {
        let members = (f.husband == nil ? 0 : 1) + (f.wife == nil ? 0 : 1) + f.children.count
        return members <= 1
            && f.node.children().allSatisfy { ["HUSB", "WIFE", "CHIL", "CHAN", "RIN", "_UID", "REFN"].contains($0.tag) }
    }

    /// Deletes a family, first taking out whoever is left in it.
    public static func dissolve(_ g: Genealogy, _ fIn: Family) throws {
        let f = try fresh(g, fIn)
        for id in f.children {
            if let p = g.person(id) { try removeChild(g, f, p) }
        }
        for id in [f.husband, f.wife].compactMap({ $0 }) {
            if let p = g.person(id) { try removePartner(g, f, p) }
        }
        g.removeFamily(try fresh(g, f))
    }

    /// The current record; a deleted one can't be linked to, or the file
    /// would point at a record it doesn't have.
    private static func fresh(_ g: Genealogy, _ f: Family) throws -> Family {
        guard let x = g.family(f.id) else { throw IllegalArgumentException(f.key() + " no longer exists") }
        return x
    }

    private static func fresh(_ g: Genealogy, _ p: Person) throws -> Person {
        guard let x = g.person(p.id) else { throw IllegalArgumentException(p.key() + " no longer exists") }
        return x
    }

    private static func remove(_ rec: Node, _ tag: String, _ pointer: String) {
        rec.all(tag).filter { $0.value == pointer }.forEach { rec.remove($0) }
    }

    private static func done(_ g: Genealogy, _ f: Family, _ p: Person) {
        Records.touch(f.node, g.isGedcom7())
        Records.touch(p.node, g.isGedcom7())
        g.updated(f)
        g.updated(p)
    }
}
