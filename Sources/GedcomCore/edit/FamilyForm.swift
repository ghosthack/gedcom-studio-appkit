/// The editable view of a family: marriage, divorce, the rarer family events
/// (engagement, banns, annulment, census…) and whether person pages hide it,
/// as a `field: value` form like [PersonForm]. The rarer events are shown
/// only when the family has them; a comment lists the others. Who belongs to the family is changed with
/// `link` and `unlink`, not here; the form lists them as comments.
public enum FamilyForm {

    public enum Field: CaseIterable, Hashable, Sendable, CustomStringConvertible {
        case ENGAGEMENT_DATE, ENGAGEMENT_PLACE
        case BANNS_DATE, BANNS_PLACE
        case CONTRACT_DATE, CONTRACT_PLACE
        case LICENCE_DATE, LICENCE_PLACE
        case SETTLEMENT_DATE, SETTLEMENT_PLACE
        case MARRIAGE_DATE, MARRIAGE_PLACE
        case FILING_DATE, FILING_PLACE
        case DIVORCE_DATE, DIVORCE_PLACE
        case DIVORCED
        case ANNULMENT_DATE, ANNULMENT_PLACE
        case CENSUS_DATE, CENSUS_PLACE
        case RESIDENCE_DATE, RESIDENCE_PLACE
        /// Any other event or fact, which names itself in a `TYPE` ([Typed]).
        case EVENT_TYPE, EVENT_DATE, EVENT_PLACE
        case FACT_TYPE, FACT
        case HIDDEN

        private struct Info {
            let key: String
            let tag: String?
            let extra: Bool
            let aliases: [String]
            init(_ key: String, _ tag: String? = nil, _ extra: Bool = false, _ aliases: String...) {
                self.key = key
                self.tag = tag
                self.extra = extra
                self.aliases = aliases
            }
        }

        private var info: Info {
            switch self {
            case .ENGAGEMENT_DATE: Info("engagement.date", "ENGA", true, "engaged")
            case .ENGAGEMENT_PLACE: Info("engagement.place", "ENGA", true)
            case .BANNS_DATE: Info("banns.date", "MARB", true, "marriage.banns")
            case .BANNS_PLACE: Info("banns.place", "MARB", true)
            case .CONTRACT_DATE: Info("contract.date", "MARC", true, "marriage.contract")
            case .CONTRACT_PLACE: Info("contract.place", "MARC", true)
            case .LICENCE_DATE: Info("licence.date", "MARL", true, "license", "marriage.licence", "marriage.license")
            case .LICENCE_PLACE: Info("licence.place", "MARL", true)
            case .SETTLEMENT_DATE: Info("settlement.date", "MARS", true, "marriage.settlement")
            case .SETTLEMENT_PLACE: Info("settlement.place", "MARS", true)
            case .MARRIAGE_DATE: Info("marriage.date", "MARR", false)
            case .MARRIAGE_PLACE: Info("marriage.place", "MARR", false)
            case .FILING_DATE: Info("filing.date", "DIVF", true, "divorce.filed", "divorcefiled", "divorce.filing")
            case .FILING_PLACE: Info("filing.place", "DIVF", true)
            case .DIVORCE_DATE: Info("divorce.date", "DIV", false)
            case .DIVORCE_PLACE: Info("divorce.place", "DIV", false)
            case .DIVORCED: Info("divorced")
            case .ANNULMENT_DATE: Info("annulment.date", "ANUL", true, "annulled")
            case .ANNULMENT_PLACE: Info("annulment.place", "ANUL", true)
            case .CENSUS_DATE: Info("census.date", "CENS", true)
            case .CENSUS_PLACE: Info("census.place", "CENS", true)
            case .RESIDENCE_DATE: Info("residence.date", "RESI", true)
            case .RESIDENCE_PLACE: Info("residence.place", "RESI", true)
            case .EVENT_TYPE: Info("event.type", "EVEN", true)
            case .EVENT_DATE: Info("event.date", "EVEN", true, "even")
            case .EVENT_PLACE: Info("event.place", "EVEN", true)
            case .FACT_TYPE: Info("fact.type", "FACT", true)
            case .FACT: Info("fact", "FACT", true)
            case .HIDDEN: Info("hidden")
            }
        }

        public var key: String { info.key }
        /// The GEDCOM tag the field reads and writes (`ENGA`), or nil.
        public func tag() -> String? { info.tag }
        var tagValue: String? { info.tag }
        var extra: Bool { info.extra }

