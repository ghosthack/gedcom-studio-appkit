/// The editable view of a family: marriage and divorce, as a `field: value`
/// form like [PersonForm]. Who belongs to the family is changed with
/// `link` and `unlink`, not here; the form lists them as comments.
public enum FamilyForm {

    public enum Field: CaseIterable, Hashable, Sendable, CustomStringConvertible {
        case MARRIAGE_DATE, MARRIAGE_PLACE, DIVORCE_DATE, DIVORCE_PLACE, DIVORCED

        public var key: String {
            switch self {
            case .MARRIAGE_DATE: "marriage.date"
            case .MARRIAGE_PLACE: "marriage.place"
            case .DIVORCE_DATE: "divorce.date"
            case .DIVORCE_PLACE: "divorce.place"
            case .DIVORCED: "divorced"
            }
        }

        /// Java's `name()`.
        public var name: String { "\(self)" }
        public var description: String {
            switch self {
            case .MARRIAGE_DATE: "MARRIAGE_DATE"
            case .MARRIAGE_PLACE: "MARRIAGE_PLACE"
            case .DIVORCE_DATE: "DIVORCE_DATE"
            case .DIVORCE_PLACE: "DIVORCE_PLACE"
            case .DIVORCED: "DIVORCED"
            }
        }

        /// Accepts the form key plus a few natural aliases for `FIELD=VALUE`.
        public static func parse(_ name: String) -> Field? {
            let n = name.jStrip().jLower().jReplace("_", ".").jReplace("-", ".")
            let alias: String
            switch n {
            case "married", "marriage", "marr", "wed", "wedding", "married.date": alias = "marriage.date"
            case "marriageplace", "married.place", "wedding.place": alias = "marriage.place"
            case "divorce", "div", "divorcedate": alias = "divorce.date"
            case "divorceplace": alias = "divorce.place"
            default: alias = n
            }
            return allCases.first { $0.key == alias }
        }
    }

    public struct Change: Equatable, Sendable {
        public let field: Field
        public let before: String
        public let after: String
        public init(_ field: Field, _ before: String, _ after: String) {
            self.field = field
            self.before = before
            self.after = after
        }
    }

    /// Current values, in form order.
    public static func values(_ f: Family) -> LinkedMap<Field, String> {
        let n = f.node
        var v = LinkedMap<Field, String>()
        v[.MARRIAGE_DATE] = n.first("MARR")?.text("DATE") ?? ""
        v[.MARRIAGE_PLACE] = n.first("MARR")?.text("PLAC") ?? ""
        v[.DIVORCE_DATE] = n.first("DIV")?.text("DATE") ?? ""
        v[.DIVORCE_PLACE] = n.first("DIV")?.text("PLAC") ?? ""
        v[.DIVORCED] = n.first("DIV") != nil ? "yes" : "no"
        return v
    }

    // ---- the text form ----------------------------------------------------

    public static func render(_ g: Genealogy, _ f: Family, _ error: String?) -> String {
        var sb = Records.errorBanner(error)
        sb += "# Editing " + f.key() + "\n"
        if let p = f.husband.flatMap({ g.person($0) }) { sb += "#   husband   " + p.key() + "  " + p.label() + "\n" }
        if let p = f.wife.flatMap({ g.person($0) }) { sb += "#   wife      " + p.key() + "  " + p.label() + "\n" }
        for id in f.children {
            if let p = g.person(id) { sb += "#   child     " + p.key() + "  " + p.label() + "\n" }
        }
        sb += """
            #
            # Change values after the colon; leave a value empty to remove it.
            # Save and quit to apply. Quit without saving (or :cq in vi) to cancel.
            # To change who is in the family, use `link` and `unlink`.
            #
            #   dates     12 JUN 1850 · JUN 1850 · 1850 · ABT 1850 · BEF 1900 · AFT 1900
            #             BET 1800 AND 1810 · FROM 1914 TO 1918 · (free text)
            #             1850-06-12 and "12 june 1850" are converted for you
            #   divorced  yes or no; a divorce date or place implies yes


            """
        var previous: Field? = nil
        for (field, value) in values(f) {
            if previous == .MARRIAGE_PLACE { sb += "\n" }
            sb += ((field.key + ":").jPadRight(16) + " " + value).jStripTrailing() + "\n"
            previous = field
        }
        return sb
    }

    public static func parse(_ text: String) throws -> LinkedMap<Field, String> {
        try Records.parseForm(text, Field.parse, { $0.key })
    }

    /// The changes an edited form asks for; lines left as they were are
    /// not requests (see [PersonForm.diffForm]).
    public static func diffForm(_ f: Family, _ text: String, _ gedcom7: Bool) throws -> [Change] {
        var requested = try parse(text)
        let current = values(f)
        requested.removeAll { k, v in Records.clean(v).jEquals(current[k]!) }
        return try diff(f, requested, gedcom7)
    }

