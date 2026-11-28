import GedcomCore

/// Tab completion for the shell: command names, then each command's
/// options and their values (`--theme ba` → `baroque`), and tree paths
/// (`cd fa` → `father/`, `cd children/` → the children's ids). A path
/// segment that matches no entry is tried as a name, the way `cd` reads
/// it: `cd olga` completes to `children/I3/` when Olga is the only match.
final class ShellCompleter {
    private let commands: LinkedMap<String, Command>
    private let aliases: [String: String]
    private let ctx: Context

    init(_ commands: LinkedMap<String, Command>, _ aliases: [String: String], _ ctx: Context) {
        self.commands = commands
        self.aliases = aliases
        self.ctx = ctx
    }

    func complete(_ line: String, _ cursor: Int) -> Completer.Result {
        guard let scan = Scan.of(line.jSubstring(0, cursor)) else { return .none(cursor) }
        return Completer.Result(scan.start, scan.word, candidates(scan.words, scan.word))
    }

    private static let NEGATIVE_NUMBER = JRegex("-\\d.*")

    private func candidates(_ words: [String], _ word: String) -> [Completer.Candidate] {
        if words.isEmpty { return commandNames(word, true) }
        var name = words[0]
        if let a = aliases[name] { name = a.jSplit(" ")[0] }
        if name == "help" { return words.count == 1 ? commandNames(word, false) : [] }
        guard let cmd = commands[name] else { return [] }

        let flags = cmd.options().flags()
        let eq = word.jIndexOf("=")
        if word.jStartsWith("--") && eq > 0 {
            guard let flag = ShellCompleter.find(flags, word.jSubstring(0, eq)) else { return [] }
            return values(flag, word.jSubstring(0, eq + 1), word.jSubstring(eq + 1))
        }
        if words.count > 1, let pending = ShellCompleter.valueOf(flags, words[words.count - 1]) { return values(pending, "", word) }
        if word.jStartsWith("-") && !ShellCompleter.NEGATIVE_NUMBER.isMatch(word) {
            return flags.filter { $0.name.jStartsWith(word) }.map { Completer.Candidate($0.name, " ", $0.name, ctx.style.dim($0.help)) }
        }
        var out: [Completer.Candidate] = []
        if words.count == 1 {
            for w in cmd.firstWords() where w.jStartsWith(word) { out.append(Completer.Candidate(w, " ")) }
        }
        if cmd.takesPaths() { out.append(contentsOf: paths(word)) }
        return out
    }

    private func commandNames(_ word: String, _ withAliases: Bool) -> [Completer.Candidate] {
        var names = Set(commands.keys)
        names.insert("help")
        if withAliases {
            names.insert("exit")
            names.formUnion(aliases.keys)
        }
        return names.sorted { $0.jCompare($1) < 0 }.filter { $0.jStartsWith(word) }.map { Completer.Candidate($0, " ") }
    }

    private static func find(_ flags: [Options.Flag], _ name: String) -> Options.Flag? {
        flags.first { $0.name == name }
    }

    private static let BUNDLE = JRegex("-[A-Za-z]+")

    /// The option whose value `word` leaves pending: `--theme`, `-o`, or
    /// the last letter of a bundle like `-an`.
    private static func valueOf(_ flags: [Options.Flag], _ word: String) -> Options.Flag? {
        if word.jStartsWith("--") {
            guard let f = find(flags, word), f.takesValue() else { return nil }
            return f
        }
        if !BUNDLE.isMatch(word) { return nil }
        let u = Array(word.utf16)
        for i in 1..<u.count {
            if let f = find(flags, "-" + String(utf16CodeUnits: [u[i]], count: 1)), f.takesValue() {
                return i == u.count - 1 ? f : nil
            }
        }
        return nil
    }

    private func values(_ flag: Options.Flag, _ prefix: String, _ word: String) -> [Completer.Candidate] {
        if !flag.choices.isEmpty {
            return flag.choices.filter { $0.jStartsWithIgnoreCase(word) }.map { Completer.Candidate(prefix + $0, " ", $0, "") }
        }
        return flag.arg == "PATH" && prefix.isEmpty ? paths(word) : []
    }

    // ---- paths ------------------------------------------------------------

    private static let ID_LIKE = JRegex("(?i)@?[A-Z]+\\d+@?")

