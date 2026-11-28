/// Maps the genealogy onto a directory tree:
///
/// ```
/// /
/// ├── people/          I1, I2, ...
/// │   └── I1/          father, mother, parents/, spouses/, children/, siblings/, families/
/// ├── families/        F1, F2, ...
/// │   └── F1/          husband, wife, children/
/// ├── found/           results of the last `find`
/// └── notes/ sources/ media/   N1, S1, M1, ...
///     └── S1/          the people, families and records that use it
/// ```
///
/// [entries] are the named children a path can walk through. [rows] is
/// what `ls` shows and what row numbers index into; for a person it is the
/// flattened list of relatives.
public final class FileSystem: @unchecked Sendable {
    private let g: Genealogy
    private var foundPeople: [Person] = []
    private var foundQueryText = ""

    public init(_ g: Genealogy) { self.g = g }

    public func genealogy() -> Genealogy { g }

    public func setFound(_ query: String, _ results: [Person]) {
        foundQueryText = query
        foundPeople = results
    }

    public func foundQuery() -> String { foundQueryText }

    /// Swaps stale [Person] objects in `/found` for current ones.
    func refresh() {
        foundPeople = foundPeople.map { g.person($0.id) ?? $0 }
    }

    public func entries(_ loc: Location) -> [Entry] {
        switch loc {
        case .root:
            return [
                Entry("people", .people, "dir"),
                Entry("families", .families, "dir"),
                Entry("found", .found, "dir"),
                Entry("notes", .records(.NOTES), "dir"),
                Entry("sources", .records(.SOURCES), "dir"),
                Entry("media", .records(.MEDIA), "dir"),
            ]
        case .people: return g.people().map { FileSystem.person($0, "") }
        case .families: return g.families().map { FileSystem.family($0, "") }
        case .found: return foundPeople.map { FileSystem.person($0, "") }
        case .personDir(let p):
            var list: [Entry] = []
            if let f = g.father(p) { list.append(Entry("father", .personDir(f), "father")) }
            if let m = g.mother(p) { list.append(Entry("mother", .personDir(m), "mother")) }
            for r in Location.Relation.allCases { list.append(Entry(r.dirName, .group(p, r), "dir")) }
            return list
        case .familyDir(let f):
            var list: [Entry] = []
            if let h = f.husband.flatMap({ g.person($0) }) { list.append(Entry("husband", .personDir(h), "husband")) }
            if let w = f.wife.flatMap({ g.person($0) }) { list.append(Entry("wife", .personDir(w), "wife")) }
            list.append(Entry("children", .familyChildren(f), "dir"))
            return list
        case .group(let p, let r):
            switch r {
            case .PARENTS: return g.parents(p).map { FileSystem.person($0, FileSystem.parentLabel($0)) }
            case .SPOUSES: return g.spouses(p).map { FileSystem.person($0, FileSystem.spouseLabel($0)) }
            case .CHILDREN: return g.children(p).map { FileSystem.person($0, FileSystem.childLabel($0)) }
            case .SIBLINGS:
                return g.siblings(p).map { FileSystem.person($0, FileSystem.siblingLabel($0)) }
                    + g.halfSiblings(p).map { FileSystem.person($0, "half-" + FileSystem.siblingLabel($0)) }
            case .FAMILIES:
                return g.familiesAsChild(p).map { FileSystem.family($0, "as child") }
                    + g.familiesAsSpouse(p).map { FileSystem.family($0, "as spouse") }
            }
        case .familyChildren(let f):
            return f.children.compactMap { g.person($0) }.map { FileSystem.person($0, FileSystem.childLabel($0)) }
        case .records(let k):
            return g.records(k).map { Entry(Genealogy.key($0.xref!), .recordDir(k, $0), "") }
        case .recordDir(_, let r):
            return g.usersOf(r).compactMap { user($0) }
        }
    }

    public func rows(_ loc: Location) -> [Entry] {
        switch loc {
        case .personDir(let p):
            var rows: [Entry] = []
            let father = g.father(p)
            let mother = g.mother(p)
            if let f = father { rows.append(Entry("father", .personDir(f), "father")) }
            if let m = mother { rows.append(Entry("mother", .personDir(m), "mother")) }
            for e in entries(.group(p, .PARENTS)) {
                let t = e.target.person!
                if father != t && mother != t { rows.append(FileSystem.nested(.PARENTS, e)) }
            }
            for r in [Location.Relation.SPOUSES, .CHILDREN, .SIBLINGS] {
                entries(.group(p, r)).forEach { rows.append(FileSystem.nested(r, $0)) }
            }
            return rows
        case .familyDir(let f):
            var rows = entries(loc).filter { $0.target.isPersonDir }
            entries(.familyChildren(f)).forEach { rows.append(Entry(["children", $0.name()], $0.target, $0.relation)) }
            return rows
        default:
            return entries(loc)
        }
    }

    /// A record that uses another, as an entry: a person, family or record.
    private func user(_ u: Node) -> Entry? {
        switch u.tag {
        case "INDI": return g.person(u.xref!).map { FileSystem.person($0, "person") }
        case "FAM": return g.family(u.xref!).map { FileSystem.family($0, "family") }
        default: return RecordKind.of(u.tag).map { k in Entry(Genealogy.key(u.xref!), .recordDir(k, u), k.member) }
        }
    }

    private static func nested(_ r: Location.Relation, _ e: Entry) -> Entry {
        Entry([r.dirName, e.name()], e.target, e.relation)
    }

    private static func person(_ p: Person, _ relation: String) -> Entry { Entry(p.key(), .personDir(p), relation) }

    private static func family(_ f: Family, _ relation: String) -> Entry { Entry(f.key(), .familyDir(f), relation) }

    private static func parentLabel(_ p: Person) -> String {
        switch p.sex { case .MALE: "father"; case .FEMALE: "mother"; default: "parent" }
    }

    private static func spouseLabel(_ p: Person) -> String {
        switch p.sex { case .MALE: "husband"; case .FEMALE: "wife"; default: "spouse" }
    }

    private static func childLabel(_ p: Person) -> String {
        switch p.sex { case .MALE: "son"; case .FEMALE: "daughter"; default: "child" }
    }

    private static func siblingLabel(_ p: Person) -> String {
        switch p.sex { case .MALE: "brother"; case .FEMALE: "sister"; default: "sibling" }
    }

    /// Short human description for prompts and headings.
    public func describe(_ loc: Location) -> String {
        switch loc {
        case .root: "/"
        case .people: "people"
        case .families: "families"
        case .found: "found"
        case .personDir(let p): p.name.display()
        case .familyDir(let f): familyTitle(f)
        case .group(let p, let r): p.name.display() + " › " + r.dirName
        case .familyChildren(let f): familyTitle(f) + " › children"
        case .records(let k): k.dirName
        case .recordDir(_, let r): Genealogy.recordTitle(r)
        }
    }

    public func familyTitle(_ f: Family) -> String {
        let parts = [f.husband.flatMap { g.person($0) }?.name.display(), f.wife.flatMap { g.person($0) }?.name.display()].compactMap { $0 }
        return parts.isEmpty ? "(no partners)" : parts.joined(separator: " & ")
    }
}
