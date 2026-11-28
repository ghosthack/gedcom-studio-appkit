import Foundation
import GedcomCore

final class AddCommand: Command {
    /// Friendly words for where the new person goes, and the `link` target each means.
    private static let RELATIONS: [String: String] = [
        "child": "children", "spouse": "spouses", "partner": "spouses",
        "sibling": "siblings", "father": "father", "mother": "mother"]

    func name() -> String { "add" }
    func takesPaths() -> Bool { true }
    func firstWords() -> [String] { ["child", "spouse", "partner", "father", "mother", "sibling", "person"] }
    func summary() -> String { "add a new person as a child, partner, parent or sibling" }

    func usage() -> String {
        """
        add RELATION NAME [FIELD=VALUE...]

        Creates a person and links them to where you are. RELATION is child,
        spouse (or partner), father, mother, sibling, or person for someone not
        linked to anyone yet. It can also be any WHERE that `link` accepts,
        such as families/F3/children.

          add child "Maria Rossi" sex=F born="12 jun 1850"
          add father "Giovanni /Rossi/" birthplace=Genova
          add spouse "Juan /Pérez García/" sex=M
          add person "Ana Ruiz"

        In NAME, the surname goes between slashes, as in GEDCOM. Without
        slashes the last word is taken as the surname, so write
        "Juan /Pérez García/" for a compound one. Fathers are recorded as
        male and mothers as female unless sex= says otherwise. The fields
        are those of `edit` (see: help edit).

        The person is numbered after the file's own ids. If anything is
        refused, nothing is added. Changes are held until `save`.

        """
    }

    private static let SLOT_AT_END = JRegex("/?(father|mother|husband|wife)/*$")

    func run(_ args: [String], _ ctx: Context) throws {
        if args.count < 2 { throw CommandException("usage: add RELATION NAME [FIELD=VALUE...] (see: help add)") }
        let relation = args[0]
        let name = args[1]
        var fields = LinkedMap<PersonForm.Field, String>()
        for a in args[2...] {
            let eq = a.jIndexOf("=")
            if eq <= 0 { throw CommandException("unexpected '" + a + "': after the name come FIELD=VALUE pairs (quote names with spaces)") }
            let key = a.jSubstring(0, eq)
            guard let f = PersonForm.Field.parse(key) else { throw CommandException("unknown field '" + key + "' (see: help edit)") }
            if fields.put(f, a.jSubstring(eq + 1)) != nil { throw CommandException(key + " given twice") }
        }
        let rel = relation.jLower()
        var where_: String? = rel == "person" ? nil : AddCommand.RELATIONS[rel] ?? relation
        // a person's husband or wife is their partner; in a family the words name its two places
        if (rel == "husband" || rel == "wife") && ctx.nav.cwd().location.isPersonDir {
            where_ = "spouses"
        }
        let sex: Person.Sex
        switch rel {
        case "father", "husband": sex = .MALE
        case "mother", "wife": sex = .FEMALE
        default: sex = .UNKNOWN
        }
        if name.jIsBlank { throw CommandException("the name is empty") }
        if name.utf16.filter({ $0 == 0x2F }).count % 2 != 0 {
            throw CommandException("unbalanced '/' in the name; write the surname between two: \"Maria /Rossi/\"")
        }

        let g = ctx.g()
        let s = ctx.style
        // where must resolve before anything is created
        if let w = where_ { _ = try ctx.nav.resolve(AddCommand.SLOT_AT_END.replaceAll(w, literal: "")) }
        var p = g.newPerson(AddCommand.gedcomName(name), sex)
        var linked: String? = nil
        let changes: [PersonForm.Change]
        do {
            changes = try PersonForm.diff(p, fields, g.isGedcom7())
            p = PersonForm.apply(g, p, changes)
            if let w = where_ { linked = try LinkCommand.link(ctx, g, p, w) }
        } catch {
            g.removePerson(g.person(p.id) ?? p)
            if let e = error as? IllegalArgumentException { throw CommandException(e.message) }
            throw error
        }
        p = g.person(p.id) ?? p
        ctx.nav.refresh()
        var facts = "given: " + p.name.given + " · surname: " + p.name.surname
        facts += " · sex: " + (p.sex == .UNKNOWN ? "U" : p.sex.code)
        for c in changes where ![PersonForm.Field.GIVEN, .SURNAME, .SEX].contains(c.field) && !c.after.isEmpty {
            facts += " · " + c.field.key + ": " + c.after
        }
        ctx.out.println(s.green("added ") + s.bold(p.name.display()) + " " + s.dim(p.key()) + "  " + s.dim(facts))
        if let linked { ctx.out.println(linked) }
        EditCommand.unsaved(ctx)
    }

