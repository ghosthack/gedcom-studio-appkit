import Foundation
import GedcomCore

final class EditCommand: Command {
    func name() -> String { "edit" }
    func takesPaths() -> Bool { true }
    func summary() -> String { "change a person's name, sex, events and facts, or a family's events" }

    func usage() -> String {
        """
        edit [PATH] [FIELD=VALUE...]

        With no assignments, opens the person or family (default: where you
        are) as a short form in $VISUAL / $EDITOR (default vi). Save and quit
        to apply; quit without saving, or exit non-zero (:cq), to cancel. If a
        value is invalid the form reopens with the error at the top.

        With assignments, applies them directly, which is handy in scripts:

          edit sex=F
          edit mother birth.date="12 jun 1850" birthplace="Genova, Italia"
          edit @I12@ deceased=yes
          edit christened="20 jun 1850" buried=1920 burialplace=Staglieno
          edit occupation=Sailor residence=Livorno
          edit census.date=1881 census.place=London religion=Methodist
          edit emigrated=1890 cremated=1950
          edit residence.2.place=Paris occupation.2=Teacher
          edit event.type="First communion" event.date=1862 fact.type="Eye colour" fact=Blue
          edit surname=Rossi given="Maria Luisa"
          edit families/F4 married="12 jun 1870" marriage.place=Roma
          edit @F2@ divorced=yes hidden=yes
          edit @F2@ engaged=1869 banns.place=Roma marriage.2.date=1900

        Changes are held in memory (the prompt shows *) until you run `save`.
        To change who belongs to a family, see `help link` and `help unlink`.

        Person fields:
        \(Style.wrap(EditCommand.personFields({ !$0.isExtra() }, false), "  ", 76))
          aliases: first, last, gender, born, birthplace, died, deathplace, dead,
          baptism, christened, baptismplace, buried, burialplace, job, residence
        More events, each as NAME.date and NAME.place (census.date=1881):
        \(Style.wrap(EditCommand.personFields({ $0.isExtra() && !$0.isAttribute() && !EditCommand.typed($0.tag()) }, true), "  ", 76))
        More facts, with a value (religion=Catholic):
        \(Style.wrap(EditCommand.personFields({ $0.isExtra() && $0.isAttribute() && !EditCommand.typed($0.tag()) }, true), "  ", 76))
          aliases: an event's verb or GEDCOM tag (emigrated, cremated, cens),
          NAMEplace (emigratedplace); the form shows these once recorded
        More than one of a kind are numbered in file order: residence.date
        is the first residence's, residence.2.date the second's, occupation.2
        the second occupation. The next number adds one (residence.3.place=Lyon
        when there are two); emptying a fact, or an event's date and place,
        removes it.
        Any other event or fact names itself in a type: event.type, event.date
        and event.place ("First communion"); fact.type and fact, its value
        ("Eye colour", Blue). They are numbered too (event.2.type), for a
        family as for a person; emptying all of one's fields removes it.
        Family fields: \(FamilyForm.Field.allCases.filter { !$0.isExtra() }.map { $0.key }.joined(separator: ", "))
          aliases: married, wedding, marriageplace, divorce, divorceplace, hide
        More family events, each as NAME.date and NAME.place (engagement.date=1869):
        \(Style.wrap(EditCommand.familyEvents(), "  ", 76))
          aliases: an event's verb or GEDCOM tag (engaged, annulled, marb),
          license, divorce.filed; the form shows these once recorded,
          and numbers them as for a person (marriage.2.date)
        Dates: \(GedDate.EXAMPLES)

        """
    }

    /// The rarer family events' names, once each.
    private static func familyEvents() -> [String] {
        var out: [String] = []
        for f in FamilyForm.Field.allCases where f.isExtra() && !typed(f.tag()) && !out.contains(f.noun()) { out.append(f.noun()) }
        return out
    }

