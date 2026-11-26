import AppKit

/// The family page: the two partners side by side, the family's events,
/// its children, notes and sources.
@MainActor
enum FamilyView {

    static func build(_ f: Model.Family, _ actions: Actions) -> NSView {
        let page = Ui.stack(22)
        weak var a = actions
        let key = f.key

        let head = Ui.stack(6)
        head.add(ViewKit.iconRow("family", Ui.muted, Ui.overline("Family " + f.key)), fill: false)
        head.add(Ui.title(f.title.isBlank ? "Family " + f.key : f.title))
        var facts: [String] = []
        if !f.married.isBlank { facts.append("Married " + f.married) }
        facts.append(f.children.isEmpty ? "No children" : f.children.count == 1 ? "1 child" : "\(f.children.count) children")
        if f.fields["divorced"] == "yes" { facts.append("Divorced") }
        if f.fields["hidden"] == "yes" { facts.append("Hidden on person pages") }
        let line = Ui.wrapping(facts.joined(separator: "   ·   "))
        line.font = Ui.font(1)
        line.textColor = Ui.muted
        head.add(line)
        head.add(ViewKit.padded(Ui.row(8, [Ui.button("Edit family", "edit") { a?.editFamily(key) }]), top: 8), fill: false)
        page.add(head)

        page.add(ViewKit.pair(partner("Husband", f.husband, actions), partner("Wife", f.wife, actions), gap: 16))

        let left = Ui.stack(16)
        left.add(Ui.section("Events", "calendar", events(f)))
        if !f.notes.isEmpty {
            left.add(Ui.section("Notes", "note", Ui.stack(12, f.notes.map { Ui.paragraph($0) })))
        }
        if !f.records.isEmpty { left.add(Ui.section("Sources and records", "source", PersonView.records(f.records, actions))) }

        let right = Ui.stack(16)
        let kids = Ui.stack(6)
        if f.children.isEmpty {
            kids.add(Ui.mutedLabel("No children recorded."))
        } else {
            kids.add(PersonChip.grid(actions, f.children, 1))
        }
        if let anchor = f.husband ?? f.wife {
            let anchorKey = anchor.key
            kids.add(ViewKit.padded(Ui.row(14, [Ui.link("Add child") { a?.addRelative(anchorKey, "child:" + key) }]), top: 4, left: 8),
                     fill: false)
        }
        right.add(Ui.section(f.children.count == 1 ? "Child" : "Children", "users", kids))

        page.add(Columns(left, right, leftShare: 0.5, gap: 16, breakpoint: 720))
        return Ui.page(page, maxWidth: 1040)
    }

    private static func partner(_ role: String, _ p: Model.PersonSummary?, _ actions: Actions) -> NSView {
        let card = Card(arc: 14)
        card.insets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        if let p {
            card.setContent(PersonChip(actions, p, role, nil, nil, avatar: 52))
        } else {
            card.setContent(ViewKit.padded(Ui.mutedLabel("No " + role.lowercased() + " recorded"), top: 14, left: 10, bottom: 14, right: 10))
        }
        return card
    }

    private static func events(_ f: Model.Family) -> NSView {
        let s = Ui.stack(0)
        if f.events.isEmpty {
            s.add(Ui.mutedLabel("No events recorded yet."))
            return s
        }
        for (i, e) in f.events.enumerated() {
            s.add(PersonView.TimelineRow(e, nil, first: i == 0, last: i == f.events.count - 1))
        }
        return s
    }
}