    /// `Maria /Rossi/` as given; `Maria Rossi` → `Maria /Rossi/`; `Maria` → `Maria`.
    static func gedcomName(_ typed: String) -> String {
        let t = typed.jStrip().jReplaceAll("\\s+", " ")
        if t.jContains("/") { return t }
        let sp = t.jLastIndexOf(" ")
        return sp < 0 ? t : t.jSubstring(0, sp) + " /" + t.jSubstring(sp + 1) + "/"
    }
}

final class LinkCommand: Command {
    func name() -> String { "link" }
    func takesPaths() -> Bool { true }
    func summary() -> String { "make an existing person a child, partner, parent or sibling" }

    func usage() -> String {
        """
        link PERSON WHERE

        Adds PERSON (any path or id) to a family, as WHERE says, relative to
        where you are:

          link I12 children          a child of the current person
          link I12 spouses           a new partner: starts a family for the two
          link I12 father            the father (likewise mother, parents)
          link I12 siblings          a child of the current person's parents
          link I12 /families/F3/children     a child of family F3
          link I12 /families/F3/wife         the wife in F3 (likewise husband)

        A family is created when one is needed (a first child, a new partner,
        a parent for someone with none). When the current person has several
        families, say which: link I12 families/F3/children.

        Both sides are written (the family's CHIL/HUSB/WIFE line and the
        person's FAMC/FAMS line). Changes are held until `save`; undo one
        with `unlink`.

        """
    }

    func run(_ args: [String], _ ctx: Context) throws {
        if args.count != 2 { throw CommandException("usage: link PERSON WHERE (see: help link)") }
        let who = try LinkCommand.person(ctx, args[0])
        let g = ctx.g()
        do {
            let said = try LinkCommand.link(ctx, g, who, args[1])
            ctx.nav.refresh()
            ctx.out.println(said)
            EditCommand.unsaved(ctx)
        } catch let e as IllegalArgumentException {
            throw CommandException(e.message)
        }
    }

    static func person(_ ctx: Context, _ path: String) throws -> Person {
        let loc = try ctx.nav.resolve(path).location
        if let p = loc.person { return p }
        throw CommandException(path + " is not a person (" + ctx.fs().describe(loc) + ")")
    }

    private static let TRAILING_SLASHES = JRegex("/+$")

