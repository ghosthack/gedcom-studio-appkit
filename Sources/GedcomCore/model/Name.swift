/// A personal name. GEDCOM marks the surname with slashes: `John /Doe/ Jr.`
public struct Name: Hashable, Sendable {
    public let given: String
    public let surname: String
    public let suffix: String

    public init(_ given: String, _ surname: String, _ suffix: String) {
        self.given = given
        self.surname = surname
        self.suffix = suffix
    }

    public static let EMPTY = Name("", "", "")

    public static func of(_ n: Node) -> Name {
        let v = n.value.jStrip()
        let a = v.jIndexOf("/")
        let b = a < 0 ? -1 : v.jIndexOf("/", from: a + 1)
        var given: String, surname: String, suffix: String
        if a >= 0 && b > a {
            given = v.jSubstring(0, a).jStrip()
            surname = v.jSubstring(a + 1, b).jStrip()
            // a second surname in its own slashes (`/García/ /López/`) reads on as text
            suffix = v.jSubstring(b + 1).jReplace("/", " ").jStrip().jReplaceAll("\\s+", " ")
        } else if a >= 0 {
            // the closing slash is missing: `John /Doe`
            given = v.jSubstring(0, a).jStrip()
            surname = v.jSubstring(a + 1).jStrip()
            suffix = ""
        } else {
            given = v
            surname = ""
            suffix = ""
        }
        if given.isEmpty { given = n.text("GIVN") }
        if surname.isEmpty { surname = n.text("SURN") }
        if suffix.isEmpty { suffix = n.text("NSFX") }
        return Name(given, surname, suffix)
    }

    public func full() -> String {
        var sb = given
        if !surname.isEmpty { sb += (sb.isEmpty ? "" : " ") + surname }
        if !suffix.isEmpty { sb += (sb.isEmpty ? "" : " ") + suffix }
        return sb
    }

    public func display() -> String {
        let f = full()
        return f.isEmpty ? "(unnamed)" : f
    }

    // Hashable/equality exact, as Java's record equals
    public static func == (a: Name, b: Name) -> Bool {
        a.given.jEquals(b.given) && a.surname.jEquals(b.surname) && a.suffix.jEquals(b.suffix)
    }

    public func hash(into h: inout Hasher) {
        h.combine(Array(given.utf16)); h.combine(Array(surname.utf16)); h.combine(Array(suffix.utf16))
    }
}