    /// As [PersonForm.diffForm(_:_:_:_:)], for a family.
    public static func diffForm(_ now: Family, _ seen: LinkedMap<Field, String>, _ text: String, _ gedcom7: Bool) throws -> [Change] {
        try diff(now, seen, try parse(text), gedcom7)
    }

    /// As [diff(_:_:_:)], for requests made against `seen`.
    ///
    /// Throws [Conflict] if a requested field was changed meanwhile.
    public static func diff(_ now: Family, _ seen: LinkedMap<Field, String>, _ requested: LinkedMap<Field, String>, _ gedcom7: Bool) throws -> [Change] {
        try diff(now, try Records.againstSeen(values(now), seen, requested, { $0.key }), gedcom7)
    }

    // ---- validation, diff, apply ------------------------------------------

    /// Validates and normalises `requested`; returns only real changes.
    ///
    /// Dates are written in the file's GEDCOM version (`gedcom7`, else 5.5.1).
    ///
    /// Throws [IllegalArgumentException] with a user-facing message.
    public static func diff(_ f: Family, _ requested: LinkedMap<Field, String>, _ gedcom7: Bool) throws -> [Change] {
        let current = values(f)
        var wanted = current
        for (field, value) in requested {
            let v = Records.clean(value)
            switch field {
            case .MARRIAGE_DATE, .DIVORCE_DATE: wanted[field] = try Records.date(field.key, v, current[field], gedcom7)
            case .MARRIAGE_PLACE, .DIVORCE_PLACE: wanted[field] = v
            case .DIVORCED: wanted[field] = try Records.yesNo(field.key, v)
            }
        }

        let divorceFacts = !wanted[.DIVORCE_DATE]!.isEmpty || !wanted[.DIVORCE_PLACE]!.isEmpty
        if divorceFacts && requested.containsKey(.DIVORCED) && wanted[.DIVORCED]! == "no" {
            throw IllegalArgumentException("divorced is 'no' but a divorce date or place is given (clear them too: divorce.date= divorce.place=)")
        }
        if divorceFacts { wanted[.DIVORCED] = "yes" }
        if wanted[.DIVORCED]! == "no" && current[.DIVORCED]! == "yes" {
            if let div = f.node.first("DIV"), Records.hasDetails(div) {
                throw IllegalArgumentException("can't remove the divorce: its record has sources or notes; edit the file directly")
            }
        }
        var changes: [Change] = []
        for field in Field.allCases where !wanted[field]!.jEquals(current[field]!) {
            changes.append(Change(field, current[field]!, wanted[field]!))
        }
        return changes
    }

    /// Family events go after the partners and before children, notes and
    /// sources, which is where genealogy programs put them.
    private static let LEADING = ["HUSB", "WIFE", "MARR", "MARB", "MARC", "MARL", "MARS", "ENGA"]

    /// Inserts a new event line where genealogy programs put it: engagement,
    /// banns and marriage after the partners, the rest after those, all
    /// before the children, notes and sources.
    static func create(_ rec: Node, _ tag: String) -> Node {
        switch tag {
        case "ENGA", "MARB", "MARC", "MARL", "MARS", "MARR":
            // in the order they happen: after the partners and the steps before this one
            let steps = ["ENGA", "MARB", "MARC", "MARL", "MARS", "MARR"]
            let after = ["HUSB", "WIFE"] + steps[0...steps.firstIndex(of: tag)!]
            return rec.insertAfter(after, tag, "")
        default:
            return rec.insertAfter(LEADING + ["DIV", "DIVF", "ANUL", "EVEN", "RESI", "CENS", "FACT"], tag, "")
        }
    }

    /// Writes `changes` into the family's record and returns the
    /// re-indexed family.
    @discardableResult
    public static func apply(_ g: Genealogy, _ f: Family, _ changes: [Change]) -> Family {
        let rec = f.node
        var after = LinkedMap<Field, String>()
        for c in changes { after[c.field] = c.after }

        if after.containsKey(.MARRIAGE_DATE) || after.containsKey(.MARRIAGE_PLACE) {
            Records.event(rec, "MARR", { $0.insertAfter(["HUSB", "WIFE"], "MARR", "") },
                          after[.MARRIAGE_DATE], after[.MARRIAGE_PLACE], false)
        }
        let divorced = after[.DIVORCED]
        if divorced == "no" {
            if let div = rec.first("DIV") { rec.remove(div) }
        } else if after.containsKey(.DIVORCE_DATE) || after.containsKey(.DIVORCE_PLACE) || divorced == "yes" {
            Records.event(rec, "DIV", { $0.insertAfter(LEADING, "DIV", "") },
                          after[.DIVORCE_DATE], after[.DIVORCE_PLACE], true)
        }
        Records.touch(rec, g.isGedcom7())
        return g.updated(f)
    }
}