    /// Links `x` as `where` says; returns what happened, in a sentence.
    /// Checks come before changes, so a refusal leaves the tree as it was.
    static func link(_ ctx: Context, _ g: Genealogy, _ x: Person, _ where_: String) throws -> String {
        let s = ctx.style
        let name = s.bold(x.name.display()) + " " + s.dim(x.key())

        // father / mother / husband / wife name a slot that may be empty, so
        // they can't be resolved as paths: resolve what comes before them
        let trimmed = TRAILING_SLASHES.replaceAll(where_, literal: "")
        let slash = trimmed.jLastIndexOf("/")
        let last = trimmed.jSubstring(slash + 1).jLower()
        let base = slash < 0 ? "" : where_.jSubstring(0, slash + 1)
        if ["father", "mother", "husband", "wife"].contains(last) {
            let loc = try ctx.nav.resolve(base).location
            let male = last == "father" || last == "husband"
            switch loc {
            case .personDir(let p):
                // a person's husband or wife is a partner, not a parent
                if last == "husband" || last == "wife" {
                    throw CommandException(last + " names a place in a family; for " + p.name.display() + "'s partner use spouses"
                        + " (or families/F…/" + last + ")")
                }
                return try asParent(g, x, p, male ? .HUSB : .WIFE, name)
            case .familyDir(let f):
                let slot: Links.Slot = male ? .HUSB : .WIFE
                try Links.setPartner(g, f, slot, x)
                return name + " is now the " + slot.word + " in " + family(ctx, f)
            default:
                throw CommandException(last + " only makes sense for a person or a family")
            }
        }

        let loc = try ctx.nav.resolve(where_).location
        switch loc {
        case .familyChildren(let f):
            try Links.addChild(g, f, x)
            return name + " is now a child in " + family(ctx, f)
        case .familyDir(let f):
            guard let slot = Links.Slot.of(x) else {
                throw CommandException(x.name.display() + "'s sex is unknown; say which: "
                    + "link " + x.key() + " " + trimmed + "/husband (or /wife)")
            }
            try Links.setPartner(g, f, slot, x)
            return name + " is now the " + slot.word + " in " + family(ctx, f)
        case .group(let p, let r):
            switch r {
            case .CHILDREN:
                try Links.refuseLoop(g, p, x) // before a family is started for them
                var f = try onlyFamily(ctx, p, g.familiesAsSpouse(p), "children")
                let created = f == nil
                if created {
                    f = g.newFamily()
                    try Links.setPartner(g, f!, slotOrHusband(p), p)
                }
                try Links.addChild(g, f!, x)
                return name + " is now a child of " + s.bold(p.name.display()) + " in " + family(ctx, f!)
                    + (created ? s.dim(" (new family)") : "")
            case .SPOUSES:
                return try asPartner(ctx, g, x, p, name)
            case .PARENTS:
                var slot = Links.Slot.of(x)
                if slot == nil {
                    guard let open = g.familiesAsChild(p).first, (open.husband == nil) != (open.wife == nil) else {
                        throw CommandException(x.name.display() + "'s sex is unknown; say which: link " + x.key() + " father (or mother)")
                    }
                    slot = open.husband == nil ? .HUSB : .WIFE
                }
                return try asParent(g, x, p, slot!, name)
            case .SIBLINGS:
                guard let f = g.familiesAsChild(p).first else {
                    throw CommandException(p.name.display() + " has no parents' family yet; link a parent first")
                }
                try Links.addChild(g, f, x)
                return name + " is now a sibling of " + s.bold(p.name.display()) + " in " + family(ctx, f)
            case .FAMILIES:
                throw CommandException("say how: children, spouses, parents, siblings, father or mother (or families/F…/children)")
            }
        default:
            throw CommandException("can't link to " + ctx.fs().describe(loc)
                + "; try children, spouses, parents, siblings, father, mother or a family")
        }
    }

    /// `x` becomes `p`'s father or mother: in `p`'s family as a child, or a
    /// new one if `p` has none.
    private static func asParent(_ g: Genealogy, _ x: Person, _ p: Person, _ slot: Links.Slot, _ name: String) throws -> String {
        let word = slot == .HUSB ? "father" : "mother"
        if Links.Slot.of(x) == slot.other() {
            throw IllegalArgumentException(x.name.display() + " is recorded as " + (slot == .HUSB ? "female" : "male")
                + "; link as " + (slot == .HUSB ? "mother" : "father") + ", or fix with: edit " + x.key() + " sex=…")
        }
        try Links.refuseLoop(g, x, p) // before a family is started for them
        let families = g.familiesAsChild(p)
        let f: Family
        let created = families.isEmpty
        if created {
            f = g.newFamily()
            try Links.setPartner(g, f, slot, x)
            try Links.addChild(g, f, p)
        } else {
            // the first family is the one `father` and `mother` read
            f = families[0]
            if let current = slot == .HUSB ? f.husband : f.wife {
                let who = g.person(current).map { $0.key() + "  " + $0.label() } ?? current
                throw IllegalArgumentException(p.name.display() + " already has a " + word + ": " + who
                    + " (unlink " + word + " first)")
            }
            try Links.setPartner(g, f, slot, x)
        }
        let others = g.family(f.id)!.children.filter { $0 != p.id }.count
        return name + " is now the " + word + " of " + p.name.display()
            + (others > 0 ? " and " + String(others) + " sibling" + (others == 1 ? "" : "s") : "")
            + " (" + f.key() + (created ? ", new family" : "") + ")"
    }