    /// The generic event and fact, which the help explains apart.
    private static func typed(_ tag: String?) -> Bool {
        tag == "EVEN" || tag == "FACT"
    }

    /// Person field keys, or with `nouns` each event's name once.
    private static func personFields(_ which: (PersonForm.Field) -> Bool, _ nouns: Bool) -> [String] {
        var out: [String] = []
        for f in PersonForm.Field.allCases where which(f) {
            let k = nouns ? f.noun() : f.key
            if !out.contains(k) { out.append(k) }
        }
        return out
    }

    func run(_ args: [String], _ ctx: Context) throws {
        var path = ""
        var assignments = LinkedMap<String, String>()
        for a in args {
            let eq = a.jIndexOf("=")
            if eq > 0 {
                let key = a.jSubstring(0, eq)
                if assignments.put(key, a.jSubstring(eq + 1)) != nil { throw CommandException(key + " given twice") }
            } else if path.isEmpty {
                path = a
            } else {
                throw CommandException("unexpected '" + a + "' (quote values with spaces: birthplace=\"Genova, Italia\")")
            }
        }
        let loc = try ctx.nav.resolve(path).location
        let target: Editable
        switch loc {
        case .personDir(let p): target = try PersonEdit(p, ctx)
        case .familyDir(let f): target = try FamilyEdit(f, ctx)
        default:
            throw CommandException("only people and families can be edited; " + ctx.fs().describe(loc) + " is neither")
        }
        if assignments.isEmpty { try interactive(target, ctx) } else { try commit(target, assignments, ctx) }
    }

    /// One change, as shown after an edit.
    struct Row {
        let field: String
        let before: String
        let after: String
    }

    /// A person or family seen through its form. The changes are kept by
    /// the editable itself (Java's type parameter `C`), between `diff` and
    /// `apply`.
    class Editable {
        func key() -> String { fatalError() }
        func render(_ error: String?) throws -> String { fatalError() }
        /// The changes `FIELD=VALUE` pairs ask for; their count.
        func diff(_ byKey: LinkedMap<String, String>) throws -> Int { fatalError() }
        /// The changes a form asks for, against what it showed: the record
        /// may have changed while the form was out. Throws
        /// [IllegalArgumentException] or [Conflict].
        func diffForm(_ text: String) throws -> Int { fatalError() }
        /// Takes the record as it now is as what the form showed, once the
        /// person has been told what changed.
        func reseen() throws {}
        func rows() -> [Row] { fatalError() }
        /// Applies the changes; returns the heading to print above them.
        func apply() throws -> String { fatalError() }
        /// Things worth pointing out once the changes are applied.
        func notes() -> [String] { [] }

        /// Maps `FIELD=VALUE` keys to form fields.
        static func fields<F: Hashable>(_ byKey: LinkedMap<String, String>, _ parse: (String) -> F?,
                                        _ unknown: (String) throws -> String) throws -> LinkedMap<F, String> {
            var out = LinkedMap<F, String>()
            for (k, v) in byKey {
                guard let f = parse(k) else { throw CommandException(try unknown(k)) }
                if out.put(f, v) != nil { throw CommandException(k + " given twice") }
            }
            return out
        }
    }

    /// A person or family edited through its form, plain fields and numbered
    /// ones (see [Numbered]) together. `F` is the form's field type, `C` its
    /// change type. Java's `FormEdit`.
    class FormEdit<F: Hashable, C>: Editable {
        let ctx: Context
        private let fields: Numbered.Fields<F>
        private var seen = LinkedMap<F, String>()
        private var seenNumbered = LinkedMap<String, String>()
        private var changes: [C] = []
        /// The numbered fields' changes (`residence.2.place`) and their writer, from the last diff.
        private var more = Numbered.Result.NONE

        init(_ ctx: Context, _ fields: Numbered.Fields<F>) {
            self.ctx = ctx
            self.fields = fields
        }

