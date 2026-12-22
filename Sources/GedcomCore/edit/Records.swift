import Foundation

/// Helpers shared by the person and family forms: reading the `field:
/// value` text, normalising values, and writing events into records.
public enum Records {

    /// Parses an edited form. Fields left out of the text are unchanged.
    ///
    /// Throws [IllegalArgumentException] on unknown or repeated fields.
    public static func parseForm<F: Hashable>(_ text: String, _ field: (String) -> F?, _ key: (F) -> String) throws -> LinkedMap<F, String> {
        var out = LinkedMap<F, String>()
        var lineNo = 0
        for line in text.jSplit("\r?\n") {
            lineNo += 1
            let t = line.jStrip()
            if t.isEmpty || t.jStartsWith("#") { continue }
            let colon = t.jIndexOf(":")
            if colon < 0 { throw IllegalArgumentException("line " + String(lineNo) + ": expected 'field: value', got '" + t + "'") }
            let name = t.jSubstring(0, colon).jStrip()
            guard let f = field(name) else {
                throw IllegalArgumentException("line " + String(lineNo) + ": unknown field '" + name + "'")
            }
            if out.put(f, t.jSubstring(colon + 1).jStrip()) != nil {
                throw IllegalArgumentException("'" + key(f) + "' appears twice")
            }
        }
        return out
    }

    /// The `# ERROR:` banner that tops a reopened form.
    static func errorBanner(_ error: String?) -> String {
        guard let error else { return "" }
        return "# ERROR: " + error.jReplace("\n", "\n#        ") + "\n#\n"
    }

    private static let BANNER = JRegex("\\A# ERROR: [^\\n]*\\n(?:#        [^\\n]*\\n)*#\\n")

    /// The form as the user left it, to open again with `error` on top
    /// (in place of an earlier error), so nothing they typed is lost.
    public static func reopened(_ edited: String, _ error: String?) -> String {
        errorBanner(error) + BANNER.replaceFirst(edited, literal: "")
    }

    static func clean(_ value: String) -> String {
        value.jStrip().jReplaceAll("\\s+", " ")
    }

    /// A date, normalised for the file's GEDCOM version; text equal to `current` is kept as it is, even
    /// if the file's form is unusual.
    static func date(_ key: String, _ v: String, _ current: String?, _ gedcom7: Bool) throws -> String {
        if let current, v.jEquals(current) { return current }
        do {
            return try GedDate.normalize(v, gedcom7)
        } catch let e as IllegalArgumentException {
            throw IllegalArgumentException(key + ": " + e.message)
        }
    }

    static func yesNo(_ key: String, _ v: String) throws -> String {
        switch v.jLower() {
        case "yes", "y", "true", "1": return "yes"
        case "no", "n", "false", "0", "": return "no"
        default: throw IllegalArgumentException(key + " must be yes or no, not '" + v + "'")
        }
    }

    /// True if the event carries more than a date and place (sources,
    /// notes, …), so removing it would lose information.
    static func hasDetails(_ event: Node) -> Bool {
        event.children().contains { !["DATE", "PLAC"].contains($0.tag) }
    }

    private static let MONTHS = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]

    /// Updates the record's existing `CHAN` date/time, as genealogy
    /// programs do. A record without one is left without one. GEDCOM 7 can
    /// say a time is UTC (a `Z` after it), so there the stamp is UTC and
    /// the same wherever the file is edited; 5.5.1 has no such mark, and
    /// its times are local, as the programs that write it mean them.
    static func touch(_ rec: Node, _ gedcom7: Bool) {
        guard let chan = rec.first("CHAN") else { return }
        var cal = Foundation.Calendar(identifier: .gregorian)
        cal.timeZone = gedcom7 ? TimeZone(identifier: "UTC")! : TimeZone.current
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date())
        let date = chan.first("DATE") ?? chan.insert(0, "DATE", "")
        date.setValue(String(c.day!) + " " + MONTHS[c.month! - 1] + " " + JFormat.zeroPad(c.year!, 4))
        if let time = date.first("TIME") {
            time.setValue(JFormat.zeroPad(c.hour!, 2) + ":" + JFormat.zeroPad(c.minute!, 2) + ":" + JFormat.zeroPad(c.second!, 2)
                + (gedcom7 ? "Z" : ""))
        }
    }

    /// Sets DATE/PLAC under an event (nil = leave as is), creating the
    /// event if needed and removing it once it carries nothing at all.
    /// With `keepAsFlag`, an event with no date or place is kept as `TAG Y`
    /// (GEDCOM's "this happened, details unknown").
    static func event(_ rec: Node, _ tag: String, _ create: (Node) -> Node, _ date: String?, _ place: String?, _ keepAsFlag: Bool) {
        let ev = rec.first(tag) ?? create(rec)
        if let date { setOrRemove(ev, "DATE", date, 0) }
        if let place { setOrRemove(ev, "PLAC", place, ev.first("DATE") != nil ? 1 : 0) }
        let hasFacts = ev.first("DATE") != nil || ev.first("PLAC") != nil
        if keepAsFlag {
            ev.setValue(hasFacts ? "" : "Y")
        } else if ev.children().isEmpty && ev.value.isEmpty {
            rec.remove(ev)
        }
    }

    private static func setOrRemove(_ ev: Node, _ tag: String, _ value: String, _ index: Int) {
        let existing = ev.first(tag)
        if value.isEmpty {
            if let existing { ev.remove(existing) }
        } else if let existing {
            existing.setValue(value)
        } else {
            ev.insert(index, tag, value)
        }
    }

    /// The requests in `requested` that change something, checked against
    /// what the editor was shown (`seen`) and what the record says `now`.
    /// A field typed back as it was shown is no request. A field changed
    /// elsewhere since it was shown is a [Conflict], unless it now already
    /// says what was asked. A field missing from `seen` is not checked.
    ///
    /// Throws [Conflict] naming every field changed meanwhile.
    public static func againstSeen<F: Hashable>(_ now: LinkedMap<F, String>, _ seen: LinkedMap<F, String>,
                                                _ requested: LinkedMap<F, String>, _ key: (F) -> String) throws -> LinkedMap<F, String> {
        var out = LinkedMap<F, String>()
        var stale: [String] = []
        for (f, value) in requested {
            let was = seen[f]
            let wanted = clean(value)
            if let was, wanted.jEquals(was) { continue }
            let current = now[f] ?? ""
            if let was, !current.jEquals(was) && !current.jEquals(wanted) {
                stale.append(key(f) + " is now " + shown(current) + " (was " + shown(was) + ")")
            }
            out.put(f, value)
        }
        if !stale.isEmpty {
            throw Conflict("changed elsewhere meanwhile: " + stale.joined(separator: "; ") + "; nothing was applied")
        }
        return out
    }

    private static func shown(_ v: String) -> String { v.isEmpty ? "empty" : "'" + v + "'" }
}
