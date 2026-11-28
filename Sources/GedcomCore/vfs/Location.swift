/// A place you can `cd` into. Every location is directory-like: people and
/// families "contain" their relatives.
///
/// Java's sealed interface of records, as an enum: `Location.Root` is
/// `.root`, `Location.PersonDir(p)` is `.personDir(p)`, and so on.
public enum Location: Equatable, @unchecked Sendable {
    /// `/`
    case root
    /// `/people`
    case people
    /// `/families`
    case families
    /// `/found` — results of the most recent `find`.
    case found
    /// `/people/I1`
    case personDir(Person)
    /// `/families/F1`
    case familyDir(Family)
    /// `/people/I1/children` etc.
    case group(Person, Relation)
    /// `/families/F1/children`
    case familyChildren(Family)
    /// `/notes`, `/sources`, `/media`
    case records(RecordKind)
    /// `/sources/S1`: one note, source or media record. It "contains" the
    /// people, families and records that use it.
    case recordDir(RecordKind, Node)

    public enum Relation: CaseIterable, Hashable, Sendable {
        case PARENTS, SPOUSES, CHILDREN, SIBLINGS, FAMILIES

        public var dirName: String {
            switch self {
            case .PARENTS: "parents"
            case .SPOUSES: "spouses"
            case .CHILDREN: "children"
            case .SIBLINGS: "siblings"
            case .FAMILIES: "families"
            }
        }

        /// Singular label for one member of the group.
        public func member() -> String {
            switch self {
            case .PARENTS: "parent"
            case .SPOUSES: "spouse"
            case .CHILDREN: "child"
            case .SIBLINGS: "sibling"
            case .FAMILIES: "family"
            }
        }
    }

    public static let ROOT = Location.root

    /// The person of a `personDir`, else nil.
    public var person: Person? {
        if case .personDir(let p) = self { return p }
        return nil
    }

    /// The family of a `familyDir`, else nil.
    public var family: Family? {
        if case .familyDir(let f) = self { return f }
        return nil
    }

    /// The record of a `recordDir`, else nil.
    public var record: Node? {
        if case .recordDir(_, let r) = self { return r }
        return nil
    }

    /// A `recordDir`'s key (`S1`), else nil.
    public var recordKey: String? {
        if case .recordDir(_, let r) = self { return Genealogy.key(r.xref!) }
        return nil
    }

    public var isPersonDir: Bool { person != nil }
    public var isFamilyDir: Bool { family != nil }
    public var isRecordDir: Bool { record != nil }

    public func canonicalPath() -> String {
        switch self {
        case .root: "/"
        case .people: "/people"
        case .families: "/families"
        case .found: "/found"
        case .personDir(let p): "/people/" + p.key()
        case .familyDir(let f): "/families/" + f.key()
        case .group(let p, let r): "/people/" + p.key() + "/" + r.dirName
        case .familyChildren(let f): "/families/" + f.key() + "/children"
        case .records(let k): "/" + k.dirName
        case .recordDir(let k, let r): "/" + k.dirName + "/" + Genealogy.key(r.xref!)
        }
    }

    public static func == (a: Location, b: Location) -> Bool {
        switch (a, b) {
        case (.root, .root), (.people, .people), (.families, .families), (.found, .found): true
        case let (.personDir(x), .personDir(y)): x == y
        case let (.familyDir(x), .familyDir(y)): x == y
        case let (.group(x, r), .group(y, s)): x == y && r == s
        case let (.familyChildren(x), .familyChildren(y)): x == y
        case let (.records(x), .records(y)): x == y
        case let (.recordDir(k, x), .recordDir(l, y)): k == l && x === y
        default: false
        }
    }
}

/// One row of a listing: where it leads, the relative path segments to get
/// there from the listed directory, and how it relates (e.g. "father").
public struct Entry: Equatable, @unchecked Sendable {
    public let path: [String]
    public let target: Location
    public let relation: String

    public init(_ path: [String], _ target: Location, _ relation: String) {
        self.path = path
        self.target = target
        self.relation = relation
    }

    public init(_ name: String, _ target: Location, _ relation: String) {
        self.init([name], target, relation)
    }

    public func name() -> String { path.last! }

    /// Relative path as typed by the user, with a trailing `/` for groups.
    public func displayPath() -> String {
        let p = path.joined(separator: "/")
        switch target {
        case .personDir, .familyDir, .recordDir: return p
        default: return p + "/"
        }
    }
}
