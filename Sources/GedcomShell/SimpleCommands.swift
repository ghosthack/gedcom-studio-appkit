import GedcomCore

final class PwdCommand: Command {
    private let opts = Options()
        .flag("P", "physical", "print the canonical path (/people/I7) instead of the route taken")

    func name() -> String { "pwd" }
    func options() -> Options { opts }
    func summary() -> String { "print the current path" }

    func usage() -> String {
        """
        pwd [-P]

        The logical path records how you got here, e.g.
        /people/I1/children/I7/father. With -P, prints where you are.


        """ + opts.describe()
    }

    func run(_ args: [String], _ ctx: Context) throws {
        let o = try opts.parse(args)
        if !o.positionals.isEmpty { throw CommandException("too many arguments") }
        let cwd = ctx.nav.cwd()
        ctx.out.println(o.has("physical") ? cwd.location.canonicalPath() : cwd.text())
    }
}

final class CdCommand: Command {
    func name() -> String { "cd" }
    func takesPaths() -> Bool { true }
    func summary() -> String { "change the current person, family or directory" }

    func usage() -> String {
        """
        cd [PATH]

        With no PATH, goes to the home person (~). Segments may be entry
        names, row numbers from `ls`, ids, or name fragments:

          cd father/father       paternal grandfather
          cd children/2          second child
          cd 3                   third row of `ls`
          cd @I12@               jump to a person by id (I12 works too)
          cd "maria lopez"       jump to the only person matching the name
          cd /found/1            first result of the last `find`
          cd ..                  step back along the path you came by
          cd -                   previous directory

        """
    }

    func run(_ args: [String], _ ctx: Context) throws {
        if args.count > 1 { throw CommandException("too many arguments (quote names with spaces)") }
        let target = try ctx.nav.resolve(args.isEmpty ? "~" : args[0])
        ctx.nav.cd(target)
    }
}

final class LsCommand: Command {
    private let opts = Options()
        .flag("l", "long", "full dates and birth/death places")
        .value("s", "sort", "KEY", "sort by " + Listing.SORT_KEYS.joined(separator: "|"), Listing.SORT_KEYS)
        .flag("r", "reverse", "reverse the sort order")

    func name() -> String { "ls" }
    func options() -> Options { opts }
    func takesPaths() -> Bool { true }
    func summary() -> String { "list the entries of a directory (a person lists their relatives)" }

    func usage() -> String {
        """
        ls [-l] [-s KEY] [-r] [PATH...]

        Lists PATH (default: the current directory). Rows are numbered; the
        number can be used as a path segment, e.g. `cd 3` or `show children/2`.
        Numbers stay attached to rows when sorting.

          ls                     relatives of the current person
          ls /people -s birth    everyone, oldest first
          ls -s birthday ~       birthday calendar of your relatives
          ls families            the families the current person belongs to


        """ + opts.describe()
    }

    func run(_ args: [String], _ ctx: Context) throws {
        let o = try opts.parse(args)
        let paths = o.positionals.isEmpty ? [""] : o.positionals
        for i in 0..<paths.count {
            let loc = try ctx.nav.resolve(paths[i]).location
            if paths.count > 1 {
                if i > 0 { ctx.out.println() }
                ctx.out.println(ctx.style.heading(paths[i] + ":"))
            }
            let rows = try Listing.sort(Listing.number(ctx.fs().rows(loc)), o.get("sort") ?? "", o.has("reverse"))
            ctx.out.print(Listing.render(rows, o.has("long"), ctx))
            if loc.isPersonDir || loc.isFamilyDir {
                let dirs = ctx.fs().entries(loc).filter { !$0.target.isPersonDir }
                    .map { $0.name() + "/ (" + String(ctx.fs().rows($0.target).count) + ")" }
                ctx.out.println(ctx.style.dim("groups: " + dirs.joined(separator: "  ")))
            }
        }
    }
}

final class FindCommand: Command {
    private let opts = Options()
        .value("b", "born", "RANGE", "birth year in RANGE")
        .value("d", "died", "RANGE", "death year in RANGE")
        .value("p", "place", "TEXT", "any event place contains TEXT")
        .value("x", "sex", "M|F|U", "sex")
        .value(nil, "ancestors-of", "PATH", "only ancestors of PATH")
        .value(nil, "descendants-of", "PATH", "only descendants of PATH")
        .flag("l", "long", "full dates and places in the result table")
        .value("s", "sort", "KEY", "sort by " + Listing.SORT_KEYS.joined(separator: "|") + " (default name)", Listing.SORT_KEYS)
        .flag("r", "reverse", "reverse the sort order")

    func name() -> String { "find" }
    func options() -> Options { opts }
    func summary() -> String { "search people by name, dates, place, sex or lineage" }

    func usage() -> String {
        """
        find [OPTIONS] [NAME...]

        Every NAME word must appear in the person's name (case- and
        accent-insensitive: `jose` finds José). Options narrow further; at
        least one NAME or option is required. Results are kept in /found, so
        `cd /found/2` or `show /found/2` reaches the second hit.

        RANGE is YEAR, FROM..TO, ..TO or FROM.. (inclusive), e.g. 1800..1850.

          find maria lopez
          find -b 1700..1750 -p paris
          find --ancestors-of ~ -p italy -s birth
          find -x F --descendants-of @I12@


        """ + opts.describe()
    }

