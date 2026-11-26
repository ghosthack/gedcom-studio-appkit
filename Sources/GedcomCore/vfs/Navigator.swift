/// Resolves paths and tracks the working directory.
///
/// Paths are *logical*, as in a shell: `..` removes the last segment you
/// walked, so `cd father; cd ..` returns to where you were rather than to
/// some arbitrary "parent" of the father. Each path segment may be:
///
/// - an entry name: `father`, `children`, `I12`
/// - a row number from `ls` of that directory: `3`
/// - a GEDCOM id from anywhere: `@I12@` (jumps to `/people/I12`)
/// - a name fragment, accent/case-insensitive: `maria`, `"john doe"`
///
/// `/` is the root, `~` the home person, and `-` (alone) the previous
/// directory.
public final class Navigator: @unchecked Sendable {
    private let fileSystem: FileSystem
    private var homeLocation: Location
    private var current: Path
    private var previousPath: Path

    /// A resolved logical path and the location it reaches.
    public struct Path: Equatable, @unchecked Sendable {
        public let segments: [String]
        public let location: Location

        public init(_ segments: [String], _ location: Location) {
            self.segments = segments
            self.location = location
        }

        static let ROOT = Path([], .root)

        public func text() -> String { "/" + segments.joined(separator: "/") }
    }

    public struct NotFound: MessageError {
        public let message: String
        public init(_ message: String) { self.message = message }
    }

    public init(_ fs: FileSystem, _ home: Person?) {
        self.fileSystem = fs
        self.homeLocation = home.map { .personDir($0) } ?? .root
        self.current = Path(Navigator.canonicalSegments(homeLocation), homeLocation)
        self.previousPath = current
    }

    public func fs() -> FileSystem { fileSystem }
    public func cwd() -> Path { current }
    public func home() -> Location { homeLocation }

    public func cd(_ target: Path) {
        if target != current { previousPath = current }
        current = target
    }

    public func previous() -> Path { previousPath }

    /// Re-points every held location at current records after an edit.
    public func refresh() {
        fileSystem.refresh()
        homeLocation = relocate(homeLocation)
        current = settle(current)
        previousPath = settle(previousPath)
    }

    /// `path` after an edit: at the current record, and by a route that
    /// still leads there. An edit can cut the route (`cd father`, then the
    /// father is unlinked), and commands that read the route to tell how two
    /// people are related must not act on what it used to mean; such a path
    /// becomes the location's own (`/people/I2`).
    private func settle(_ path: Path) -> Path {
        let loc = relocate(path.location)
        if let walked = try? walk(path.segments), walked.canonicalPath() == loc.canonicalPath() {
            return Path(path.segments, loc)
        }
        return Path(Navigator.canonicalSegments(loc), loc)
    }

    private func relocate(_ loc: Location) -> Location {
        let g = fileSystem.genealogy()
        switch loc {
        case .personDir(let p): return .personDir(g.person(p.id) ?? p)
        case .group(let p, let r): return .group(g.person(p.id) ?? p, r)
        // a family deleted by `unlink` is no place to stay: step out to /families
        case .familyDir(let f): return g.family(f.id).map { .familyDir($0) } ?? .families
        case .familyChildren(let f): return g.family(f.id).map { .familyChildren($0) } ?? .families
        default: return loc
        }
    }

    public func resolve(_ path: String) throws -> Path {
        if path == "-" { return previousPath }
        if path.isEmpty { return current }

        var segs: [String] = []
        var loc: Location
        var rest = path
        if rest.jStartsWith("/") {
            loc = .root
        } else if rest == "~" || rest.jStartsWith("~/") {
            loc = homeLocation
            segs.append(contentsOf: Navigator.canonicalSegments(homeLocation))
            rest = rest.jSubstring(1)
        } else {
            loc = current.location
            segs.append(contentsOf: current.segments)
        }

        var first = true
        for seg in rest.jSplit("/") {
            if seg.isEmpty || seg == "." { continue }
            if seg == ".." {
                if !segs.isEmpty { segs.removeLast() }
                loc = try walk(segs)
                first = false
                continue
            }
            let step = try self.step(loc, seg, first)
            if step.absolute { segs.removeAll() }
            segs.append(contentsOf: step.entry.path)
            loc = step.entry.target
            first = false
        }
        return Path(segs, loc)
    }