        /// True for the rarer events, which the form shows only when the
        /// family has them.
        public func isExtra() -> Bool { extra }

        func isDate() -> Bool { info.tag != nil && key.jEndsWith(".date") }

        func isPlace() -> Bool { info.tag != nil && key.jEndsWith(".place") }

        /// `type`, `date`, `place` or `value` (a fact's); nil for `divorced` and `hidden`.
        func part() -> String? {
            if info.tag == nil { return nil }
            if key.jEndsWith(".type") { return "type" }
            return isDate() ? "date" : isPlace() ? "place" : "value"
        }

        /// The event the field belongs to: `engagement` for `engagement.date`.
        public func noun() -> String {
            let dot = key.jIndexOf(".")
            return dot < 0 ? key : key.jSubstring(0, dot)
        }

        /// Java's `name()`.
        public var name: String { "\(self)" }
        public var description: String { key.jUpper().jReplace(".", "_") }

        /// Accepts the form key plus a few natural aliases for `FIELD=VALUE`.
        /// A rarer event also answers to its noun, its GEDCOM tag and its
        /// verb (`engagement`, `enga`, `engaged` for the date;
        /// `engagementplace`, `engaged.place` for the place).
        public static func parse(_ name: String) -> Field? {
            let n = name.jStrip().jLower().jReplace("_", ".").jReplace("-", ".")
            let alias: String
            switch n {
            case "married", "marriage", "marr", "wed", "wedding", "married.date": alias = "marriage.date"
            case "marriageplace", "married.place", "wedding.place": alias = "marriage.place"
            case "divorce", "div", "divorcedate": alias = "divorce.date"
            case "divorceplace": alias = "divorce.place"
            case "residence", "resi", "lived", "address": alias = "residence.place"
            case "hide", ".hide": alias = "hidden"
            default: alias = n
            }
            if let exact = allCases.first(where: { $0.key == alias }) { return exact }
            let base = alias.jReplaceFirst("\\.date$", "")
            let lead = allCases.first { $0.extra && $0.isDate() && $0.answersTo(base) }
            if lead != nil || !alias.jEndsWith("place") { return lead }
            let event = alias.jReplaceFirst("\\.?place$", "")
            return allCases.first { $0.extra && $0.isDate() && $0.answersTo(event) }.map { of($0.tagValue!, false) }
        }

        private func answersTo(_ name: String) -> Bool {
            noun() == name || tagValue!.jLower() == name || info.aliases.contains(name)
        }

        /// The date (or with `date` false, the place) field of `tag`.
        static func of(_ tag: String, _ date: Bool) -> Field {
            allCases.first { $0.tagValue == tag && (date ? $0.isDate() : $0.isPlace()) }!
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
        for field in Field.allCases {
            switch field {
            case .DIVORCED: v[field] = n.first("DIV") != nil ? "yes" : "no"
            case .HIDDEN: v[field] = f.hidden() ? "yes" : "no"
            default: v[field] = n.first(field.tagValue!).map { Numbered.part($0, field.part()!) } ?? ""
            }
        }
        return v
    }

    /// The family form's fields as [Numbered] sees them.
    public static let NUMBERED = Numbered.Fields<Field>(
        parse: Field.parse,
        all: Field.allCases,
        key: { $0.key },
        noun: { $0.noun() },
        part: { $0.part() },
        tag: { _, f in f.tagValue })

    // ---- the text form ----------------------------------------------------