        func node() throws -> Node { fatalError() }
        func values() throws -> LinkedMap<F, String> { fatalError() }
        func diffFields(_ requested: LinkedMap<F, String>) throws -> [C] { fatalError() }
        /// As [diffFields(_:)], against what the form showed.
        func diffFields(_ seen: LinkedMap<F, String>, _ requested: LinkedMap<F, String>) throws -> [C] { fatalError() }
        func field(_ c: C) -> F { fatalError() }
        func before(_ c: C) -> String { fatalError() }
        func after(_ c: C) -> String { fatalError() }
        func events(_ ops: [RecordEdits.Op]) throws -> RecordEdits.Plan { fatalError() }
        /// Applies the plain fields' changes, then `plan`; returns the heading.
        func apply(_ changes: [C], _ plan: RecordEdits.Plan) throws -> String { fatalError() }
        /// The message for a field this form doesn't have.
        func unknown(_ key: String) throws -> String { fatalError() }

        override func reseen() throws {
            seen = try values()
            seenNumbered = Numbered.values(fields, try node())
        }

        override func diff(_ byKey: LinkedMap<String, String>) throws -> Int {
            let fields = self.fields
            let parsed = try Editable.fields(byKey, { Numbered.anyField(fields, $0) }, unknown)
            return try changes(try diffFields(Numbered.plain(parsed)), LinkedMap(), parsed)
        }

        override func diffForm(_ text: String) throws -> Int {
            let fields = self.fields
            let parsed = try Records.parseForm(text, { Numbered.anyField(fields, $0) }, { Numbered.keyOf(fields, $0) })
            return try changes(try diffFields(seen, Numbered.plain(parsed)), seenNumbered, parsed)
        }

        private func changes(_ plain: [C], _ seenNumbered: LinkedMap<String, String>,
                             _ parsed: LinkedMap<Numbered.AnyField<F>, String>) throws -> Int {
            var after = LinkedMap<F, String>()
            for c in plain { _ = after.put(field(c), self.after(c)) }
            more = try Numbered.diff(try node(), fields, ctx.g().isGedcom7(), seenNumbered, Numbered.numbered(parsed),
                                     after, events)
            changes = plain
            return changes.count + more.changes.count
        }

        override func rows() -> [Row] {
            changes.map { Row(field: fields.key(field($0)), before: before($0), after: after($0)) }
                + more.changes.map { Row(field: $0.key, before: $0.before, after: $0.after) }
        }

        override func apply() throws -> String {
            let plan = more.plan
            more = Numbered.Result.NONE
            return try apply(changes, plan)
        }
    }

    final class PersonEdit: FormEdit<PersonForm.Field, PersonForm.Change> {
        private let id: String
        private let keyText: String
        private var noteList: [String] = []

        init(_ p: Person, _ ctx: Context) throws {
            id = p.id
            keyText = p.key()
            super.init(ctx, PersonForm.NUMBERED)
            try reseen()
        }

        /// The person as they are now; another front end may have changed
        /// them, or deleted them, while the form was out.
        private func p() throws -> Person {
            guard let p = ctx.g().person(id) else { throw CommandException(keyText + " was deleted meanwhile; nothing was changed") }
            return p
        }

        override func key() -> String { keyText }
        override func render(_ error: String?) throws -> String { PersonForm.render(try p(), error) }
        override func node() throws -> Node { try p().node }
        override func values() throws -> LinkedMap<PersonForm.Field, String> { PersonForm.values(try p()) }
        override func diffFields(_ requested: LinkedMap<PersonForm.Field, String>) throws -> [PersonForm.Change] {
            try PersonForm.diff(try p(), requested, ctx.g().isGedcom7())
        }
        override func diffFields(_ seen: LinkedMap<PersonForm.Field, String>,
                                 _ requested: LinkedMap<PersonForm.Field, String>) throws -> [PersonForm.Change] {
            try PersonForm.diff(try p(), seen, requested, ctx.g().isGedcom7())
        }
        override func field(_ c: PersonForm.Change) -> PersonForm.Field { c.field }
        override func before(_ c: PersonForm.Change) -> String { c.before }
        override func after(_ c: PersonForm.Change) -> String { c.after }
        override func events(_ ops: [RecordEdits.Op]) throws -> RecordEdits.Plan {
            try RecordEdits.personEvents(ctx.g(), try p(), ops)
        }

