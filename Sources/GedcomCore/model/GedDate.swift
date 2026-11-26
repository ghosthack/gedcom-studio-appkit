/// A GEDCOM date phrase, kept verbatim for display and reduced to a
/// sortable (year, month, day) for comparisons. Handles qualifiers such as
/// `ABT 1850`, `BEF 3 MAR 1900`, `BET 1800 AND 1810`, `FROM 1914 TO 1918`.
/// Unknown parts are 0.
///
/// Dates may be written in the Julian, Hebrew or French Republican calendar,
/// marked GEDCOM 5.5.1 style (`@#DJULIAN@ 4 OCT 1582`) or GEDCOM 7 style
/// (`JULIAN 4 OCT 1582`), at the start of the phrase or of each date in it
/// (`BET @#DJULIAN@ 1700 AND @#DJULIAN@ 1710`). `calendar` says which;
/// `year`, `month` and `day` are always the proleptic Gregorian equivalent,
/// so dates in different calendars sort and subtract correctly, while `raw`
/// keeps the text as written. A partial date in another calendar becomes the
/// Gregorian year (and month) holding the middle of its span: Hebrew year
/// 5785 (3 OCT 2024 to 22 SEP 2025) is 2025, French year I is 1793, and
/// `TSH 5785` is OCT 2024. A dual year (`11 FEB 1731/32`) is Old Style, so
/// Julian unless marked otherwise, and a date before 25 MAR falls in the
/// later year (22 FEB 1732). Other escapes (`@#DROMAN@`, `@#DUNKNOWN@`) are
/// read as Gregorian numbers.
public struct GedDate: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let raw: String
    public let qualifier: Qualifier
    public let calendar: Calendar
    public let year: Int
    public let month: Int
    public let day: Int

    public enum Qualifier: CaseIterable, Hashable, Sendable {
        case EXACT, ABOUT, BEFORE, AFTER, BETWEEN, PERIOD, PHRASE, NONE

        /// Java's `name()`.
        public var name: String { "\(self)" }
    }

    /// The calendars GEDCOM names, with their month abbreviations in order.
    public enum Calendar: CaseIterable, Hashable, Sendable {
        case GREGORIAN, JULIAN, HEBREW, FRENCH_R

        private var escapeName: String {
            switch self {
            case .GREGORIAN: "GREGORIAN"
            case .JULIAN: "JULIAN"
            case .HEBREW: "HEBREW"
            case .FRENCH_R: "FRENCH R"
            }
        }

        /// Java's `name()`.
        public var name: String { "\(self)" }

        /// GEDCOM 5.5.1 escape: `@#DFRENCH R@`.
        public func escape() -> String { "@#D" + escapeName + "@" }

        /// GEDCOM 7 keyword: `FRENCH_R`.
        public func keyword() -> String { name }

        /// Month abbreviations, `JAN`… or `TSH`…`ELL` or `VEND`…`COMP`.
        public func months() -> [String] {
            switch self {
            case .GREGORIAN, .JULIAN: ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
            case .HEBREW: ["TSH", "CSH", "KSL", "TVT", "SHV", "ADR", "ADS", "NSN", "IYR", "SVN", "TMZ", "AAV", "ELL"]
            case .FRENCH_R: ["VEND", "BRUM", "FRIM", "NIVO", "PLUV", "VENT", "GERM", "FLOR", "PRAI", "MESS", "THER", "FRUC", "COMP"]
            }
        }

        /// The calendar an escape's name (`JULIAN`, `FRENCH R`) or a
        /// keyword (`FRENCH_R`) stands for; Gregorian for any other.
        static func named(_ name: String) -> Calendar {
            allCases.first { $0.escapeName == name || $0.name == name } ?? .GREGORIAN
        }

        /// Epoch day of a (astronomical) year, month and day in this calendar.
        func epochDay(_ year: Int, _ month: Int, _ day: Int) -> Int {
            switch self {
            case .GREGORIAN: CalendarMath.gregorianToEpochDay(year, month, day)
            case .JULIAN: CalendarMath.julianToEpochDay(year, month, day)
            case .HEBREW: CalendarMath.hebrewToEpochDay(year, month, day)
            case .FRENCH_R: CalendarMath.frenchToEpochDay(year, month, day)
            }
        }

        /// Days in a month of an (astronomical) year; 0 if the month doesn't
        /// exist that year (Hebrew ADS in a common year).
        public func monthLength(_ year: Int, _ month: Int) -> Int {
            switch self {
            case .GREGORIAN: CalendarMath.monthLength(month, CalendarMath.gregorianLeap(year))
            case .JULIAN: CalendarMath.monthLength(month, CalendarMath.julianLeap(year))
            case .HEBREW: CalendarMath.hebrewMonthLength(year, month)
            case .FRENCH_R: CalendarMath.frenchMonthLength(year, month)
            }
        }
    }

    public init(_ raw: String, _ qualifier: Qualifier, _ calendar: Calendar, _ year: Int, _ month: Int, _ day: Int) {
        self.raw = raw
        self.qualifier = qualifier
        self.calendar = calendar
        self.year = year
        self.month = month
        self.day = day
    }

    /// A Gregorian date given as Gregorian numbers.
    public init(_ raw: String, _ qualifier: Qualifier, _ year: Int, _ month: Int, _ day: Int) {
        self.init(raw, qualifier, .GREGORIAN, year, month, day)
    }

    public static let EMPTY = GedDate("", .NONE, 0, 0, 0)

    private static let MONTHS = Calendar.GREGORIAN.months()
    private static let DATE = JRegex("(?:(\\d{1,2})\\s+)?(?:([A-Z]{3,4})\\s+)?(\\d{1,4})(/\\d{1,2})?(\\s*B\\.?C\\.?(?:E\\.?)?)?")
    /// A calendar escape or GEDCOM 7 keyword at the start of the text; group 1
    /// or 2 is its name.
    private static let CALENDAR = JRegex("^(?:@#D([^@]*)@|(GREGORIAN|JULIAN|HEBREW|FRENCH_R)(?![\\w@]))\\s*")
    private static let ANY_CALENDAR = JRegex("@#D[^@]*@\\s*|\\b(?:GREGORIAN|JULIAN|HEBREW|FRENCH_R)\\b\\s*")

    /// Year, then month, then day (Java's `CHRONOLOGICAL`).
    public static func chronological(_ a: GedDate, _ b: GedDate) -> Int {
        if a.year != b.year { return a.year < b.year ? -1 : 1 }
        if a.month != b.month { return a.month < b.month ? -1 : 1 }
        if a.day != b.day { return a.day < b.day ? -1 : 1 }
        return 0
    }

    public static func parse(_ raw: String?) -> GedDate {
        guard let raw, !raw.jIsBlank else { return EMPTY }
        return parse(raw.jStrip(), nil)
    }

    /// Parses `raw` in `calendar` (nil: none named yet) unless the text names its own.
    private static func parse(_ raw: String, _ calendarIn: Calendar?) -> GedDate {
        var calendar = calendarIn
        var s = raw.jUpper()
        // a date phrase, `(died young, age 12)`, says nothing a number in it could be trusted for
        if s.jStartsWith("(") { return GedDate(raw, .PHRASE, .GREGORIAN, 0, 0, 0) }
        if let c = CALENDAR.find(s) {
            calendar = calendarOf(c)
            s = s.jSubstring(c.end())
        }
        let first = s.jSplit("\\s+", limit: 2)[0]
        // files also write the qualifier out or dot it: `Abt. 1850`, `BETWEEN 1800 AND 1810`
        let dotted = first.jEndsWith(".")
        let q: Qualifier
        switch dotted ? first.jSubstring(0, first.jLength - 1) : first {
        case "ABT", "ABOUT", "CAL", "EST", "CIRCA", "CA": q = .ABOUT
        case "C": q = dotted ? .ABOUT : .EXACT
        case "BEF", "BEFORE": q = .BEFORE
        case "AFT", "AFTER": q = .AFTER
        case "BET", "BETWEEN": q = .BETWEEN
        case "FROM", "TO": q = .PERIOD
        case "INT": q = .PHRASE
        default: q = .EXACT
        }
        if q != .EXACT {
            s = s.jSubstring(first.jLength).jStrip()
            if let c = CALENDAR.find(s) {
                calendar = calendarOf(c)
                s = s.jSubstring(c.end())
            }
        }
        // `INT 1850 (from his age)`: the reason is not part of the date
        let paren = s.jIndexOf("(")
        if paren >= 0 { s = s.jSubstring(0, paren).jStrip() }
        let western = calendar == nil || calendar == .GREGORIAN || calendar == .JULIAN
        if western { s = westernMonths(s) }
        if calendar == nil {
            if let odd = irregular(raw, q, s) { return odd }
        } else if western {
            if let dm = DAY_MONTH_ONLY.matches(s), westernMonth(dm.group(2)!) > 0 {
                return GedDate(raw, q, calendar!, 0, westernMonth(dm.group(2)!), Int(dm.group(1)!)!)
            }
        }
        guard let m = DATE.find(s) else { return GedDate(raw, .PHRASE, calendar ?? .GREGORIAN, 0, 0, 0) }
        // a dual year (11 FEB 1731/32) is Old Style: Julian, with the year starting on 25 MAR
        let dual = m.group(4) != nil && (calendar == nil || calendar == .JULIAN)
        let cal = calendar ?? (dual ? .JULIAN : .GREGORIAN)
        var year = Int(m.group(3)!)!
        if m.group(5) != nil { year = -year } // B.C.: negative, so it sorts before A.D.
        let month = m.group(2).map { g in (cal.months().firstIndex(of: g) ?? -1) + 1 } ?? 0
        let day = m.group(1) == nil || month == 0 ? 0 : Int(m.group(1)!)!
        if dual && month > 0 && (month < 3 || month == 3 && day < 25) { year += 1 }
        if cal == .GREGORIAN || year == 0 { return GedDate(raw, q, cal, year, month, day) }
        let g = toGregorian(cal, year < 0 ? year + 1 : year, month, day)
        let gy = g.year <= 0 ? g.year - 1 : g.year
        return GedDate(raw, q, cal, gy, month == 0 ? 0 : g.month, day == 0 ? 0 : g.day)
    }

    private static let ISO_DATE = JRegex("(\\d{4})-(\\d{1,2})(?:-(\\d{1,2}))?(?!\\d)")
    private static let NUMERIC = JRegex("\\d{1,2}[./-]\\d{1,2}[./-](\\d{4})(?!\\d)")
    private static let MONTH_FIRST = JRegex("([A-Z]{3,9})\\.?\\s+(\\d{1,2})(?:ST|ND|RD|TH)?,?\\s+(\\d{3,4})(?![\\d/])")
    private static let DAY_MONTH_ONLY = JRegex("(\\d{1,2})\\s+([A-Z]{3,9})\\.?\\s*$")

    /// Dates GEDCOM doesn't allow but files contain: `1850-06-12`,
    /// `12/06/1850`, `June 12, 1850`, and `12 JUN` with no year. The
    /// standard pattern would take their leading day for the year. Nil if
    /// `s` (upper case, qualifier removed, months abbreviated) is none of these.
    private static func irregular(_ raw: String, _ q: Qualifier, _ s: String) -> GedDate? {
        if let m = ISO_DATE.lookingAt(s) {
            let month = Int(m.group(2)!)!
            if month < 1 || month > 12 { return GedDate(raw, q, Int(m.group(1)!)!, 0, 0) }
            let day = m.group(3).map { Int($0)! } ?? 0
            return GedDate(raw, q, Int(m.group(1)!)!, month, day > 31 ? 0 : day)
        }
        if let m = NUMERIC.lookingAt(s) {
            // day and month order differs by country, so only the year is trusted
            return GedDate(raw, q, Int(m.group(1)!)!, 0, 0)
        }
        if let m = MONTH_FIRST.lookingAt(s), westernMonth(m.group(1)!) > 0 {
            return GedDate(raw, q, Int(m.group(3)!)!, westernMonth(m.group(1)!), Int(m.group(2)!)!)
        }
        if let m = DAY_MONTH_ONLY.matches(s), westernMonth(m.group(2)!) > 0 {
            return GedDate(raw, q, 0, westernMonth(m.group(2)!), Int(m.group(1)!)!)
        }
        return nil
    }

    private static func westernMonth(_ word: String) -> Int { month(word, .GREGORIAN) }

    private static let MONTH_WORD = JRegex("\\b([A-Z]{3,9})\\b\\.?,?")

    /// Month names as files write them (`MARCH`, `Sept.`, `FEB.`) put in
    /// GEDCOM's three letters, so the standard pattern reads them whatever
    /// surrounds them: a calendar, a dual year, B.C.
    private static func westernMonths(_ s: String) -> String {
        MONTH_WORD.replaceAll(s) { r in
            let month = westernMonth(r.group(1)!)
            return month > 0 ? MONTHS[month - 1] : r.group()!
        }
    }

    private static func calendarOf(_ m: JRegex.Match) -> Calendar {
        Calendar.named(m.group(1) != nil ? m.group(1)!.jStrip() : m.group(2)!)
    }

    /// The Gregorian day for a full date; for a partial one, the middle day of
    /// the month or year it names.
    private static func toGregorian(_ c: Calendar, _ year: Int, _ monthIn: Int, _ day: Int) -> (year: Int, month: Int, day: Int) {
        var month = monthIn
        if c == .HEBREW && month == 7 && !CalendarMath.hebrewLeap(year) { month = 6 }
        let first: Int, last: Int
        if day > 0 {
            first = c.epochDay(year, month, day)
            last = first
        } else if month > 0 {
            first = c.epochDay(year, month, 1)
            last = first + c.monthLength(year, month) - 1
        } else {
            first = c.epochDay(year, 1, 1)
            last = c.epochDay(year + 1, 1, 1) - 1
        }
        return CalendarMath.civil(CalendarMath.floorDiv(first + last, 2))
    }

    /// The two dates of `BET … AND …` or `FROM … TO …`, each parsed on its own
    /// (a calendar named at the start applies to both); empty for any other date.
    public func ends() -> [GedDate] {
        if qualifier != .BETWEEN && qualifier != .PERIOD { return [] }
        var s = raw.jUpper()
        var calendar: Calendar? = nil
        if let c = GedDate.CALENDAR.find(s) {
            calendar = GedDate.calendarOf(c)
            s = s.jSubstring(c.end())
        }
        let parts = s.jReplaceFirst("^(?:BET(?:WEEN)?\\.?|FROM)\\s+", "").jSplit("\\s+(?:AND|TO)\\s+")
        if parts.count != 2 { return [] }
        return [GedDate.parse(parts[0].jStrip(), calendar), GedDate.parse(parts[1].jStrip(), calendar)]
    }

    /// The text with calendar escapes and keywords taken out, for display:
    /// `@#DJULIAN@ 4 OCT 1582` → `4 OCT 1582`.
    public static func withoutCalendars(_ text: String) -> String {
        ANY_CALENDAR.replaceAll(text, literal: "").jStrip()
    }

    private static let MONTH_NAMES = ["JANUARY", "FEBRUARY", "MARCH", "APRIL", "MAY", "JUNE",
                                      "JULY", "AUGUST", "SEPTEMBER", "OCTOBER", "NOVEMBER", "DECEMBER"]
    private static let MONTH_DAYS = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
    private static let SIMPLE = JRegex("(?:(\\d{1,2})\\s+)?(?:(\\p{L}+)\\.?\\s+)?(\\d{1,4})(/\\d{2})?(\\s*B\\.?C\\.?(?:E\\.?)?)?")
    private static let ISO = JRegex("(\\d{4})-(\\d{1,2})(?:-(\\d{1,2}))?")
    private static let CALENDAR_MARK = JRegex("^(@#D[A-Z ]+@|GREGORIAN|JULIAN|HEBREW|FRENCH_R)(?: (.*))?$")
    public static let EXAMPLES = "12 JUN 1850, JUN 1850, 1850, ABT 1850, BEF 1900, AFT 1900, "
        + "BET 1800 AND 1810, FROM 1914 TO 1918, @#DJULIAN@ 1 MAR 1700, HEBREW 1 TSH 5785, or (free text)"

    /// A calendar as the user wrote it (`@#DJULIAN@`, `JULIAN`, or not at all).
    private struct Mark {
        let text: String
        let calendar: Calendar
        static let NONE = Mark(text: "", calendar: .GREGORIAN)

        static func of(_ text: String) -> Mark {
            Mark(text: text, calendar: Calendar.named(text.jStartsWith("@#D") ? text.jSubstring(3, text.jLength - 1) : text))
        }

        func prefix() -> String { text.isEmpty ? "" : text + " " }
    }

    /// Validates user input and returns it in canonical GEDCOM form:
    /// `12 june 1850` → `12 JUN 1850`, `1850-06-12` → `12 JUN 1850`,
    /// `circa 1850` → `ABT 1850`. Text in parentheses is kept as a date
    /// phrase. Empty input returns `""`.
    ///
    /// A calendar, as an escape (`@#DHEBREW@`) or keyword (`HEBREW`), is kept
    /// as written and moved after the qualifier onto each date, where GEDCOM
    /// puts it: `@#DJULIAN@ bet 1700 and 1710` → `BET @#DJULIAN@ 1700 AND
    /// @#DJULIAN@ 1710`. Days are checked against that calendar's months.
    ///
    /// Throws [IllegalArgumentException] if the text is not a GEDCOM date.
    public static func normalize(_ input: String) throws -> String {
        let s = input.jStrip().jReplaceAll("\\s+", " ")
        if s.isEmpty { return "" }
        if s.jStartsWith("(") && s.jEndsWith(")") { return s }
        let out = try canonical(s, input)
        let ends = parse(out).ends()
        if ends.count == 2 && inOrder(ends[1], ends[0]) && !inOrder(ends[0], ends[1]) {
            throw IllegalArgumentException("'" + input.jStrip() + "': the first date is after the second")
        }
        return out
    }

    private static let ESCAPE_NAMES = JRegex("@#D(GREGORIAN|JULIAN|HEBREW|FRENCH R)@")
    private static let KEYWORDS = JRegex("(?<![#\\w])(GREGORIAN|JULIAN|HEBREW|FRENCH_R)(?![\\w@])")

    /// As [normalize(_:)], in the forms the file's GEDCOM version has.
    /// GEDCOM 7 names calendars by keyword (`JULIAN`) and writes `BCE`;
    /// 5.5.1 uses escapes (`@#DJULIAN@`) and `B.C.`. GEDCOM 7 has no
    /// parenthesised date phrase (it keeps one in a `PHRASE` line under an
    /// empty `DATE`), no `INT` and no dual year (`1731/32`), so those are
    /// refused rather than written wrongly.
    public static func normalize(_ input: String, _ gedcom7: Bool) throws -> String {
        let out = try normalize(input)
        if out.jStartsWith("(") {
            if gedcom7 {
                throw IllegalArgumentException("'" + input.jStrip() + "': a GEDCOM 7 file keeps a date phrase"
                    + " in a PHRASE line, which edit can't write; give a date, or add the phrase to the file directly")
            }
            return out
        }
        let paren = out.jIndexOf("(")
        if gedcom7 && out.jStartsWith("INT ") {
            throw IllegalArgumentException("'" + input.jStrip() + "': GEDCOM 7 has no INT; write "
                + out.jSubstring(4, paren).jStrip() + ", or EST or CAL before it for a worked-out date")
        }
        var date = paren < 0 ? out : out.jSubstring(0, paren)
        if gedcom7 && date.jMatches(".*\\d/\\d.*") {
            throw IllegalArgumentException("'" + input.jStrip() + "': GEDCOM 7 has no dual year; write the date"
                + " with one year and its calendar, e.g. JULIAN 11 FEB 1731")
        }
        let rest = paren < 0 ? "" : out.jSubstring(paren)
        if gedcom7 {
            date = ESCAPE_NAMES.replaceAll(date) { Calendar.named($0.group(1)!).keyword() }
            date = date.jReplace(" B.C.", " BCE")
        } else {
            date = KEYWORDS.replaceAll(date) { Calendar.named($0.group(1)!).escape() }
        }
        return date + rest
    }

    /// True unless `a` is certainly after `b`, comparing only the parts both give.
    private static func inOrder(_ a: GedDate, _ b: GedDate) -> Bool {
        if !a.hasYear() || !b.hasYear() || a.year != b.year { return !a.hasYear() || !b.hasYear() || a.year < b.year }
        if a.month == 0 || b.month == 0 || a.month != b.month { return a.month == 0 || b.month == 0 || a.month < b.month }
        return a.day == 0 || b.day == 0 || a.day <= b.day
    }

    private static let BETWEEN_FORM = JRegex("^(?:BET|BETWEEN) (.+?) AND (.+)$")
    private static let FROM_FORM = JRegex("^FROM (.+?)(?: TO (.+))?$")
    private static let TO_FORM = JRegex("^TO (.+)$")
    private static let INT_FORM = JRegex("^INT (.+?) ?(\\(.*\\))$")
    private static let QUALIFIED = JRegex("^(ABT|ABOUT|CIRCA|CA|C(?=\\.)|CAL|EST|BEF|BEFORE|AFT|AFTER)\\.? (.+)$")

    private static func canonical(_ sIn: String, _ input: String) throws -> String {
        var s = sIn
        var mark = Mark.NONE
        if let cal = CALENDAR_MARK.matches(s.jUpper()) {
            mark = Mark.of(cal.group(1)!)
            s = s.jSubstring(cal.end(1)).jStrip()
        }
        let u = s.jUpper()
        if let m = BETWEEN_FORM.matches(u) {
            return "BET " + (try side(m.group(1)!, input, mark)) + " AND " + (try side(m.group(2)!, input, mark))
        }
        if let m = FROM_FORM.matches(u) {
            return "FROM " + (try side(m.group(1)!, input, mark)) + (m.group(2) == nil ? "" : " TO " + (try side(m.group(2)!, input, mark)))
        }
        if let m = TO_FORM.matches(u) {
            return "TO " + (try side(m.group(1)!, input, mark))
        }
        if let m = INT_FORM.matches(u) {
            return "INT " + (try side(m.group(1)!, input, mark)) + " " + s.jSubstring(s.jIndexOf("("))
        }
        if u == "INT" || u.jStartsWith("INT ") {
            throw IllegalArgumentException("'" + input.jStrip() + "': INT takes a date and the reason in parentheses: INT 1850 (from his age)")
        }
        if let m = QUALIFIED.matches(u) {
            let q: String
            switch m.group(1)! {
            case "ABOUT", "CIRCA", "CA", "C": q = "ABT"
            case "BEFORE": q = "BEF"
            case "AFTER": q = "AFT"
            default: q = m.group(1)!
            }
            return q + " " + (try side(m.group(2)!, input, mark))
        }
        return try side(u, input, mark)
    }

    /// One date, with its own calendar if it names one, else `inherited`.
    private static func side(_ uIn: String, _ input: String, _ inherited: Mark) throws -> String {
        var u = uIn
        var mark = inherited
        if let m = CALENDAR_MARK.matches(u) {
            mark = Mark.of(m.group(1)!)
            u = m.group(2) ?? ""
        }
        return mark.prefix() + (try simple(u, input, mark.calendar))
    }

    private static func simple(_ u: String, _ input: String, _ calendar: Calendar) throws -> String {
        let western = calendar == .GREGORIAN || calendar == .JULIAN
        if let iso = ISO.matches(u), western {
            let day = iso.group(3).map { $0 + " " } ?? ""
            return try simple(day + (try monthAbbrev(Int(iso.group(2)!)!, input)) + " " + iso.group(1)!, input, calendar)
        }
        guard let m = SIMPLE.matches(u.jReplace(",", "")) else {
            throw IllegalArgumentException("'" + input.jStrip() + "' is not a GEDCOM date; use " + EXAMPLES)
        }
        // a one- or two-digit year is too likely a slip ("85") unless marked B.C.;
        // French Republican years are small, though (year VIII is 8)
        if m.group(3)!.jLength < 3 && m.group(5) == nil && calendar != .FRENCH_R {
            throw IllegalArgumentException("'" + input.jStrip() + "': write the year in full (1985, not 85); for a B.C. year add BC")
        }
        if !western && (m.group(4) != nil || m.group(5) != nil) {
            throw IllegalArgumentException("'" + input.jStrip() + "': only Gregorian and Julian dates can have a dual year or B.C.")
        }
        let year = Int(m.group(3)!)!
        if year == 0 { throw IllegalArgumentException("'" + input.jStrip() + "': there is no year 0") }
        if let g4 = m.group(4), Int(g4.jSubstring(1))! != (year + 1) % 100 {
            throw IllegalArgumentException("'" + input.jStrip() + "': a dual year names two years in a row ("
                + String(year) + "/" + JFormat.zeroPad((year + 1) % 100, 2) + ")")
        }
        var sb = ""
        if let g2 = m.group(2) {
            let month = month(g2, calendar)
            if month == 0 { throw IllegalArgumentException(notAMonth(g2, calendar)) }
            let name = calendar.months()[month - 1]
            let days = western ? MONTH_DAYS[month - 1] : calendar.monthLength(year, month)
            if days == 0 { throw IllegalArgumentException(name + " (Adar II) is only in leap years, and " + String(year) + " is not one") }
            if let g1 = m.group(1) {
                let day = Int(g1)!
                if day < 1 || day > days {
                    throw IllegalArgumentException("day " + String(day) + " is out of range for " + name + (western ? "" : " " + String(year)))
                }
                if western && month == 2 && day == 29 && m.group(5) == nil {
                    try checkLeap(m.group(3)!, m.group(4), calendar == .JULIAN)
                }
                sb += String(day) + " "
            }
            sb += name + " "
        } else if m.group(1) != nil {
            throw IllegalArgumentException("'" + input.jStrip() + "' has a day but no month")
        }
        sb += m.group(3)!
        if let g4 = m.group(4) { sb += g4 }
        if m.group(5) != nil { sb += " B.C." }
        return sb
    }

    /// 29 FEB needs a leap year. A dual year (`1699/00`) is Old Style, so
    /// Julian, and its date falls in the later year. Julian years are leap
    /// every 4 years; Gregorian ones skip centuries not divisible by 400.
    private static func checkLeap(_ yearText: String, _ dual: String?, _ julianIn: Bool) throws {
        let year = Int(yearText)! + (dual == nil ? 0 : 1)
        let julian = julianIn || dual != nil
        if year % 4 == 0 && (julian || year % 100 != 0 || year % 400 == 0) { return }
        let hint = year % 4 == 0
            ? " (if this is a Julian (Old Style) date, write it as @#DJULIAN@ 29 FEB " + yearText + ")"
            : ""
        throw IllegalArgumentException("29 FEB " + yearText + " is not a date: " + String(year) + " was not a leap year" + hint)
    }

    private static func monthAbbrev(_ month: Int, _ input: String) throws -> String {
        if month < 1 || month > 12 {
            throw IllegalArgumentException("'" + input.jStrip() + "': month " + String(month) + " is out of range")
        }
        return MONTHS[month - 1]
    }

    /// 1–12 for `JUN`, `JUNE`, `SEPT`...; 1–13 for Hebrew `TSH`… or French
    /// `VEND`, `VENDÉMIAIRE`…; 0 if not a month of `calendar`.
    private static func month(_ word: String, _ calendar: Calendar) -> Int {
        if word.jLength < 3 { return 0 }
        let months = calendar == .GREGORIAN || calendar == .JULIAN ? MONTH_NAMES : calendar.months()
        for i in 0..<months.count {
            let name = months[i]
            let match: Bool
            switch calendar {
            case .GREGORIAN, .JULIAN: match = name.jStartsWith(word)
            case .HEBREW: match = name.jEquals(word)
            case .FRENCH_R: match = word.jStartsWith(name)
            }
            if match { return i + 1 }
        }
        return 0
    }

    /// Error for an unknown month, pointing to the calendar it belongs to.
    private static func notAMonth(_ word: String, _ calendar: Calendar) -> String {
        for other in [Calendar.HEBREW, .FRENCH_R] where other != calendar && month(word, other) > 0 {
            return "'" + word + "' is a " + (other == .HEBREW ? "Hebrew" : "French Republican")
                + " month: start the date with " + other.escape() + " (or " + other.keyword() + ")"
        }
        let months = calendar.months()
        return "'" + word + "' is not a month (" + months[0] + ", " + months[1] + ", ...)"
    }

    public func isEmpty() -> Bool { raw.isEmpty }
    public func hasYear() -> Bool { year != 0 }

    /// The year for arithmetic: B.C. years shifted by one, since there was no
    /// year 0 (1 B.C. → 0, 44 B.C. → -43), so differences across the era are right.
    public func astronomicalYear() -> Int { year < 0 ? year + 1 : year }

    /// `1850`, or `44 BC` for a B.C. year.
    public func yearText() -> String { year < 0 ? String(-year) + " BC" : String(year) }

    /// Compact form for tables: `1850`, `~1850`, `<1900`, `>1900`.
    public func shortForm() -> String {
        if !hasYear() { return raw.isEmpty ? "" : "?" }
        let prefix: String
        switch qualifier {
        case .ABOUT, .BETWEEN, .PHRASE: prefix = "~"
        case .BEFORE: prefix = "<"
        case .AFTER: prefix = ">"
        default: prefix = ""
        }
        return prefix + yearText()
    }

    /// Java's `compareTo`: chronological.
    public func compareTo(_ o: GedDate) -> Int { GedDate.chronological(self, o) }

    public static func < (a: GedDate, b: GedDate) -> Bool { chronological(a, b) < 0 }

    public static func == (a: GedDate, b: GedDate) -> Bool {
        a.raw.jEquals(b.raw) && a.qualifier == b.qualifier && a.calendar == b.calendar
            && a.year == b.year && a.month == b.month && a.day == b.day
    }

    public func hash(into h: inout Hasher) {
        h.combine(Array(raw.utf16)); h.combine(qualifier); h.combine(calendar); h.combine(year); h.combine(month); h.combine(day)
    }

    public var description: String { raw }
}
