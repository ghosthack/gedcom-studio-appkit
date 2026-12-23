import Foundation

/// GEDCOM's catch-all event and fact, `EVEN` and `FACT`, which say what
/// they are in a `TYPE` line: `1 EVEN` / `2 TYPE First communion`, `1 FACT
/// Blue` / `2 TYPE Eye colour`. The forms show an event's type, date and
/// place (`event.type`, `event.date`, `event.place`) and a fact's type and
/// value (`fact.type`, `fact`).
enum Typed {
    static func `is`(_ tag: String?) -> Bool {
        tag == "EVEN" || tag == "FACT"
    }

    /// Checks what a form leaves of a `tag` record (`after`, by part, as
    /// [RecordEdits.eventParts] gives them): one needs a type, and a fact a
    /// value as well. `noun` names it in messages (`event`, `fact.2`); `ev`
    /// is the record, or nil for a new one.
    ///
    /// Returns true if nothing is left, so the record goes. Throws
    /// [IllegalArgumentException] with a user-facing message.
    static func check(_ tag: String, _ noun: String, _ after: LinkedMap<String, String>, _ ev: Node?) throws -> Bool {
        let fact = tag == "FACT"
        let typed = !after["type", default: ""].isEmpty
        let said = !after["value", default: ""].isEmpty
            || !fact && (!after["date", default: ""].isEmpty || !after["place", default: ""].isEmpty)
        if !typed && !said {
            // the form shows an event's date and place, but not a fact's
            let shown: Set<String> = fact ? ["TYPE"] : ["TYPE", "DATE", "PLAC"]
            if let ev, ev.children().contains(where: { !shown.contains($0.tag) }) {
                throw IllegalArgumentException("can't remove the " + noun + ": it has "
                    + (fact ? "a date, place, sources or notes" : "sources or notes") + "; edit the file directly")
            }
            return true
        }
        if !typed {
            throw IllegalArgumentException(noun + ": " + (fact ? "a fact needs a type, such as 'Eye colour'"
                : "an event needs a type, such as 'First communion'") + "; set " + noun + ".type")
        }
        if fact && !said {
            throw IllegalArgumentException(noun + ": a fact needs a value as well as a type; to remove it, empty "
                + noun + ".type too")
        }
        return false
    }

    /// Checks the plain fields' changes to the first `tag` record (`wanted`,
    /// by part; parts left out are unchanged).
    static func check(_ rec: Node, _ tag: String, _ noun: String, _ wanted: LinkedMap<String, String>) throws {
        let ev = rec.first(tag)
        var after = ev.map { RecordEdits.eventParts($0) } ?? LinkedMap()
        after.putAll(wanted)
        if ev != nil || after.values.contains(where: { !$0.isEmpty }) { _ = try check(tag, noun, after, ev) }
    }

    /// Comment lines for the form, saying how to add the first event or
    /// fact of another kind.
    static func addable(_ rec: Node) -> String {
        var sb = ""
        if rec.first("EVEN") == nil {
            sb += "#   for any other event, add event.type:, event.date: and event.place: lines\n"
        }
        if rec.first("FACT") == nil { sb += "#   for any other fact, add fact.type: and fact: lines\n" }
        return sb
    }

    /// Writes the plain fields' changes (`changed`, by part) to the first
    /// `tag` record, made with `create` if there is none, and removes it
    /// when nothing is left ([check] has let that through).
    static func apply(_ rec: Node, _ tag: String, _ changed: LinkedMap<String, String>, _ create: (Node) -> Node) {
        let ev = rec.first(tag)
        var after = ev.map { RecordEdits.eventParts($0) } ?? LinkedMap()
        after.putAll(changed)
        if after.values.allSatisfy({ $0.isEmpty }) {
            if let ev { rec.remove(ev) }
            return
        }
        RecordEdits.setParts(ev ?? create(rec), changed)
    }
}