    public static func render(_ g: Genealogy, _ f: Family, _ error: String?) -> String {
        let rec = f.node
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
            #   hidden    yes or no; yes hides the family on person pages (saved as _HIDE Y)
            #   more than one of a kind are numbered in file order: marriage.2.date
            #             is the second marriage's; add a line with the next number
            #             to add another, or empty one to remove it

            """
        sb += addable(rec) + "\n"
        var lines: [(key: String, value: String, group: Int)] = []
        for (field, value) in values(f) {
            if field.extra && rec.first(field.tagValue!) == nil { continue }
            lines.append((field.key, value, group(field)))
            for (k, v) in Numbered.after(NUMBERED, rec, field) { lines.append((k, v, group(field))) }
        }
        let width = max(16, lines.map { $0.key.jLength + 1 }.max() ?? 0)
        var previous: Int? = nil
        for l in lines {
            if let previous, previous != l.group { sb += "\n" }
            sb += ((l.key + ":").jPadRight(width) + " " + l.value).jStripTrailing() + "\n"
            previous = l.group
        }
        return sb
    }

    /// Comment lines naming the rarer events the family doesn't have yet,
    /// which can be added as new lines.
    private static func addable(_ rec: Node) -> String {
        var events: [String] = []
        for f in Field.allCases where f.extra && f.isDate() && !Typed.`is`(f.tagValue) && rec.first(f.tagValue!) == nil {
            events.append(f.noun())
        }
        var sb = ""
        if !events.isEmpty {
            sb += "#   to add an event, add NAME.date: and NAME.place: lines for any of\n"
                + Style.wrap(events, "#             ", 79) + "\n"
        }
        return sb + Typed.addable(rec)
    }

    /// Before the marriage, the marriage, its end, and where the family lived.
    private static func group(_ f: Field) -> Int {
        switch f {
        case .FILING_DATE, .FILING_PLACE, .DIVORCE_DATE, .DIVORCE_PLACE, .DIVORCED, .ANNULMENT_DATE, .ANNULMENT_PLACE,
             .HIDDEN: return 1
        case .CENSUS_DATE, .CENSUS_PLACE, .RESIDENCE_DATE, .RESIDENCE_PLACE, .EVENT_TYPE, .EVENT_DATE, .EVENT_PLACE,
             .FACT_TYPE, .FACT: return 2
        default: return 0
        }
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
            case .DIVORCED, .HIDDEN: wanted[field] = try Records.yesNo(field.key, v)
            default: wanted[field] = field.isDate() ? try Records.date(field.key, v, current[field], gedcom7) : v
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
        for tag in ["EVEN", "FACT"] {
            var parts = LinkedMap<String, String>()
            for field in Field.allCases where field.tagValue == tag && requested.containsKey(field) {
                parts[field.part()!] = wanted[field]!
            }
            if !parts.isEmpty { try Typed.check(f.node, tag, tag == "EVEN" ? "event" : "fact", parts) }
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
    /// Another `tag` where there is one already goes after the last of them,
    /// so the records of a kind stay in order.
    static func create(_ rec: Node, _ tag: String) -> Node {
        if rec.first(tag) != nil { return rec.insertAfter([tag], tag, "") }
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
        var done: Set<String> = ["MARR", "DIV"]
        for field in Field.allCases {
            guard let tag = field.tagValue, after.containsKey(field), done.insert(tag).inserted else { continue }
            if Typed.`is`(tag) {
                var changed = LinkedMap<String, String>()
                for t in Field.allCases where t.tagValue == tag && after.containsKey(t) { changed[t.part()!] = after[t]! }
                Typed.apply(rec, tag, changed, { create($0, tag) })
                continue
            }
            Records.event(rec, tag, { create($0, tag) }, after[Field.of(tag, true)], after[Field.of(tag, false)], false)
        }
        let hidden = after[.HIDDEN]
        if hidden == "no" {
            rec.all("_HIDE").forEach(rec.remove)
        } else if hidden == "yes" {
            hide(g, rec)
        }
        Records.touch(rec, g.isGedcom7())
        return g.updated(f)
    }

    /// The GEDCOM 7 schema URI that declares `_HIDE` (see the README).
    public static let HIDE_URI = "https://github.com/ghosthack/gedcom-studio#hidden-families"

    /// Marks the record `1 _HIDE Y`: an existing `_HIDE` line is set to `Y`,
    /// else a new one goes last, before a `CHAN` (which programs keep last).
    /// A GEDCOM 7 file declares the extension tag in its header.
    private static func hide(_ g: Genealogy, _ rec: Node) {
        if let existing = rec.first("_HIDE") { existing.setValue("Y") }
        else { rec.insertBefore(["CHAN"], "_HIDE", "Y") }
        if g.isGedcom7() { declareHide(g) }
    }

    /// Adds `2 TAG _HIDE <uri>` under the header's `SCHMA` (made after `GEDC`
    /// if there is none), unless `_HIDE` is declared there already. GEDCOM
    /// 5.5.1 needs no declaration for an underscore tag.
    private static func declareHide(_ g: Genealogy) {
        guard let head = g.header() else { return }
        var schma = head.first("SCHMA")
        if let s = schma, s.all("TAG").contains(where: { $0.value.jStrip().jSplit("\\s+")[0].jEquals("_HIDE") }) { return }
        if schma == nil { schma = head.insertAfter(["GEDC"], "SCHMA", "") }
        schma!.insert(Int.max, "TAG", "_HIDE " + HIDE_URI)
        g.updated(head)
    }
}
