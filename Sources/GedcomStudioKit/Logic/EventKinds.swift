import Foundation

/// The events and facts a person or a family can have, as the edit forms
/// offer them ("Add event…"), with the labels the daemon gives them (the
/// person page's "Graduated", "Residence"). See `events` in docs/api.md.
public enum EventKinds {

    /// A menu group: its title and its tags, in menu order.
    public struct Group: Equatable {
        public let title: String
        public let tags: [String]
    }

    static let labelPairs: [(String, String)] = [
        ("BIRT", "Born"), ("CHR", "Christened"), ("BAPM", "Baptised"), ("DEAT", "Died"), ("BURI", "Buried"),
        ("CREM", "Cremated"), ("ADOP", "Adopted"), ("BARM", "Bar mitzvah"), ("BASM", "Bas mitzvah"),
        ("CONF", "Confirmed"), ("FCOM", "First communion"), ("ORDN", "Ordained"), ("NATU", "Naturalised"),
        ("EMIG", "Emigrated"), ("IMMI", "Immigrated"), ("CENS", "Census"), ("PROB", "Probate"), ("WILL", "Will"),
        ("GRAD", "Graduated"), ("RETI", "Retired"), ("RESI", "Residence"), ("OCCU", "Occupation"),
        ("EDUC", "Education"), ("RELI", "Religion"), ("TITL", "Title"), ("NATI", "Nationality"),
        ("DSCR", "Description"), ("PROP", "Property"), ("NCHI", "Children"), ("NMR", "Marriages"),
        ("MARR", "Married"), ("DIV", "Divorced"), ("ENGA", "Engaged"), ("MARB", "Banns"),
        ("MARC", "Marriage contract"), ("MARL", "Marriage licence"), ("MARS", "Marriage settlement"),
        ("ANUL", "Annulled"), ("DIVF", "Divorce filed"), ("EVEN", "Event"), ("FACT", "Fact"),
    ]
    static let labels: [String: String] = Dictionary(uniqueKeysWithValues: labelPairs)

    /// Facts whose text is the point (`1 OCCU Sailor`): the form edits their value.
    public static let attributes: Set<String> = ["OCCU", "EDUC", "RELI", "TITL", "NATI", "DSCR", "PROP", "NCHI", "NMR", "FACT"]

    /// Tags that need a `TYPE` ("First communion"): the daemon refuses them without one.
    public static let needType: Set<String> = ["EVEN", "FACT"]

    public static let person: [Group] = [
        Group(title: "Life", tags: ["BIRT", "BAPM", "CHR", "DEAT", "BURI", "CREM"]),
        Group(title: "Events", tags: ["ADOP", "CONF", "FCOM", "BARM", "BASM", "GRAD", "ORDN", "EMIG", "IMMI", "NATU",
                                      "CENS", "RESI", "RETI", "WILL", "PROB", "EVEN"]),
        Group(title: "Facts", tags: ["OCCU", "EDUC", "RELI", "TITL", "NATI", "DSCR", "PROP", "NCHI", "NMR", "FACT"]),
    ]

    public static let family: [Group] = [
        Group(title: "Marriage", tags: ["ENGA", "MARB", "MARC", "MARL", "MARS", "MARR"]),
        Group(title: "Separation", tags: ["DIVF", "DIV", "ANUL"]),
        Group(title: "Other", tags: ["RESI", "CENS", "EVEN", "FACT"]),
    ]

    public static func label(_ tag: String) -> String { labels[tag] ?? tag }

    /// The menu entry for a tag: "Other event…" for the generic ones, which ask for a type.
    public static func menuLabel(_ tag: String) -> String {
        switch tag {
        case "EVEN": return "Other event…"
        case "FACT": return "Other fact…"
        default: return label(tag)
        }
    }

    public static func attribute(_ tag: String) -> Bool { attributes.contains(tag) }

    /// A placeholder for an attribute's value: "Occupation", "Fact".
    public static func valueHint(_ tag: String) -> String {
        switch tag {
        case "NCHI": return "Number of children"
        case "NMR": return "Number of marriages"
        case "FACT": return "Value"
        default: return label(tag)
        }
    }

    /// What the daemon's change names mean to people: `RESI:1.date` →
    /// "residence date", `+EVEN.type` → "event added", `-RESI:2` → "residence
    /// removed", `NOTE:0` → "note", `NAME:1.given` → "other name", a record's
    /// `-1 AUTH` → "AUTH line removed".
    private static let recordLine = try! NSRegularExpression(pattern: "^([+-]?)(?:[0-9.]+ )?([A-Z_][A-Z0-9_]*)$")

    public static func describeChange(_ field: String) -> String {
        if field == "nicknames" || field == "text" { return field }
        let added = field.hasPrefix("+")
        let removed = field.hasPrefix("-")
        let f = added || removed ? String(field.dropFirst()) : field
        let tag = f.replacingOccurrences(of: "[:.].*$", with: "", options: .regularExpression)
        let part = f.firstIndex(of: ".").map { String(f[f.index(after: $0)...]) } ?? ""
        let what: String?
        switch tag {
        case "NOTE": what = "note"
        case "NAME": what = "other name"
        default: what = labels[tag].map { $0.lowercased() }
        }
        guard let what else {
            // a record's line: `0 TITL`, `-1 AUTH`, `+2 PUBL`
            let ns = field as NSString
            guard let m = recordLine.firstMatch(in: field, range: NSRange(location: 0, length: ns.length)) else { return field }
            let t = ns.substring(with: m.range(at: 2))
            switch ns.substring(with: m.range(at: 1)) {
            case "+": return t + " line added"
            case "-": return t + " line removed"
            default: return t + " line"
            }
        }
        if added { return what + " added" }
        if removed { return what + " removed" }
        if tag == "NAME" || tag == "NOTE" || part.isEmpty { return what }
        return what + " " + part
    }
}