    private struct Step {
        let entry: Entry
        let absolute: Bool
    }

    private static let DIGITS = JRegex("\\d+")
    private static let ID_LIKE = JRegex("(?i)[A-Z]+\\d+")

    private func step(_ loc: Location, _ seg: String, _ allowGlobal: Bool) throws -> Step {
        let entries = fileSystem.entries(loc)
        for e in entries where e.name().jEqualsIgnoreCase(seg) { return Step(entry: e, absolute: false) }
        let rows = fileSystem.rows(loc)
        if Navigator.DIGITS.isMatch(seg) {
            let n = seg.jLength > 9 ? Int(Int32.max) : Int(seg)!
            if n >= 1 && n <= rows.count { return Step(entry: rows[n - 1], absolute: false) }
            throw NotFound(seg + ": no row " + seg + " here (" + String(rows.count) + " rows)")
        }
        for e in rows where e.path.joined(separator: "/").jEqualsIgnoreCase(seg) { return Step(entry: e, absolute: false) }

        let g = fileSystem.genealogy()
        if seg.jStartsWith("@") && seg.jEndsWith("@") || allowGlobal && Navigator.ID_LIKE.isMatch(seg) {
            if let p = g.person(seg) { return Navigator.global("people", p.key(), .personDir(p)) }
            if let f = g.family(seg) { return Navigator.global("families", f.key(), .familyDir(f)) }
            if let r = g.record(seg) {
                let kind = RecordKind.of(r.tag)!
                return Navigator.global(kind.dirName, Genealogy.key(r.xref!), .recordDir(kind, r))
            }
            if seg.jStartsWith("@") { throw NotFound(seg + ": no such record") }
        }

        let local = rows.filter { e in
            if case .personDir(let p) = e.target { return g.nameMatches(p, seg) }
            return false
        }
        if local.count == 1 { return Step(entry: local[0], absolute: false) }
        if local.count > 1 { throw Navigator.ambiguous(g, seg, local.map { $0.target.person! }) }

        if case .people = loc {} else if !allowGlobal { throw NotFound(seg + ": not found in " + fileSystem.describe(loc)) }
        let matches = g.people().filter { g.nameMatches($0, seg) }
        if matches.count == 1 {
            let p = matches[0]
            return Navigator.global("people", p.key(), .personDir(p))
        }
        if matches.count > 1 { throw Navigator.ambiguous(g, seg, matches) }
        throw NotFound(seg + ": not found in " + fileSystem.describe(loc))
    }

    private static func global(_ dir: String, _ key: String, _ target: Location) -> Step {
        Step(entry: Entry([dir, key], target, ""), absolute: true)
    }

    private static func ambiguous(_ g: Genealogy, _ seg: String, _ matches: [Person]) -> NotFound {
        var sb = seg + ": " + String(matches.count) + " people match; be more specific or use an id:"
        for p in matches.prefix(8) {
            sb += "\n  " + p.key().jPadRight(6) + p.label()
                + (g.matchedAs(p, seg).isEmpty ? "" : "  (matched " + g.matchedAs(p, seg) + ")")
        }
        if matches.count > 8 { sb += "\n  … (try: find " + seg + ")" }
        return NotFound(sb)
    }

    private func walk(_ segs: [String]) throws -> Location {
        var loc = Location.root
        for s in segs {
            guard let e = fileSystem.entries(loc).first(where: { $0.name() == s }) else {
                throw NotFound(s + ": not found in " + fileSystem.describe(loc))
            }
            loc = e.target
        }
        return loc
    }

    private static func canonicalSegments(_ loc: Location) -> [String] {
        let c = loc.canonicalPath()
        return c == "/" ? [] : c.jSubstring(1).jSplit("/")
    }
}