    func run(_ args: [String], _ ctx: Context) throws {
        let o = try opts.parse(args)
        if o.positionals.isEmpty && o.values.keys.allSatisfy({ ["long", "sort", "reverse"].contains($0) }) {
            throw CommandException("give a NAME or a filter (see: help find)")
        }
        let g = ctx.g()
        var filters: [(Person) -> Bool] = []
        let name = o.positionals.joined(separator: " ")
        if !name.jIsBlank { filters.append { g.nameMatches($0, name) } }
        if let r = try o.get("born").map(FindCommand.range) { filters.append { r($0.birth()) } }
        if let r = try o.get("died").map(FindCommand.range) { filters.append { r($0.death()) } }
        if let t = o.get("place").map(Genealogy.fold) {
            filters.append { p in p.events.contains { Genealogy.fold($0.place).jContains(t) } }
        }
        if let sx = try o.get("sex").map(FindCommand.sex) { filters.append { $0.sex == sx } }

        var pool = g.people()
        if let a = o.get("ancestors-of") { pool = g.ancestors(try FindCommand.personAt(a, ctx)) }
        if let d = o.get("descendants-of") {
            let desc = g.descendants(try FindCommand.personAt(d, ctx))
            pool = pool.filter { desc.contains($0) }
        }
        let results = pool.filter { p in filters.allSatisfy { $0(p) } }

        let rows = Listing.number(results.map { Entry($0.key(), .personDir($0), "") })
        let sorted = try Listing.sort(rows, o.get("sort") ?? "name", o.has("reverse"))
        // Store results in display order so /found/N matches the # column.
        let ordered = sorted.map { $0.entry.target.person! }
        ctx.fs().setFound(args.joined(separator: " "), ordered)

        let s = ctx.style
        if ordered.isEmpty {
            ctx.out.println(s.yellow("no matches"))
            return
        }
        ctx.out.print(Listing.render(Listing.number(ctx.fs().rows(.found)), o.has("long"), ctx) { g.matchedAs($0, name) })
        ctx.out.println(s.dim(String(ordered.count) + (ordered.count == 1 ? " match" : " matches") + " → /found  (cd /found/N)"))
    }

    private static func personAt(_ path: String, _ ctx: Context) throws -> Person {
        if let p = try ctx.nav.resolve(path).location.person { return p }
        throw CommandException(path + " is not a person")
    }

    private static let RANGE = JRegex("(\\d{1,4})?\\s*(\\.\\.|-)?\\s*(\\d{1,4})?")

    static func range(_ spec: String) throws -> (GedDate) -> Bool {
        let m = RANGE.matches(spec.jStrip())
        guard let m, !(m.group(1) == nil && m.group(3) == nil), !(m.group(2) == nil && m.group(3) != nil && m.group(1) != nil) else {
            throw CommandException("bad year range '" + spec + "' (try 1850, 1800..1850, ..1700, 1900..)")
        }
        let from: Int, to: Int
        if m.group(2) == nil {
            from = Int(m.group(1)!)!
            to = from
        } else {
            from = m.group(1).map { Int($0)! } ?? Int(Int32.min)
            to = m.group(3).map { Int($0)! } ?? Int(Int32.max)
        }
        if from > to { throw CommandException("empty year range '" + spec + "'") }
        return { d in d.hasYear() && d.year >= from && d.year <= to }
    }

    private static func sex(_ v: String) throws -> Person.Sex {
        switch v.jUpper() {
        case "M", "MALE": return .MALE
        case "F", "FEMALE": return .FEMALE
        case "U", "?", "UNKNOWN": return .UNKNOWN
        default: throw CommandException("sex must be M, F or U")
        }
    }
}

final class TreeCommand: Command {
    private let opts = Options()
        .flag("a", "ancestors", "show the pedigree (parents, grandparents, ...)")
        .flag("d", "descendants", "show descendants (default)")
        .value("n", "depth", "N", "generations to show (default 3)")
        .flag(nil, "all", "no depth limit")
        .flag("S", "no-spouses", "descendants: don't show partners; list children directly")

    func name() -> String { "tree" }
    func options() -> Options { opts }
    func takesPaths() -> Bool { true }
    func summary() -> String { "draw descendants (default) or ancestors (-a)" }

    func usage() -> String {
        """
        tree [-a|-d] [-n N|--all] [-S] [PATH]

        Draws the family tree rooted at PATH (default: current person; for a
        family, its partners). People appearing twice — common in royal
        lines — are drawn once and then marked ↻.

          tree                   3 generations of descendants
          tree -a -n 5           5 generations of ancestors
          tree --all -S ~        every descendant of the home person, no partners


        """ + opts.describe()
    }