    /// `x` and `p` become partners: filling the empty slot of `p`'s only
    /// half-empty family, or in a new family.
    private static func asPartner(_ ctx: Context, _ g: Genealogy, _ x: Person, _ p: Person, _ name: String) throws -> String {
        if x.id == p.id { throw IllegalArgumentException(x.name.display() + " can't be their own partner") }
        if g.spouses(p).contains(x) { throw IllegalArgumentException(x.name.display() + " is already a partner of " + p.name.display()) }
        let open = g.familiesAsSpouse(p).filter { $0.husband == nil || $0.wife == nil }
        let f: Family
        let created = open.count != 1
        if created {
            f = g.newFamily()
            // by sex where known; same sex or both unknown: p first, as GEDCOM 5.5 has only these two slots
            let sp = Links.Slot.of(p), sx = Links.Slot.of(x)
            let pSlot: Links.Slot = sp != nil && sx != sp ? sp! : sp == nil && sx != nil ? sx!.other() : .HUSB
            try Links.setPartner(g, f, pSlot, p)
            try Links.setPartner(g, f, pSlot.other(), x)
        } else {
            f = open[0]
            try Links.setPartner(g, f, f.husband == nil ? .HUSB : .WIFE, x)
        }
        return name + " and " + ctx.style.bold(p.name.display()) + " are now partners in "
            + family(ctx, g.family(f.id)!) + (created ? ctx.style.dim(" (new family)") : "")
    }

    private static func slotOrHusband(_ p: Person) -> Links.Slot { Links.Slot.of(p) ?? .HUSB }

    /// `p`'s one family as a partner, nil if none; asks which if several.
    private static func onlyFamily(_ ctx: Context, _ p: Person, _ families: [Family], _ rest: String) throws -> Family? {
        if families.count <= 1 { return families.first }
        throw CommandException(p.name.display() + " has " + String(families.count) + " families; say which, e.g. families/"
            + families[0].key() + "/" + rest + "\n" + families.map { "  " + $0.key() + "  " + ctx.fs().familyTitle($0) }.joined(separator: "\n"))
    }

    static func family(_ ctx: Context, _ f: Family) -> String {
        ctx.style.dim(f.key()) + " " + ctx.fs().familyTitle(ctx.g().family(f.id) ?? f)
    }
}

final class UnlinkCommand: Command {
    func name() -> String { "unlink" }
    func takesPaths() -> Bool { true }
    func summary() -> String { "take a person out of a family (the person stays in the file)" }

    func usage() -> String {
        """
        unlink PATH

        PATH ends with the relative to cut loose, and that person leaves the
        family that connects the two. Nobody is deleted:

          unlink children/I12        I12 is no longer a child in this family
          unlink father              the father leaves the parents' family
                                     (so he is no longer the father of the
                                     siblings either)
          unlink spouses/I8          I8 leaves the couple's family; the family
                                     and its children stay with you
          unlink siblings/I3         I3 leaves the shared parents' family
          unlink families/F3         you leave family F3
          unlink /families/F3/wife   the wife leaves F3

        To say "this is not my father" without touching his other children,
        unlink yourself from his side instead: cd father; unlink children/…

        A family left connecting nobody (one member or none) and recording
        nothing else, such as a marriage date or a note, is deleted. Changes are held until `save`; undo with `link`.

        """
    }

    func run(_ args: [String], _ ctx: Context) throws {
        do {
            try unlink(args, ctx)
        } catch let e as IllegalArgumentException {
            // from Links: a record that no longer exists
            throw CommandException(e.message)
        }
    }

