import GedcomCore

/// Renders numbered listings. Row numbers are the *unsorted* positions,
/// so `cd 3` means the same row no matter how the listing was sorted.
enum Listing {
    struct Row {
        let number: Int
        let entry: Entry
    }

    static let SORT_KEYS = ["name", "surname", "id", "birth", "death", "birthday", "rel", "title"]

    static func number(_ entries: [Entry]) -> [Row] {
        entries.enumerated().map { Row(number: $0.offset + 1, entry: $0.element) }
    }

    /// Sorts by `key`. Rows lacking the key (undated people, directories)
    /// always go last, whichever the direction; ties keep listing order.
    static func sort(_ rows: [Row], _ key: String, _ reverse: Bool) throws -> [Row] {
        let notPerson: (Row) -> Bool = { person($0) == nil }
        let missing: (Row) -> Bool
        let order: (Row, Row) -> Int
        switch key.jLower() {
        case "", "none":
            missing = { _ in false }
            order = { _, _ in 0 }
        case "name":
            missing = notPerson
            order = text { $0.name.full() }
        case "surname":
            missing = notPerson
            order = text { $0.name.surname + " " + $0.name.given }
        case "id":
            missing = { _ in false }
            order = { idKey($0.entry.target).jCompare(idKey($1.entry.target)) }
        case "title":
            missing = { !$0.entry.target.isRecordDir }
            order = { Genealogy.fold(Genealogy.recordTitle($0.entry.target.record!)).jCompare(Genealogy.fold(Genealogy.recordTitle($1.entry.target.record!))) }
        case "birth":
            missing = { notPerson($0) || !person($0)!.birth().hasYear() }
            order = { person($0)!.birth().compareTo(person($1)!.birth()) }
        case "death":
            missing = { notPerson($0) || !person($0)!.death().hasYear() }
            order = { person($0)!.death().compareTo(person($1)!.death()) }
        case "birthday":
            missing = { notPerson($0) || person($0)!.birth().month == 0 }
            let day: (Row) -> Int = { person($0)!.birth().month * 100 + person($0)!.birth().day }
            order = { day($0) < day($1) ? -1 : day($0) > day($1) ? 1 : 0 }
        case "rel":
            missing = { _ in false }
            order = { $0.entry.relation.jCompare($1.entry.relation) }
        default:
            throw CommandException("unknown sort key '" + key + "' (one of " + SORT_KEYS.joined(separator: ", ") + ")")
        }
        var present: [Row] = []
        var absent: [Row] = []
        for r in rows { if missing(r) { absent.append(r) } else { present.append(r) } }
        let full: (Row, Row) -> Int = { a, b in
            let c = order(a, b)
            return c != 0 ? c : a.number < b.number ? -1 : a.number > b.number ? 1 : 0
        }
        present = mergeSort(present) { reverse ? full($1, $0) < 0 : full($0, $1) < 0 }
        return present + absent
    }

    /// A stable sort, as Java's `List.sort`.
    static func mergeSort<T>(_ a: [T], _ less: (T, T) -> Bool) -> [T] {
        a.enumerated().sorted { x, y in
            if less(x.element, y.element) { return true }
            if less(y.element, x.element) { return false }
            return x.offset < y.offset
        }.map { $0.element }
    }

    private static func text(_ f: @escaping (Person) -> String) -> (Row, Row) -> Int {
        { Genealogy.fold(f(person($0)!)).jCompare(Genealogy.fold(f(person($1)!))) }
    }

    private static func idKey(_ loc: Location) -> String {
        let key: String
        switch loc {
        case .personDir(let p): key = p.key()
        case .familyDir(let f): key = f.key()
        case .recordDir: key = loc.recordKey!
        default: key = ""
        }
        // natural order: I2 before I10
        let digits = key.jReplaceAll("\\D", "")
        let n = digits.isEmpty ? 0 : Int(digits.jSubstring(0, min(12, digits.jLength)))!
        return key.jReplaceAll("\\d", "") + JFormat.zeroPad(n, 12)
    }

    static func person(_ r: Row) -> Person? { r.entry.target.person }

    /// As [render(_:_:_:_:)], for the results of a name search: `matched`
    /// gives the other name or nickname a person was found by (or `""`),
    /// shown in a `MATCHED` column when anyone has one.
    static func render(_ rows: [Row], _ longFormat: Bool, _ ctx: Context, _ matched: (Person) -> String = { _ in "" }) -> String {
        if rows.isEmpty { return ctx.style.dim("(empty)") + "\n" }
        let targets = rows.map { $0.entry.target }
        if targets.allSatisfy({ $0.isPersonDir }) { return people(rows, longFormat, ctx, matched) }
        if targets.allSatisfy({ $0.isFamilyDir }) { return families(rows, ctx) }
        if targets.allSatisfy({ $0.isRecordDir }) { return records(rows, ctx) }
        return dirs(rows, ctx)
    }

