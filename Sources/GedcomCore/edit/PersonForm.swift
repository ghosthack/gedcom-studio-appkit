/// The editable view of a person: a flat `field: value` form that can be
/// rendered for a text editor, parsed back, diffed, and applied to the
/// person's GEDCOM nodes. Only fields whose value actually changed are
/// written, so untouched lines keep their original formatting.
///
/// The rarer events and attributes (census, emigration, religion…) are
/// "extra" fields: the form shows them only when the record has them, and
/// lists the others in a comment so they can be added as new lines.
public enum PersonForm {

    public enum Field: CaseIterable, Hashable, Sendable, CustomStringConvertible {
        case GIVEN, SURNAME, SUFFIX, SEX
        case BIRTH_DATE, BIRTH_PLACE
        /// `BAPM`, or the record's `CHR` when it has no `BAPM`.
        case BAPTISM_DATE, BAPTISM_PLACE
        /// A `CHR` kept apart from a `BAPM`.
        case CHRISTENING_DATE, CHRISTENING_PLACE
        case ADOPTION_DATE, ADOPTION_PLACE
        case CONFIRMATION_DATE, CONFIRMATION_PLACE
        case COMMUNION_DATE, COMMUNION_PLACE
        case BARMITZVAH_DATE, BARMITZVAH_PLACE
        case BASMITZVAH_DATE, BASMITZVAH_PLACE
        case GRADUATION_DATE, GRADUATION_PLACE
        case ORDINATION_DATE, ORDINATION_PLACE
        case EMIGRATION_DATE, EMIGRATION_PLACE
        case IMMIGRATION_DATE, IMMIGRATION_PLACE
        case NATURALISATION_DATE, NATURALISATION_PLACE
        case CENSUS_DATE, CENSUS_PLACE
        case RETIREMENT_DATE, RETIREMENT_PLACE
        case WILL_DATE, WILL_PLACE
        case PROBATE_DATE, PROBATE_PLACE
        /// Any other event, which names itself in a `TYPE` ([Typed]).
        case EVENT_TYPE, EVENT_DATE, EVENT_PLACE
        case DEATH_DATE, DEATH_PLACE
        case BURIAL_DATE, BURIAL_PLACE
        case CREMATION_DATE, CREMATION_PLACE
        case DECEASED
        case OCCUPATION, EDUCATION, RELIGION, TITLE, NATIONALITY
        /// Any other fact, which names itself in a `TYPE` ([Typed]).
        case FACT_TYPE, FACT
        case RESIDENCE_DATE, RESIDENCE_PLACE