    private func unlink(_ args: [String], _ ctx: Context) throws {
        if args.count != 1 { throw CommandException("usage: unlink PATH (see: help unlink)") }
        let typed = args[0].jSplit("/").filter { !$0.isEmpty && $0 != "." }
        // `.`, `-` and `..` name a place, not a relative: the route that led there says nothing about who to cut loose
        if typed.isEmpty || typed.last == ".." || args[0] == "-" {
            throw CommandException(args[0] + " is not a relationship; try children/I3, spouses/I8, father")
        }
        let path = try ctx.nav.resolve(args[0])
        let segs = path.segments
        if segs.count < 2 { throw CommandException(args[0] + " is not a relationship; try children/I3, spouses/I8, father") }
        let g = ctx.g()
        let s = ctx.style
        let last = segs[segs.count - 1].jLower()
        let rel = segs[segs.count - 2].jLower()
        var lines: [String] = []
        var touched: [Family] = []

        // the relative's own location, and the location it was reached from
        if ["father", "mother", "husband", "wife"].contains(last) {
            let x = try UnlinkCommand.person(path.location, args[0])
            let from = try UnlinkCommand.parent(ctx, segs, 1)
            switch from {
            case .personDir(let p): try UnlinkCommand.leaveAsParent(g, x, p, &touched)
            case .familyDir(let f):
                try Links.removePartner(g, f, x)
                touched.append(f)
            default: throw CommandException("can't tell which family " + args[0] + " means")
            }
            lines.append(UnlinkCommand.said(ctx, x, touched, "partner"))
        } else {
            let from = try UnlinkCommand.parent(ctx, segs, 2)
            let target = path.location
            switch rel {
            case "families":
                guard case .familyDir(let f) = target, case .personDir(let p) = from else {
                    throw CommandException(args[0] + " is not a relationship; from a person, unlink families/F… leaves that family")
                }
                let asChild = f.children.contains(p.id)
                if asChild { try Links.removeChild(g, f, p) } else { try Links.removePartner(g, f, p) }
                touched.append(f)
                lines.append(UnlinkCommand.said(ctx, p, touched, asChild ? "child" : "partner"))
            case "children", "spouses", "parents", "siblings":
                let x = try UnlinkCommand.person(target, args[0])
                let families: [Family]
                switch from {
                case .personDir(let p): families = UnlinkCommand.connecting(g, rel, p, x)
                case .familyDir(let f) where rel == "children": families = [f]
                default: throw CommandException("can't tell which family " + args[0] + " means")
                }
                if families.isEmpty { throw CommandException("no family connects these two") }
                let asChild = rel == "children" || rel == "siblings"
                for f in families {
                    if asChild { try Links.removeChild(g, f, x) } else { try Links.removePartner(g, f, x) }
                    touched.append(f)
                }
                lines.append(UnlinkCommand.said(ctx, x, touched, asChild ? "child" : "partner"))
            default:
                throw CommandException(args[0] + " is not a relationship; try children/I3, spouses/I8, father")
            }
        }

        for f in touched {
            let fresh = g.family(f.id) ?? f
            if Links.isDisposable(fresh) {
                try Links.dissolve(g, fresh)
                lines.append(s.dim("  " + fresh.key() + " no longer connected anyone and was deleted"))
            }
        }
        ctx.nav.refresh()
        lines.forEach { ctx.out.println($0) }
        EditCommand.unsaved(ctx)
    }

    private static func person(_ loc: Location, _ path: String) throws -> Person {
        if let p = loc.person { return p }
        throw CommandException(path + " is not a person")
    }

    /// The location `drop` segments up the logical path.
    private static func parent(_ ctx: Context, _ segs: [String], _ drop: Int) throws -> Location {
        try ctx.nav.resolve("/" + segs[0..<(segs.count - drop)].joined(separator: "/")).location
    }

    /// Families that make `x` the `rel` of `p`, which `x` should leave.
    private static func connecting(_ g: Genealogy, _ rel: String, _ p: Person, _ x: Person) -> [Family] {
        switch rel {
        case "children": return g.familiesAsSpouse(p).filter { $0.children.contains(x.id) }
        case "spouses": return g.familiesAsSpouse(p).filter { $0.partnerOf(p.id) == x.id }
        case "parents": return g.familiesAsChild(p).filter { isPartner($0, x) }
        case "siblings":
            let shared = g.familiesAsChild(p).filter { $0.children.contains(x.id) }
            if !shared.isEmpty { return shared }
            // a half-sibling leaves the family that gives them the shared parent
            let parents = g.parents(p)
            return g.familiesAsChild(x).filter { f in parents.contains { isPartner(f, $0) } }
        default: return []
        }
    }