        /// Points family fields at the family they belong to.
        override func unknown(_ key: String) throws -> String {
            if Numbered.anyField(FamilyForm.NUMBERED, key) == nil { return "unknown field '" + key + "' (see: help edit)" }
            let p = try self.p()
            let families = ctx.g().familiesAsSpouse(p)
            let where_ = families.count == 1 ? "edit families/" + families[0].key() + " " + key + "=…"
                : families.isEmpty ? "and " + p.name.display() + " has no family as a partner"
                : "use: edit families/F… " + key + "=… (one of: " + families.map { $0.key() }.joined(separator: ", ") + ")"
            return key + " is a family field: " + where_
        }

        override func apply(_ changes: [PersonForm.Change], _ plan: RecordEdits.Plan) throws -> String {
            var fresh = try p()
            // the plain fields first: a first residence they add comes before a residence.2
            if !changes.isEmpty { fresh = PersonForm.apply(ctx.g(), fresh, changes) }
            if !plan.isEmpty() { fresh = RecordEdits.apply(ctx.g(), fresh, [plan]) }
            let s = ctx.style
            noteList.removeAll()
            if changes.contains(where: { $0.field == .SEX }) {
                for f in ctx.g().familiesAsSpouse(fresh) {
                    let husband = f.husband == fresh.id
                    let clash = husband ? fresh.sex == .FEMALE : fresh.sex == .MALE
                    if clash {
                        noteList.append("note: still recorded as the " + (husband ? "husband" : "wife") + " in " + f.key()
                            + "; to swap: unlink /families/" + f.key() + "/" + (husband ? "husband" : "wife")
                            + ", then link " + fresh.key() + " /families/" + f.key() + "/" + (husband ? "wife" : "husband"))
                    }
                }
            }
            return s.bold(fresh.name.display()) + "  " + s.dim(fresh.key())
        }

        override func notes() -> [String] { noteList }
    }

    final class FamilyEdit: FormEdit<FamilyForm.Field, FamilyForm.Change> {
        private let id: String
        private let keyText: String

        init(_ f: Family, _ ctx: Context) throws {
            id = f.id
            keyText = f.key()
            super.init(ctx, FamilyForm.NUMBERED)
            try reseen()
        }

        private func f() throws -> Family {
            guard let f = ctx.g().family(id) else { throw CommandException(keyText + " was deleted meanwhile; nothing was changed") }
            return f
        }

        override func key() -> String { keyText }
        override func render(_ error: String?) throws -> String { FamilyForm.render(ctx.g(), try f(), error) }
        override func node() throws -> Node { try f().node }
        override func values() throws -> LinkedMap<FamilyForm.Field, String> { FamilyForm.values(try f()) }
        override func diffFields(_ requested: LinkedMap<FamilyForm.Field, String>) throws -> [FamilyForm.Change] {
            try FamilyForm.diff(try f(), requested, ctx.g().isGedcom7())
        }
        override func diffFields(_ seen: LinkedMap<FamilyForm.Field, String>,
                                 _ requested: LinkedMap<FamilyForm.Field, String>) throws -> [FamilyForm.Change] {
            try FamilyForm.diff(try f(), seen, requested, ctx.g().isGedcom7())
        }
        override func field(_ c: FamilyForm.Change) -> FamilyForm.Field { c.field }
        override func before(_ c: FamilyForm.Change) -> String { c.before }
        override func after(_ c: FamilyForm.Change) -> String { c.after }
        override func events(_ ops: [RecordEdits.Op]) throws -> RecordEdits.Plan {
            try RecordEdits.familyEvents(ctx.g(), try f(), ops)
        }