    private static func people(_ rows: [Row], _ longFormat: Bool, _ ctx: Context, _ matched: (Person) -> String) -> String {
        let showMatched = rows.contains { !matched(person($0)!).isEmpty }
        let s = ctx.style
        let showEntry = rows.contains { !$0.entry.name().jEquals(person($0)!.key()) || $0.entry.path.count > 1 }
        let showRel = rows.contains { !$0.entry.relation.isEmpty }
        var cols: [Table.Column] = [Table.Column.right("#").style(s.dim)]
        if showEntry { cols.append(Table.Column.left("PATH").style(s.blue)) }
        cols.append(Table.Column.left("ID").style(s.dim))
        if showRel { cols.append(Table.Column.left("REL").style(s.cyan)) }
        cols.append(Table.Column.left("NAME").max(longFormat ? 0 : 40).style(s.bold))
        if showMatched { cols.append(Table.Column.left("MATCHED").max(longFormat ? 0 : 40)) }
        cols.append(Table.Column.left("SEX"))
        cols.append(Table.Column.right("BORN"))
        cols.append(Table.Column.right("DIED"))
        if longFormat {
            cols.append(Table.Column.left("BIRTHPLACE").max(36))
            cols.append(Table.Column.left("DEATHPLACE").max(36))
        }
        let table = Table(cols)
        for r in rows {
            let p = person(r)!
            var cells: [String] = [String(r.number)]
            if showEntry { cells.append(r.entry.path.joined(separator: "/")) }
            cells.append(p.key())
            if showRel { cells.append(r.entry.relation) }
            cells.append(p.name.display())
            if showMatched { cells.append(matched(p)) }
            cells.append(p.sex.code)
            cells.append(longFormat ? p.birth().raw : p.birth().shortForm())
            cells.append(longFormat ? p.death().raw : p.isDeceased() && p.death().isEmpty() ? "†" : p.death().shortForm())
            if longFormat {
                cells.append(p.event("BIRT")?.place ?? "")
                cells.append(p.event("DEAT")?.place ?? "")
            }
            table.row(cells.map { Optional($0) })
        }
        return table.render(s)
    }

    private static func families(_ rows: [Row], _ ctx: Context) -> String {
        let s = ctx.style
        let g = ctx.g()
        let showRel = rows.contains { !$0.entry.relation.isEmpty }
        var cols: [Table.Column] = [Table.Column.right("#").style(s.dim), Table.Column.left("ID").style(s.dim)]
        if showRel { cols.append(Table.Column.left("REL").style(s.cyan)) }
        cols.append(Table.Column.left("HUSBAND").max(32).style(s.bold))
        cols.append(Table.Column.left("WIFE").max(32).style(s.bold))
        cols.append(Table.Column.right("MARRIED"))
        cols.append(Table.Column.right("KIDS"))
        let table = Table(cols)
        for r in rows {
            let f = r.entry.target.family!
            var cells: [String] = [String(r.number), f.key()]
            if showRel { cells.append(r.entry.relation) }
            cells.append(f.husband.flatMap { g.person($0) }?.name.display() ?? "—")
            cells.append(f.wife.flatMap { g.person($0) }?.name.display() ?? "—")
            cells.append(f.event("MARR")?.date.shortForm() ?? "")
            cells.append(String(f.children.count))
            table.row(cells.map { Optional($0) })
        }
        return table.render(s)
    }

    /// Notes, sources or media: what each is, and how many use it.
    private static func records(_ rows: [Row], _ ctx: Context) -> String {
        let s = ctx.style
        let showRel = rows.contains { !$0.entry.relation.isEmpty }
        var cols: [Table.Column] = [Table.Column.right("#").style(s.dim), Table.Column.left("ID").style(s.dim)]
        if showRel { cols.append(Table.Column.left("REL").style(s.cyan)) }
        cols.append(Table.Column.left("TITLE").max(60).style(s.bold))
        cols.append(Table.Column.right("USED BY"))
        let table = Table(cols)
        for r in rows {
            let rec = r.entry.target.record!
            var cells: [String] = [String(r.number), r.entry.target.recordKey!]
            if showRel { cells.append(r.entry.relation) }
            cells.append(Genealogy.recordTitle(rec))
            cells.append(String(ctx.g().usersOf(rec).count))
            table.row(cells.map { Optional($0) })
        }
        return table.render(s)
    }

    private static func dirs(_ rows: [Row], _ ctx: Context) -> String {
        let s = ctx.style
        let table = Table(Table.Column.right("#").style(s.dim), Table.Column.left("PATH").style(s.blue),
                          Table.Column.left("REL").style(s.cyan), Table.Column.right("ITEMS"), Table.Column.left("NAME").style(s.bold))
        for r in rows {
            let t = r.entry.target
            let isDir = !(t.isPersonDir || t.isFamilyDir || t.isRecordDir)
            table.row(String(r.number), r.entry.displayPath(), isDir ? "" : r.entry.relation,
                      isDir ? String(ctx.fs().rows(t).count) : "",
                      isDir ? "" : ctx.fs().describe(t))
        }
        return table.render(s)
    }
}