    private func paths(_ word: String) -> [Completer.Candidate] {
        let slash = word.jLastIndexOf("/")
        let dir = word.jSubstring(0, slash + 1)
        let part = word.jSubstring(slash + 1)
        if dir.isEmpty && part == "~" { return [Completer.Candidate("~", "/")] }
        if part == ".." || part == "." { return [Completer.Candidate(dir + "..", "/")] }

        let loc: Location
        do {
            loc = dir.isEmpty ? ctx.nav.cwd().location : try ctx.nav.resolve(dir).location
        } catch {
            return [] // the directory part doesn't resolve (or is ambiguous)
        }
        let fs = ctx.fs()
        var out: [Completer.Candidate] = []
        for e in fs.entries(loc) where e.name().jStartsWithIgnoreCase(part) {
            out.append(entry(dir + e.name(), e.name(), e.target))
        }
        if !out.isEmpty || part.jIsBlank { return out }

        // Like `cd`, a first segment may be any record id, or a name.
        var global = dir.isEmpty
        if case .people = loc { global = true }
        let g = ctx.g()
        if dir.isEmpty && ShellCompleter.ID_LIKE.isMatch(part) {
            let key = part.jReplace("@", "")
            for p in g.people() where p.key().jStartsWithIgnoreCase(key) { out.append(entry(p.key(), p.key(), .personDir(p))) }
            for f in g.families() where f.key().jStartsWithIgnoreCase(key) { out.append(entry(f.key(), f.key(), .familyDir(f))) }
            for k in RecordKind.allCases {
                for r in g.records(k) {
                    let rk = Genealogy.key(r.xref!)
                    if rk.jStartsWithIgnoreCase(key) { out.append(entry(rk, rk, .recordDir(k, r))) }
                }
            }
            if !out.isEmpty { return out }
        }
        for e in fs.rows(loc) {
            if let p = e.target.person, g.nameMatches(p, part) {
                let rel = e.path.joined(separator: "/")
                out.append(matched(entry(dir + rel, rel, e.target), p, part))
            }
        }
        if out.isEmpty && global {
            for p in g.people() where g.nameMatches(p, part) {
                out.append(matched(entry(dir + p.key(), p.key(), .personDir(p)), p, part))
            }
        }
        return out
    }

    /// Adds the other name or nickname `typed` matched, if it wasn't the main one.
    private func matched(_ c: Completer.Candidate, _ p: Person, _ typed: String) -> Completer.Candidate {
        let as_ = ctx.g().matchedAs(p, typed)
        return as_.isEmpty ? c : Completer.Candidate(c.text, c.suffix, c.display, c.note + ctx.style.dim("  (matched " + as_ + ")"))
    }

    /// A directory candidate, listed with who or what it leads to.
    private func entry(_ text: String, _ name: String, _ target: Location) -> Completer.Candidate {
        let note: String
        switch target {
        case .personDir(let p): note = (name.jEquals(p.key()) || name.jEndsWith("/" + p.key()) ? "" : p.key() + "  ") + p.label()
        case .familyDir(let f): note = ctx.fs().familyTitle(f)
        case .recordDir(_, let r): note = Genealogy.recordTitle(r)
        default: note = ""
        }
        return Completer.Candidate(text, "/", name + "/", ctx.style.dim(note))
    }

    // ---- reading the line -------------------------------------------------

    /// The words of the command the cursor is in, and the word being typed.
    /// Reads quotes, escapes and `;` the way [Tokenizer] does.
    struct Scan {
        let words: [String]
        let start: Int
        let word: String

        /// Returns nil when the cursor is inside a `#` comment.
        static func of(_ line: String) -> Scan? {
            var words: [String] = []
            var word: [UInt16] = []
            var start = -1
            var quote: UInt16 = 0
            let u = Array(line.utf16)
            func text() -> String { String(utf16CodeUnits: word, count: word.count) }
            var i = 0
            while i < u.count {
                let c = u[i]
                if quote != 0 {
                    if c == quote { quote = 0 }
                    else if c == 0x5C && quote == 0x22 && i + 1 < u.count { i += 1; word.append(u[i]) }
                    else { word.append(c) }
                } else if JChar.isWhitespace(c) || c == 0x3B {
                    if start >= 0 { words.append(text()) }
                    word.removeAll()
                    start = -1
                    if c == 0x3B { words.removeAll() }
                } else if c == 0x23 && start < 0 {
                    return nil
                } else {
                    if start < 0 { start = i }
                    if c == 0x27 || c == 0x22 { quote = c }
                    else if c == 0x5C { if i + 1 < u.count { i += 1; word.append(u[i]) } }
                    else { word.append(c) }
                }
                i += 1
            }
            return Scan(words: words, start: start < 0 ? u.count : start, word: text())
        }
    }
}
