/// Where the main area is: one page of the open file. Navigation history is a
/// list of these, so each is a small value.
public enum Place: Equatable, Hashable {
    /// No file chosen: the open and recent files.
    case welcome
    case personPage(String)
    case ancestors(String, depth: Int)
    case descendants(String, depth: Int)
    case familyPage(String)
    /// The families, notes, sources or media of the file.
    case recordList(String)
    case recordPage(String)
    case warnings

    /// The person a place is about, if any: the toolbar's edit and add-relative
    /// buttons and the person/ancestors/descendants switch act on them.
    public var personKey: String? {
        switch self {
        case .personPage(let k), .ancestors(let k, _), .descendants(let k, _): return k
        default: return nil
        }
    }

    public var title: String {
        switch self {
        case .welcome: return "Welcome"
        case .personPage(let k): return "Person " + k
        case .ancestors(let k, _): return "Ancestors of " + k
        case .descendants(let k, _): return "Descendants of " + k
        case .familyPage(let k): return "Family " + k
        case .recordList(let kind): return Kinds.plural(kind)
        case .recordPage(let k): return "Record " + k
        case .warnings: return "Warnings"
        }
    }

    /// Display names for the record kinds the API uses.
    public enum Kinds {
        public static func plural(_ kind: String) -> String {
            switch kind {
            case "families": return "Families"
            case "notes": return "Notes"
            case "sources": return "Sources"
            case "media": return "Media"
            default: return kind
            }
        }

        public static func singular(_ kind: String) -> String {
            switch kind {
            case "families", "family": return "Family"
            case "notes": return "Note"
            case "sources": return "Source"
            case "media": return "Media"
            case "person": return "Person"
            default: return kind
            }
        }
    }
}
