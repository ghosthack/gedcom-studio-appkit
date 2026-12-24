/// A dated/placed fact on a person or family (birth, marriage, residence...).
public struct Event: Equatable, @unchecked Sendable {
    public let tag: String
    public let type: String
    public let date: GedDate
    public let place: String
    public let detail: String
    public let node: Node

    public init(_ tag: String, _ type: String, _ date: GedDate, _ place: String, _ detail: String, _ node: Node) {
        self.tag = tag
        self.type = type
        self.date = date
        self.place = place
        self.detail = detail
        self.node = node
    }

    private static let LABELS: [String: String] = [
        "BIRT": "Born", "CHR": "Christened", "BAPM": "Baptised",
        "DEAT": "Died", "BURI": "Buried", "CREM": "Cremated",
        "ADOP": "Adopted", "BARM": "Bar mitzvah", "BASM": "Bas mitzvah",
        "CONF": "Confirmed", "FCOM": "First communion", "ORDN": "Ordained",
        "NATU": "Naturalised", "EMIG": "Emigrated", "IMMI": "Immigrated",
        "CENS": "Census", "PROB": "Probate", "WILL": "Will",
        "GRAD": "Graduated", "RETI": "Retired", "RESI": "Residence",
        "OCCU": "Occupation", "EDUC": "Education", "RELI": "Religion",
        "TITL": "Title", "NATI": "Nationality", "DSCR": "Description",
        "PROP": "Property", "NCHI": "Children", "NMR": "Marriages",
        "MARR": "Married", "DIV": "Divorced", "ENGA": "Engaged",
        "MARB": "Banns", "MARC": "Marriage contract", "MARL": "Marriage licence",
        "MARS": "Marriage settlement", "ANUL": "Annulled", "DIVF": "Divorce filed",
        "EVEN": "Event", "FACT": "Fact",
    ]

    /// Tags that are facts/events when they appear at level 1 of INDI or FAM.
    public static func isEventTag(_ tag: String) -> Bool { LABELS[tag] != nil }

    static func of(_ n: Node) -> Event {
        let addr = n.first("ADDR").map { joinAddress($0) } ?? ""
        var place = n.text("PLAC")
        if place.isEmpty { place = addr }
        return Event(n.tag, n.text("TYPE"), GedDate.parse(n.text("DATE")), place, n.value, n)
    }

    private static func joinAddress(_ addr: Node) -> String {
        var sb = addr.value.jReplace("\n", " ")
        for t in ["CITY", "STAE", "CTRY"] {
            let v = addr.text(t)
            if !v.isEmpty && !sb.jContains(v) { sb += (sb.isEmpty ? "" : ", ") + v }
        }
        return sb
    }

    public func label() -> String { Event.LABELS[tag] ?? tag }

    public func isEmpty() -> Bool { date.isEmpty() && place.isEmpty && detail.isEmpty && type.isEmpty }

    /// Events in date order, as `show`, the web app and the desktop app list
    /// them. Files list them in any order (often grouped by kind: all
    /// residences, then the rest).
    ///
    /// - A less precise date ties with a more precise one it could be: `1979`
    ///   keeps its place in the file next to `14 MAR 1979`.
    /// - An undated event stays after the event before it in the file; an
    ///   undated birth stays first.
    /// - On the same date, death comes after everything else, and burial or
    ///   cremation after death: an occupation or residence recorded in a death
    ///   act is his life up to then, not after it.
    ///
    /// Each dated event carries the undated ones after it; the runs are then
    /// insertion-sorted, which is stable and needs no total order.
    public static func chronological(_ events: [Event]) -> [Event] {
        var runs: [[Event]] = []
        for e in events {
            let dated = e.date.hasYear()
            if runs.isEmpty || dated || e.tag == "BIRT" { runs.append([]) }
            runs[runs.count - 1].append(e)
        }
        var sorted: [[Event]] = []
        for run in runs {
            var at = sorted.count
            let d = run[0].date
            if !d.hasYear() && run[0].tag == "BIRT" {
                at = 0
            } else if d.hasYear() {
                while at > 0 && before(run[0], sorted[at - 1][0]) { at -= 1 }
            }
            sorted.insert(run, at: at)
        }
        return sorted.flatMap { $0 }
    }

    /// Whether dated `e` goes before `prev`: `prev` is surely later, or the
    /// two tie and `prev` ends a life that `e` doesn't end as late.
    private static func before(_ e: Event, _ prev: Event) -> Bool {
        let p = prev.date
        if after(p, e.date) { return true }
        return p.hasYear() && !after(e.date, p) && ending(prev.tag) > ending(e.tag)
    }

    /// 1 for death, 2 for burial or cremation, 0 for the rest of a life.
    private static func ending(_ tag: String) -> Int {
        switch tag {
        case "DEAT": return 1
        case "BURI", "CREM": return 2
        default: return 0
        }
    }

    /// Whether `a` is surely later than `b`; an undated `a` (a leading run) never is.
    private static func after(_ a: GedDate, _ b: GedDate) -> Bool {
        if !a.hasYear() { return false }
        if a.astronomicalYear() != b.astronomicalYear() { return a.astronomicalYear() > b.astronomicalYear() }
        if a.month == 0 || b.month == 0 || a.month == b.month {
            return a.month != 0 && a.month == b.month && a.day != 0 && b.day != 0 && a.day > b.day
        }
        return a.month > b.month
    }

    public static func == (a: Event, b: Event) -> Bool {
        a.tag == b.tag && a.type.jEquals(b.type) && a.date == b.date && a.place.jEquals(b.place)
            && a.detail.jEquals(b.detail) && a.node === b.node
    }
}