    func run(_ args: [String], _ ctx: Context) throws {
        let o = try opts.parse(args)
        if o.positionals.count > 1 { throw CommandException("too many arguments") }
        if o.has("ancestors") && o.has("descendants") { throw CommandException("choose one of -a and -d") }
        let depth = o.has("all") ? Int(Int32.max) : try o.get("depth").map(TreeCommand.depth) ?? 3

        let loc = try ctx.nav.resolve(o.positionals.first ?? "").location
        let roots: [Person]
        switch loc {
        case .personDir(let p): roots = [p]
        case .familyDir(let f):
            let partners = [f.husband, f.wife].compactMap { $0.flatMap { ctx.g().person($0) } }
            if partners.isEmpty { throw CommandException("family " + f.key() + " has no partners") }
            roots = o.has("ancestors") ? partners : [partners[0]]
        default:
            throw CommandException(ctx.fs().describe(loc) + " is not a person or family")
        }
        let r = Renderer(ctx.g(), ctx.style, depth, !o.has("no-spouses"))
        for p in roots {
            if o.has("ancestors") { r.ancestors(p) } else { r.descendants(p) }
        }
        ctx.out.print(r.out)
    }

    private static func depth(_ v: String) throws -> Int {
        guard let n = JNumber.parseInt(v), n >= 1 else {
            throw CommandException("depth must be a positive number, got '" + v + "'")
        }
        return n
    }

    private final class Renderer {
        let g: Genealogy
        let s: Style
        let maxDepth: Int
        let spouses: Bool
        var out = ""
        var drawn = Set<Person>()

        init(_ g: Genealogy, _ s: Style, _ maxDepth: Int, _ spouses: Bool) {
            self.g = g
            self.s = s
            self.maxDepth = maxDepth
            self.spouses = spouses
        }

        func label(_ p: Person) -> String {
            s.bold(p.name.display()) + s.dim(p.lifespan()) + "  " + s.dim(p.key())
        }

        /// Prints a person; returns false (and marks ↻) if already drawn.
        func node(_ prefix: String, _ branch: String, _ relation: String, _ p: Person) -> Bool {
            out += s.dim(prefix + branch)
            if !relation.isEmpty { out += s.cyan(relation) + " " }
            out += label(p)
            let first = drawn.insert(p).inserted
            if !first { out += " " + s.yellow("↻") }
            out += "\n"
            return first
        }

        func descendants(_ root: Person) {
            if !node("", "", "", root) { return }
            descend(root, "", 1)
        }

        private func descend(_ p: Person, _ prefix: String, _ gen: Int) {
            if gen > maxDepth { return }
            let families = g.familiesAsSpouse(p)
            if !spouses {
                let kids = g.children(p)
                for i in 0..<kids.count {
                    let last = i == kids.count - 1
                    if node(prefix, last ? "└── " : "├── ", "", kids[i]) {
                        descend(kids[i], prefix + (last ? "    " : "│   "), gen + 1)
                    }
                }
                return
            }
            for i in 0..<families.count {
                let f = families[i]
                let last = i == families.count - 1
                let partner = f.partnerOf(p.id).flatMap { g.person($0) }
                let d = f.event("MARR")?.date.shortForm() ?? ""
                let marr = d.isEmpty ? "" : " m. " + d
                out += s.dim(prefix + (last ? "└── " : "├── ")) + s.cyan("∞ ")
                    + (partner.map(label) ?? s.dim("(unknown partner)"))
                    + s.dim("  [" + f.key() + marr + "]") + "\n"
                let inner = prefix + (last ? "    " : "│   ")
                let kids = f.children.compactMap { g.person($0) }
                for k in 0..<kids.count {
                    let lastKid = k == kids.count - 1
                    if node(inner, lastKid ? "└── " : "├── ", "", kids[k]) {
                        descend(kids[k], inner + (lastKid ? "    " : "│   "), gen + 1)
                    }
                }
            }
        }

        func ancestors(_ root: Person) {
            if !node("", "", "", root) { return }
            ascend(root, "", 1)
        }

        private func ascend(_ p: Person, _ prefix: String, _ gen: Int) {
            if gen > maxDepth { return }
            let parents = [g.father(p), g.mother(p)].compactMap { $0 }
            for i in 0..<parents.count {
                let parent = parents[i]
                let last = i == parents.count - 1
                if node(prefix, last ? "└── " : "├── ", Renderer.relation(parent, gen) + ":", parent) {
                    ascend(parent, prefix + (last ? "    " : "│   "), gen + 1)
                }
            }
        }

        /// father, grandfather, great-grandfather, 2nd great-grandfather...
        static func relation(_ p: Person, _ gen: Int) -> String {
            let base: String
            switch p.sex { case .MALE: base = "father"; case .FEMALE: base = "mother"; default: base = "parent" }
            switch gen {
            case 1: return base
            case 2: return "grand" + base
            case 3: return "great-grand" + base
            default: return ordinal(gen - 2) + " great-grand" + base
            }
        }

        static func ordinal(_ n: Int) -> String {
            let suffix: String
            if n % 100 >= 11 && n % 100 <= 13 { suffix = "th" } else {
                switch n % 10 { case 1: suffix = "st"; case 2: suffix = "nd"; case 3: suffix = "rd"; default: suffix = "th" }
            }
            return String(n) + suffix
        }
    }
}