        override func unknown(_ key: String) throws -> String {
            Numbered.anyField(PersonForm.NUMBERED, key) != nil
                ? key + " is a person field: edit husband, wife or a child (e.g. edit husband " + key + "=…)"
                : "unknown field '" + key + "' (see: help edit)"
        }

        override func apply(_ changes: [FamilyForm.Change], _ plan: RecordEdits.Plan) throws -> String {
            var fresh = try f()
            // the plain fields first: a first marriage they add comes before a marriage.2
            if !changes.isEmpty { fresh = FamilyForm.apply(ctx.g(), fresh, changes) }
            if !plan.isEmpty() { fresh = RecordEdits.apply(ctx.g(), fresh, [plan]) }
            let s = ctx.style
            return s.bold(ctx.fs().familyTitle(fresh)) + "  " + s.dim(fresh.key())
        }
    }

    private func commit(_ target: Editable, _ byKey: LinkedMap<String, String>, _ ctx: Context) throws {
        do {
            _ = try target.diff(byKey)
        } catch let e as IllegalArgumentException {
            throw CommandException(e.message)
        }
        try show(target, ctx)
    }

    private func interactive(_ target: Editable, _ ctx: Context) throws {
        var error: String? = nil
        let file = NSTemporaryDirectory() + "ged-" + target.key() + "-" + UUID().uuidString.prefix(8).lowercased() + ".txt"
        defer { try? FileManager.default.removeItem(atPath: file) }
        var form = try target.render(nil)
        // after a conflict the form comes back as typed; saving it as it is applies it
        var conflicted = false
        while true {
            try Data(form.utf8).write(to: URL(fileURLWithPath: file))
            let saved: Bool
            do {
                // the other front ends carry on while the form is out
                saved = try ctx.store.outside { try ctx.editor.edit(file) }
            } catch let e as IllegalStateException {
                throw CommandException(e.message)
            }
            ctx.nav.refresh()
            let edited = String(decoding: FileManager.default.contents(atPath: file) ?? Data(), as: UTF8.self)
            if !saved || (edited.jEquals(form) && !conflicted) {
                ctx.out.println(ctx.style.dim("edit cancelled; nothing changed"))
                return
            }
            do {
                _ = try target.diffForm(edited)
                try show(target, ctx)
                return
            } catch let e as IllegalArgumentException {
                conflicted = e is Conflict
                if conflicted { try target.reseen() }
                error = e.message + (conflicted ? "; save again to apply your values anyway" : "")
                form = Records.reopened(edited, error) // their text, not the record's
                ctx.out.println(ctx.style.red("edit: " + error!) + ctx.style.dim("  (reopening the form)"))
            }
        }
    }

    private func show(_ target: Editable, _ ctx: Context) throws {
        let s = ctx.style
        let rows = target.rows()
        if rows.isEmpty {
            ctx.out.println(s.dim("no changes"))
            return
        }
        let heading = try target.apply()
        ctx.nav.refresh()
        ctx.out.println(heading + "  " + String(rows.count) + (rows.count == 1 ? " change" : " changes"))
        let width = max(12, rows.map { $0.field.jLength + 1 }.max() ?? 0)
        for c in rows {
            ctx.out.println("  " + s.cyan(Style.pad(c.field, width)) + " "
                + (c.before.isEmpty ? s.dim("(empty)") : s.red(c.before)) + s.dim(" → ")
                + (c.after.isEmpty ? s.dim("(removed)") : s.green(c.after)))
        }
        target.notes().forEach { ctx.out.println(s.yellow($0)) }
        EditCommand.unsaved(ctx)
    }

    static func unsaved(_ ctx: Context) {
        let s = ctx.style
        ctx.out.println(s.yellow("unsaved") + s.dim(": " + String(ctx.g().dirtyCount()) + " record(s) modified; run `save` to write the file"))
    }
}