    private static func leaveAsParent(_ g: Genealogy, _ x: Person, _ p: Person, _ touched: inout [Family]) throws {
        for f in g.familiesAsChild(p) where isPartner(f, x) {
            try Links.removePartner(g, f, x)
            touched.append(f)
        }
        if touched.isEmpty { throw CommandException("no family connects these two") }
    }

    private static func isPartner(_ f: Family, _ x: Person) -> Bool { f.husband == x.id || f.wife == x.id }

    /// "Luca Rossi I7 left F4 (was a partner; Sofia Verdi and 1 child remain)".
    private static func said(_ ctx: Context, _ x: Person, _ families: [Family], _ role: String) -> String {
        let s = ctx.style
        let g = ctx.g()
        var sb = s.bold(x.name.display()) + " " + s.dim(x.key()) + " left "
        for i in 0..<families.count {
            let f = g.family(families[i].id) ?? families[i]
            if i > 0 { sb += ", " }
            sb += f.key()
            var remain: [String] = []
            if let q = f.husband.flatMap({ g.person($0) }) { remain.append(q.name.display()) }
            if let q = f.wife.flatMap({ g.person($0) }) { remain.append(q.name.display()) }
            let kids = f.children.count
            if kids > 0 { remain.append(String(kids) + (kids == 1 ? " child" : " children")) }
            let verb = remain.count == 1 && !remain[0].jEndsWith(" children") ? " remains" : " remain"
            sb += s.dim(" (was a " + role + (remain.isEmpty ? "" : "; " + remain.joined(separator: " and ") + verb) + ")")
        }
        return sb
    }
}

final class SaveCommand: Command {
    func name() -> String { "save" }
    func summary() -> String { "write edits back to the GEDCOM file" }

    func usage() -> String {
        """
        save [-f] [FILE]

        Writes the file in its original encoding, line endings and BOM.
        Records you didn't edit are copied byte-for-byte, and within edited
        records only the changed lines differ, so `git diff` stays small.
        The write is atomic (temp file + rename) and keeps file permissions.

        With FILE, writes there instead and leaves the original untouched.
        A FILE that already exists is not replaced unless you say `save -f FILE`.

        If another program changed the file since it was opened, save
        refuses, so that program's changes aren't lost: write a copy with
        `save OTHER.ged` and compare, or overwrite with `save -f`.

        """
    }

    func run(_ argsIn: [String], _ ctx: Context) throws {
        var args = argsIn
        var force = false
        for flag in ["-f", "--force"] {
            if let i = args.firstIndex(of: flag) { args.remove(at: i); force = true }
        }
        for a in args where a.jStartsWith("-") && a.jLength > 1 {
            throw CommandException("unknown option " + a + " (to save to a file of that name: save ./" + a + ")")
        }
        if args.count > 1 { throw CommandException("too many arguments") }
        let g = ctx.g()
        let target: String
        if args.isEmpty {
            guard let src = g.source() else { throw CommandException("no file to save to; give a FILE") }
            target = src
        } else {
            target = Options.home(args[0])
        }
        if !g.isDirty() && args.isEmpty {
            ctx.out.println(ctx.style.dim("nothing to save"))
            return
        }
        let records = g.dirtyCount()
        do {
            if !force && !g.isSource(target) && FileManager.default.fileExists(atPath: target) {
                throw CommandException(target + " already exists; `save -f " + args[0] + "` overwrites it")
            }
            if !force && g.isSource(target) && g.changedOnDisk() {
                throw CommandException(target + " was changed by another program since it was opened; "
                    + "`save OTHER.ged` writes a copy to compare, `save -f` overwrites it")
            }
            try g.save(target)
        } catch let e as Charsets.UnmappableException {
            throw CommandException(e.message + "; nothing was written")
        } catch let e as IOException {
            throw CommandException("can't write " + target + ": " + e.message)
        }
        ctx.out.println(ctx.style.green("saved ") + target
            + ctx.style.dim(" (" + String(records) + " record" + (records == 1 ? "" : "s") + " changed)"))
    }
}