        /// What a tagged field holds: an event's date or place, or an
        /// attribute's value (`1 OCCU Sailor`); a generic event's or fact's
        /// type. Name, sex and deceased are `OTHER`.
        enum Part { case TYPE, DATE, PLACE, VALUE, OTHER }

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
            case .GIVEN: Info("given")
            case .SURNAME: Info("surname")
            case .SUFFIX: Info("suffix")
            case .SEX: Info("sex")
            case .BIRTH_DATE: Info("birth.date", "BIRT", false)
            case .BIRTH_PLACE: Info("birth.place", "BIRT", false)
            case .BAPTISM_DATE: Info("baptism.date", "BAPM", false)
            case .BAPTISM_PLACE: Info("baptism.place", "BAPM", false)
            case .CHRISTENING_DATE: Info("christening.date", "CHR", true)
            case .CHRISTENING_PLACE: Info("christening.place", "CHR", true)
            case .ADOPTION_DATE: Info("adoption.date", "ADOP", true, "adopted")
            case .ADOPTION_PLACE: Info("adoption.place", "ADOP", true)
            case .CONFIRMATION_DATE: Info("confirmation.date", "CONF", true, "confirmed")
            case .CONFIRMATION_PLACE: Info("confirmation.place", "CONF", true)
            case .COMMUNION_DATE: Info("communion.date", "FCOM", true, "first.communion", "firstcommunion")
            case .COMMUNION_PLACE: Info("communion.place", "FCOM", true)
            case .BARMITZVAH_DATE: Info("barmitzvah.date", "BARM", true, "bar.mitzvah")
            case .BARMITZVAH_PLACE: Info("barmitzvah.place", "BARM", true)
            case .BASMITZVAH_DATE: Info("basmitzvah.date", "BASM", true, "bas.mitzvah", "batmitzvah", "bat.mitzvah")
            case .BASMITZVAH_PLACE: Info("basmitzvah.place", "BASM", true)
            case .GRADUATION_DATE: Info("graduation.date", "GRAD", true, "graduated")
            case .GRADUATION_PLACE: Info("graduation.place", "GRAD", true)
            case .ORDINATION_DATE: Info("ordination.date", "ORDN", true, "ordained")
            case .ORDINATION_PLACE: Info("ordination.place", "ORDN", true)
            case .EMIGRATION_DATE: Info("emigration.date", "EMIG", true, "emigrated")
            case .EMIGRATION_PLACE: Info("emigration.place", "EMIG", true)
            case .IMMIGRATION_DATE: Info("immigration.date", "IMMI", true, "immigrated")
            case .IMMIGRATION_PLACE: Info("immigration.place", "IMMI", true)
            case .NATURALISATION_DATE: Info("naturalisation.date", "NATU", true, "naturalised", "naturalized", "naturalization")
            case .NATURALISATION_PLACE: Info("naturalisation.place", "NATU", true)
            case .CENSUS_DATE: Info("census.date", "CENS", true)
            case .CENSUS_PLACE: Info("census.place", "CENS", true)
            case .RETIREMENT_DATE: Info("retirement.date", "RETI", true, "retired")
            case .RETIREMENT_PLACE: Info("retirement.place", "RETI", true)
            case .WILL_DATE: Info("will.date", "WILL", true, "testament")
            case .WILL_PLACE: Info("will.place", "WILL", true)
            case .PROBATE_DATE: Info("probate.date", "PROB", true, "probated")
            case .PROBATE_PLACE: Info("probate.place", "PROB", true)
            case .EVENT_TYPE: Info("event.type", "EVEN", true)
            case .EVENT_DATE: Info("event.date", "EVEN", true, "even")
            case .EVENT_PLACE: Info("event.place", "EVEN", true)
            case .DEATH_DATE: Info("death.date", "DEAT", false)
            case .DEATH_PLACE: Info("death.place", "DEAT", false)
            case .BURIAL_DATE: Info("burial.date", "BURI", false)
            case .BURIAL_PLACE: Info("burial.place", "BURI", false)
            case .CREMATION_DATE: Info("cremation.date", "CREM", true, "cremated")
            case .CREMATION_PLACE: Info("cremation.place", "CREM", true)
            case .DECEASED: Info("deceased")
            case .OCCUPATION: Info("occupation", "OCCU", false)
            case .EDUCATION: Info("education", "EDUC", true, "schooling")
            case .RELIGION: Info("religion", "RELI", true, "faith")
            case .TITLE: Info("title", "TITL", true)
            case .NATIONALITY: Info("nationality", "NATI", true, "citizenship")
            case .FACT_TYPE: Info("fact.type", "FACT", true)
            case .FACT: Info("fact", "FACT", true)
            case .RESIDENCE_DATE: Info("residence.date", "RESI", false)
            case .RESIDENCE_PLACE: Info("residence.place", "RESI", false)
            }
        }

        public var key: String { info.key }
        /// The GEDCOM tag the field reads and writes (`GRAD`), or nil for the name and sex.
        public func tag() -> String? { info.tag }
        var tagValue: String? { info.tag }
        var extra: Bool { info.extra }

        var part: Part {
            let i = info
            if i.tag == nil { return .OTHER }
            return i.key.jEndsWith(".type") ? .TYPE : i.key.jEndsWith(".date") ? .DATE
                : i.key.jEndsWith(".place") ? .PLACE : .VALUE
        }

        /// Java's `name()`.
        public var name: String { description }
        public var description: String { "\(caseName)" }
        private var caseName: String {
            // `GIVEN`, `BIRTH_DATE`…: the key upper-cased with `.` → `_`
            switch self {
            case .GIVEN: "GIVEN"
            case .SURNAME: "SURNAME"
            case .SUFFIX: "SUFFIX"
            case .SEX: "SEX"
            case .DECEASED: "DECEASED"
            default: key.jUpper().jReplace(".", "_")
            }
        }

        /// True for the rarer events and attributes, which the form shows
        /// only when the record has them.
        public func isExtra() -> Bool { extra }

        /// True for an attribute with a value (`occupation`, `religion`),
        /// false for an event's date or place.
        public func isAttribute() -> Bool { part == .VALUE }

        /// The event or attribute the field belongs to: `census` for
        /// `census.date`, `religion` for `religion`.
        public func noun() -> String {
            let dot = key.jIndexOf(".")
            return dot < 0 ? key : key.jSubstring(0, dot)
        }

        /// Accepts the form key plus a few natural aliases for `FIELD=VALUE`.
        /// An extra event also answers to its noun, its GEDCOM tag and its
        /// verb (`census`, `emig`, `emigrated` for the date; `censusplace`,
        /// `emigrated.place` for the place).
        public static func parse(_ name: String) -> Field? {
            let n = name.jStrip().jLower().jReplace("_", ".").jReplace("-", ".")
            let alias: String
            switch n {
            case "given.name", "first", "firstname", "first.name", "forename": alias = "given"
            case "last", "lastname", "last.name", "family.name": alias = "surname"
            case "gender": alias = "sex"
            case "born", "birth", "birthdate", "dob": alias = "birth.date"
            case "birthplace", "pob": alias = "birth.place"
            case "died", "death", "deathdate", "dod": alias = "death.date"
            case "deathplace", "pod": alias = "death.place"
            case "baptism", "baptised", "baptized", "christened", "christening", "bapm", "chr": alias = "baptism.date"
            case "baptismplace", "christeningplace", "christened.place": alias = "baptism.place"
            case "burial", "buried", "buri": alias = "burial.date"
            case "burialplace", "buried.place": alias = "burial.place"
            case "occu", "job", "profession": alias = "occupation"
            case "residence", "resi", "lived", "address": alias = "residence.place"
            case "dead": alias = "deceased"
            default: alias = n
            }
            if let exact = allCases.first(where: { $0.key == alias }) { return exact }
            let base = alias.jReplaceFirst("\\.date$", "")
            let lead = allCases.first { $0.extra && $0.part != .PLACE && $0.part != .TYPE && $0.answersTo(base) }
            if lead != nil || !alias.jEndsWith("place") { return lead }
            let event = alias.jReplaceFirst("\\.?place$", "")
            return allCases.first { $0.extra && $0.part == .DATE && $0.answersTo(event) }.map { of($0.tagValue!, .PLACE) }
        }

        private func answersTo(_ name: String) -> Bool {
            noun() == name || tagValue!.jLower() == name || info.aliases.contains(name)
        }

        /// The field for `tag`'s `part`, such as `CENSUS_PLACE` for `CENS`.
        static func of(_ tag: String, _ part: Part) -> Field {
            allCases.first { $0.tagValue == tag && $0.part == part }!
        }
    }

    public struct Change: Equatable, Sendable, CustomStringConvertible {
        public let field: Field
        public let before: String
        public let after: String
        public init(_ field: Field, _ before: String, _ after: String) {
            self.field = field
            self.before = before
            self.after = after
        }
        public var description: String { "Change[field=\(field), before=\(before), after=\(after)]" }
    }

    /// Current values of every field, in form order.
    public static func values(_ p: Person) -> LinkedMap<Field, String> {
        var v = LinkedMap<Field, String>()
        for f in Field.allCases { v[f] = value(p, f) }
        return v
    }

    private static func value(_ p: Person, _ f: Field) -> String {
        switch f {
        case .GIVEN: return p.name.given
        case .SURNAME: return p.name.surname
        case .SUFFIX: return p.name.suffix
        case .SEX: return p.sex == .UNKNOWN ? "U" : p.sex.code
        case .DECEASED: return p.isDeceased() ? "yes" : "no"
        default:
            guard let ev = recorded(p.node, f) else { return "" }
            return Numbered.part(ev, NUMBERED.part(f)!)
        }
    }

    /// The node a tagged field edits: the first one with its tag.
    private static func recorded(_ rec: Node, _ f: Field) -> Node? {
        switch f.tagValue! {
        case "BAPM": return rec.first(baptismTag(rec))
        case "CHR": return christeningIsBaptism(rec) ? nil : rec.first("CHR")
        default: return rec.first(f.tagValue!)
        }
    }

    /// The tag the field's records have on `rec`: the baptism's may be
    /// `CHR`; nil for the christening fields where the only `CHR` is the
    /// baptism, and for fields with no tag.
    static func recordedTag(_ rec: Node, _ f: Field) -> String? {
        guard let tag = f.tagValue else { return nil }
        switch tag {
        case "BAPM": return baptismTag(rec)
        case "CHR": return christeningIsBaptism(rec) ? nil : "CHR"
        default: return tag
        }
    }

    /// The person form's fields as [Numbered] sees them.
    public static let NUMBERED = Numbered.Fields<Field>(
        parse: Field.parse,
        all: Field.allCases,
        key: { $0.key },
        noun: { $0.noun() },
        part: { f in
            switch f.part {
            case .TYPE: return "type"
            case .DATE: return "date"
            case .PLACE: return "place"
            case .VALUE: return "value"
            case .OTHER: return nil
            }
        },
        tag: recordedTag,
        untagged: { _, f, key, n in
            key + ": this record's christening (CHR) is its baptism; use baptism." + String(n)
                + (f.part == .PLACE ? ".place" : ".date")
        })

    /// Baptism is `BAPM`; a file that records christenings (`CHR`) and no
    /// baptism keeps using `CHR`.
    private static func baptismTag(_ rec: Node) -> String {
        christeningIsBaptism(rec) ? "CHR" : "BAPM"
    }

    /// A `CHR` with no `BAPM` is edited as the baptism, so the christening
    /// fields only reach a `CHR` kept apart from a `BAPM`.
    private static func christeningIsBaptism(_ rec: Node) -> Bool {
        rec.first("BAPM") == nil && rec.first("CHR") != nil
    }

    // ---- the text form ----------------------------------------------------

    public static func render(_ p: Person, _ error: String?) -> String {
        let rec = p.node
        var sb = ""
        sb += Records.errorBanner(error)
        sb += "# Editing " + p.key() + "  " + p.name.display() + "\n"
        sb += """
            #
            # Change values after the colon; leave a value empty to remove it.
            # Save and quit to apply. Quit without saving (or :cq in vi) to cancel.
            #
            #   sex       M, F or U
            #   dates     12 JUN 1850 · JUN 1850 · 1850 · ABT 1850 · BEF 1900 · AFT 1900
            #             BET 1800 AND 1810 · FROM 1914 TO 1918 · (free text)
            #             1850-06-12 and "12 june 1850" are converted for you
            #   deceased  yes or no; a death, burial or cremation implies yes
            #   more than one of a kind are numbered in file order: residence.2.place
            #             is the second residence; add a line with the next number
            #             to add another, or empty one to remove it

            """
        sb += addable(rec) + "\n"
        // each kind's numbered fields follow its first one's: birth.date, birth.place, birth.2.date…
        var lines: [(key: String, value: String, group: Int)] = []
        for (f, value) in values(p) where shown(rec, f) {
            lines.append((f.key, value, group(f)))
            for (k, v) in Numbered.after(NUMBERED, rec, f) { lines.append((k, v, group(f))) }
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


    /// The rarer fields appear only when the record has them.
    private static func shown(_ rec: Node, _ f: Field) -> Bool {
        !f.extra || recorded(rec, f) != nil
    }

    /// Comment lines naming the rarer events and attributes the record
    /// doesn't have yet, which can be added as new lines.
    private static func addable(_ rec: Node) -> String {
        var events: [String] = []
        var attributes: [String] = []
        for f in Field.allCases {
            if !f.extra || f.part == .PLACE || Typed.`is`(f.tagValue) || shown(rec, f) { continue }
            if f == .CHRISTENING_DATE && christeningIsBaptism(rec) { continue } // it's the baptism here
            if f.isAttribute() { attributes.append(f.noun()) } else { events.append(f.noun()) }
        }
        var sb = ""
        if !events.isEmpty {
            sb += "#   to add an event, add NAME.date: and NAME.place: lines for any of\n"
                + Style.wrap(events, "#             ", 79) + "\n"
        }
        if !attributes.isEmpty {
            sb += "#   to add a fact, add a NAME: line for any of\n"
                + Style.wrap(attributes, "#             ", 79) + "\n"
        }
        sb += Typed.addable(rec)
        return sb
    }

    private static func group(_ f: Field) -> Int {
        switch f {
        case .GIVEN, .SURNAME, .SUFFIX, .SEX: return 0
        case .BIRTH_DATE, .BIRTH_PLACE, .BAPTISM_DATE, .BAPTISM_PLACE, .CHRISTENING_DATE, .CHRISTENING_PLACE,
             .ADOPTION_DATE, .ADOPTION_PLACE: return 1
        case .DEATH_DATE, .DEATH_PLACE, .BURIAL_DATE, .BURIAL_PLACE, .CREMATION_DATE, .CREMATION_PLACE, .DECEASED: return 3
        case .OCCUPATION, .EDUCATION, .RELIGION, .TITLE, .NATIONALITY, .FACT_TYPE, .FACT, .RESIDENCE_DATE, .RESIDENCE_PLACE:
            return 4
        default: return 2 // the events of a life
        }
    }

    /// Parses the edited form. Fields left out of the text are unchanged.
    ///
    /// Throws [IllegalArgumentException] on unknown or repeated fields.
    public static func parse(_ text: String) throws -> LinkedMap<Field, String> {
        try Records.parseForm(text, Field.parse, { $0.key })
    }

    /// The changes an edited form asks for. Only lines whose value differs
    /// from the person's current one count as requests: the form always
    /// lists every field, so an untouched `deceased: no` must not veto a
    /// death date typed next to it.
    /// Dates are written in the file's GEDCOM version (`gedcom7`, else 5.5.1).
    public static func diffForm(_ p: Person, _ text: String, _ gedcom7: Bool) throws -> [Change] {
        var requested = try parse(text)
        let current = values(p)
        requested.removeAll { k, v in Records.clean(v).jEquals(current[k]!) }
        return try diff(p, requested, gedcom7)
    }

    /// As [diffForm(_:_:_:)], for a form that showed `seen` (from [values]) and
    /// may have been out for a while: the person may have changed meanwhile.
    ///
    /// Throws [Conflict] if a field the form changes was changed meanwhile.
    public static func diffForm(_ now: Person, _ seen: LinkedMap<Field, String>, _ text: String, _ gedcom7: Bool) throws -> [Change] {
        try diff(now, seen, try parse(text), gedcom7)
    }

    /// As [diff(_:_:_:)], for requests made against `seen`
    /// (see [Records.againstSeen]).
    ///
    /// Throws [Conflict] if a requested field was changed meanwhile.
    public static func diff(_ now: Person, _ seen: LinkedMap<Field, String>, _ requested: LinkedMap<Field, String>, _ gedcom7: Bool) throws -> [Change] {
        try diff(now, try Records.againstSeen(values(now), seen, requested, { $0.key }), gedcom7)
    }

    // ---- validation, diff, apply ------------------------------------------

    private static let DEATH_FACTS: [Field] = [.DEATH_DATE, .DEATH_PLACE, .BURIAL_DATE, .BURIAL_PLACE, .CREMATION_DATE, .CREMATION_PLACE]

    /// Validates and normalises `requested` against the person's current
    /// values; returns only real changes, in form order. Dates are written
    /// for a GEDCOM 5.5.1 file.
    ///
    /// Throws [IllegalArgumentException] with a user-facing message.
    public static func diff(_ p: Person, _ requested: LinkedMap<Field, String>) throws -> [Change] {
        try diff(p, requested, false)
    }

    /// As [diff(_:_:)], writing dates in the file's GEDCOM version (`gedcom7`, else 5.5.1).
    public static func diff(_ p: Person, _ requestedIn: LinkedMap<Field, String>, _ gedcom7: Bool) throws -> [Change] {
        let n = p.node
        let requested = try christeningAsBaptism(n, requestedIn)
        let current = values(p)
        var wanted = current
        for (k, v) in requested { wanted[k] = try normalize(k, v, current[k]!, gedcom7) }

        let hasDeathFacts = DEATH_FACTS.contains { !wanted[$0]!.isEmpty }
        if hasDeathFacts && requested.containsKey(.DECEASED) && wanted[.DECEASED]! == "no" {
            throw IllegalArgumentException("deceased is 'no' but a death, burial or cremation date or place is given")
        }
        if hasDeathFacts { wanted[.DECEASED] = "yes" }
        if wanted[.DECEASED]! == "no" && current[.DECEASED]! == "yes" {
            if ["BURI", "CREM"].compactMap({ n.first($0) }).contains(where: { Records.hasDetails($0) }) {
                throw IllegalArgumentException("can't mark as living: there is a burial or cremation record with details; edit the file directly")
            }
            if let deat = n.first("DEAT"), Records.hasDetails(deat) {
                throw IllegalArgumentException("can't mark as living: the death record has sources or notes; edit the file directly")
            }
        }

        for f in Field.allCases {
            if f.isAttribute() && !Typed.`is`(f.tagValue) && wanted[f]!.isEmpty && !current[f]!.isEmpty && !n.first(f.tagValue!)!.children().isEmpty {
                throw IllegalArgumentException("can't remove the " + f.key + ": it has a date, place, sources or notes; edit the file directly")
            }
        }

        for tag in ["EVEN", "FACT"] {
            var parts = LinkedMap<String, String>()
            for f in Field.allCases where f.tagValue == tag && requested.containsKey(f) {
                parts[NUMBERED.part(f)!] = wanted[f]!
            }
            if !parts.isEmpty { try Typed.check(n, tag, tag == "EVEN" ? "event" : "fact", parts) }
        }

        var changes: [Change] = []
        for f in Field.allCases where !wanted[f]!.jEquals(current[f]!) {
            changes.append(Change(f, current[f]!, wanted[f]!))
        }
        return changes
    }

    /// Where the record's only `CHR` is shown as its baptism, christening
    /// fields edit that baptism.
    private static func christeningAsBaptism(_ rec: Node, _ requested: LinkedMap<Field, String>) throws -> LinkedMap<Field, String> {
        if !christeningIsBaptism(rec) { return requested }
        var out = requested
        try moveTo(&out, .CHRISTENING_DATE, .BAPTISM_DATE)
        try moveTo(&out, .CHRISTENING_PLACE, .BAPTISM_PLACE)
        return out
    }

    private static func moveTo(_ fields: inout LinkedMap<Field, String>, _ from: Field, _ to: Field) throws {
        guard let v = fields.removeValue(forKey: from) else { return }
        if let other = fields.putIfAbsent(to, v), !Records.clean(other).jEquals(Records.clean(v)) {
            throw IllegalArgumentException(from.key + ": this record's christening (CHR) is its baptism; change "
                + to.key + " instead")
        }
    }

    private static func normalize(_ f: Field, _ value: String, _ current: String, _ gedcom7: Bool) throws -> String {
        let v = Records.clean(value)
        switch f {
        case .GIVEN, .SURNAME, .SUFFIX:
            if v.jContains("/") { throw IllegalArgumentException(f.key + " can't contain '/'") }
            return v
        case .SEX:
            switch v.jUpper() {
            case "M", "MALE": return "M"
            case "F", "FEMALE": return "F"
            case "U", "?", "", "UNKNOWN": return "U"
            default: throw IllegalArgumentException("sex must be M, F or U, not '" + v + "'")
            }
        case .DECEASED: return try Records.yesNo(f.key, v)
        default: return f.part == .DATE ? try Records.date(f.key, v, current, gedcom7) : v
        }
    }

    /// Tags written by their own code in [apply]; the other tagged
    /// fields are written generically.
    private static let SPECIAL_TAGS: Set<String> = ["BIRT", "BAPM", "DEAT", "BURI", "CREM"]

    /// Writes `changes` into the person's GEDCOM record and returns the
    /// re-indexed person.
    @discardableResult
    public static func apply(_ g: Genealogy, _ p: Person, _ changes: [Change]) -> Person {
        let rec = p.node
        var after = LinkedMap<Field, String>()
        for c in changes { after[c.field] = c.after }

        if after.containsKey(.GIVEN) || after.containsKey(.SURNAME) || after.containsKey(.SUFFIX) {
            let given = after[.GIVEN] ?? p.name.given
            let surname = after[.SURNAME] ?? p.name.surname
            let suffix = after[.SUFFIX] ?? p.name.suffix
            // no surname and no suffix: plain text, not `John //`
            let value = surname.isEmpty && suffix.isEmpty ? given : (given + " /" + surname + "/ " + suffix).jStrip()
            let name = rec.first("NAME") ?? rec.insert(0, "NAME", "")
            name.setValue(value)
            // keep the optional name pieces consistent with the NAME line
            syncPiece(name, "GIVN", given, after.containsKey(.GIVEN))
            syncPiece(name, "SURN", surname, after.containsKey(.SURNAME))
            syncPiece(name, "NSFX", suffix, after.containsKey(.SUFFIX))
        }
        if let v = after[.SEX] {
            if let s = rec.first("SEX") { s.setValue(v) } else { rec.insertAfter(["NAME"], "SEX", v) }
        }
        if after.containsKey(.BIRTH_DATE) || after.containsKey(.BIRTH_PLACE) {
            Records.event(rec, "BIRT", { $0.insertAfter(["NAME", "SEX"], "BIRT", "") },
                          after[.BIRTH_DATE], after[.BIRTH_PLACE], false)
        }
        if after.containsKey(.BAPTISM_DATE) || after.containsKey(.BAPTISM_PLACE) {
            let tag = baptismTag(rec)
            Records.event(rec, tag, { $0.insertAfter(["NAME", "SEX", "BIRT"], tag, "") },
                          after[.BAPTISM_DATE], after[.BAPTISM_PLACE], false)
        }
        let dead = after[.DECEASED]
        if dead == "no" {
            // only bare flags or bare dates and places get this far
            for tag in ["DEAT", "BURI", "CREM"] { if let n = rec.first(tag) { rec.remove(n) } }
        } else {
            if after.containsKey(.DEATH_DATE) || after.containsKey(.DEATH_PLACE) || dead == "yes" {
                // after the life events, before links, notes and the change date
                Records.event(rec, "DEAT", { $0.insertBefore(TRAILING_TAGS, "DEAT", "") },
                              after[.DEATH_DATE], after[.DEATH_PLACE], true)
            }
            if after.containsKey(.BURIAL_DATE) || after.containsKey(.BURIAL_PLACE) {
                Records.event(rec, "BURI", { create($0, "BURI", "") }, after[.BURIAL_DATE], after[.BURIAL_PLACE], false)
            }
            if after.containsKey(.CREMATION_DATE) || after.containsKey(.CREMATION_PLACE) {
                Records.event(rec, "CREM", { create($0, "CREM", "") }, after[.CREMATION_DATE], after[.CREMATION_PLACE], false)
            }
        }
        var done = SPECIAL_TAGS
        for f in Field.allCases {
            guard let tag = f.tagValue, after.containsKey(f), done.insert(tag).inserted else { continue }
            if Typed.`is`(tag) {
                var changed = LinkedMap<String, String>()
                for t in Field.allCases where t.tagValue == tag && after.containsKey(t) { changed[NUMBERED.part(t)!] = after[t]! }
                Typed.apply(rec, tag, changed, { create($0, tag, "") })
            } else if f.isAttribute() {
                attribute(rec, tag, after[f]!)
            } else {
                Records.event(rec, tag, { create($0, tag, "") }, after[Field.of(tag, .DATE)],
                              after[Field.of(tag, .PLACE)], false)
            }
        }
        Records.touch(rec, g.isGedcom7())
        return g.updated(p)
    }

    /// Sets the value of the first `tag` attribute, creating it if needed
    /// and removing it when emptied (diff refuses that if it has details).
    private static func attribute(_ rec: Node, _ tag: String, _ value: String) {
        let node = rec.first(tag)
        if value.isEmpty {
            if let node { rec.remove(node) }
        } else if let node {
            node.setValue(value)
        } else {
            create(rec, tag, value)
        }
    }

    static let TRAILING_TAGS = ["FAMC", "FAMS", "ASSO", "ALIA", "NOTE", "SNOTE", "SOUR",
                                "OBJE", "REFN", "RIN", "EXID", "CHAN", "_UID"]

    /// Where the events of a life go: before death and the trailing tags.
    private static let BEFORE_DEATH = ["DEAT", "BURI", "CREM", "PROB"] + TRAILING_TAGS

    /// Inserts a new `tag` line where genealogy programs put it: early-life
    /// events after the baptism, burial, cremation and probate after the
    /// death, attributes before the trailing tags, other events before the
    /// death.
    /// Another `tag` where there is one already goes after the last of them,
    /// so the records of a kind stay in order.
    @discardableResult
    static func create(_ rec: Node, _ tag: String, _ value: String) -> Node {
        if rec.first(tag) != nil { return rec.insertAfter([tag], tag, value) }
        switch tag {
        case "CHR", "ADOP": return rec.insertAfter(["NAME", "SEX", "BIRT", "BAPM", "CHR"], tag, value)
        case "BURI": return afterOrTrailing(rec, ["DEAT"], tag, value)
        case "CREM": return afterOrTrailing(rec, ["DEAT", "BURI"], tag, value)
        case "PROB": return afterOrTrailing(rec, ["DEAT", "BURI", "CREM"], tag, value)
        case "OCCU", "EDUC", "RELI", "TITL", "NATI", "FACT", "RESI": return rec.insertBefore(TRAILING_TAGS, tag, value)
        default: return rec.insertBefore(BEFORE_DEATH, tag, value)
        }
    }

    private static func afterOrTrailing(_ rec: Node, _ after: [String], _ tag: String, _ value: String) -> Node {
        after.contains { rec.first($0) != nil }
            ? rec.insertAfter(after, tag, value)
            : rec.insertBefore(TRAILING_TAGS, tag, value)
    }

    private static func syncPiece(_ name: Node, _ tag: String, _ value: String, _ changed: Bool) {
        if !changed { return }
        if let piece = name.first(tag) {
            if value.isEmpty { name.remove(piece) } else { piece.setValue(value) }
        }
    }
}
