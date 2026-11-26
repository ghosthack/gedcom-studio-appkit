/// The bookkeeping behind an edit form: the values it started from (`seen`,
/// as the API calls them), which fields the user changed, and how to carry on
/// after a conflict without losing anyone's work.
///
/// A save sends only the fields the user changed, each with the value the form
/// showed, so the daemon can refuse it (`409`) if someone else changed one of
/// them meanwhile. After a conflict, [rebase] moves the form onto the latest
/// values: fields the user left alone take the new values, fields the user
/// changed keep the user's input, and both kinds are reported so the form can
/// point them out. The next save is then checked against the latest values.
public final class EditSession {

    /// What to send: `set` and `seen` for the `edit` call.
    public struct Request: Equatable {
        public var set: OrderedStrings
        public var seen: OrderedStrings
        public var isEmpty: Bool { self.set.isEmpty }
    }

    /// The form after a conflict: its new `values`, the fields someone else
    /// changed, and among those the ones the user changed differently too.
    public struct Rebase: Equatable {
        public var values: OrderedStrings
        public var changedElsewhere: [String]
        public var clashes: [String]
    }

    private var seenValues: OrderedStrings

    public init(_ seen: OrderedStrings) { seenValues = seen }

    public var seen: OrderedStrings { seenValues }

    private static func norm(_ s: String?) -> String { s?.stripped ?? "" }

    /// The fields whose value in `values` differs from what the form started with.
    public func changes(_ values: OrderedStrings) -> OrderedStrings {
        var out = OrderedStrings()
        for (k, v) in values where EditSession.norm(v) != EditSession.norm(seenValues[k]) {
            out[k] = EditSession.norm(v)
        }
        return out
    }

    public func request(_ values: OrderedStrings) -> Request {
        let set = changes(values)
        var seenSubset = OrderedStrings()
        for k in set.keys { seenSubset[k] = EditSession.norm(seenValues[k]) }
        return Request(set: set, seen: seenSubset)
    }

    /// Moves the form onto `latest` (the values the daemon has now), keeping
    /// the user's own changes. From here on, saves are checked against `latest`.
    public func rebase(_ values: OrderedStrings, _ latest: OrderedStrings) -> Rebase {
        var keys: [String] = []
        for k in values.keys + latest.keys where !keys.contains(k) { keys.append(k) }
        var next = OrderedStrings()
        var elsewhere: [String] = []
        var clashes: [String] = []
        for k in keys {
            let old = EditSession.norm(seenValues[k])
            let mine = values.containsKey(k) ? EditSession.norm(values[k]) : old
            let theirs = latest.containsKey(k) ? EditSession.norm(latest[k]) : old
            let userChanged = mine != old
            let otherChanged = theirs != old
            if otherChanged { elsewhere.append(k) }
            if userChanged && otherChanged && mine != theirs { clashes.append(k) }
            next[k] = userChanged ? mine : theirs
        }
        seenValues = latest
        return Rebase(values: next, changedElsewhere: elsewhere, clashes: clashes)
    }

    /// The field a refusal is about, if its message starts with a field key
    /// (`birth.date: 'sometime' is not a GEDCOM date…`).
    public static func fieldOf(_ message: String?, _ keys: Set<String>) -> String? {
        guard let message, let colon = message.firstIndex(of: ":"), colon != message.startIndex else { return nil }
        let k = String(message[..<colon]).stripped
        return keys.contains(k) ? k : nil
    }
}
