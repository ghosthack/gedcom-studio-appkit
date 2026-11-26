import AppKit

/// A person on a page: avatar, name and lifespan (or their role), clickable to
/// go to them, with a right-click menu (open, ancestors, unlink…).
@MainActor
final class PersonChip: HoverView {

    convenience init(_ actions: Actions, _ p: Model.PersonSummary, _ note: String?, _ context: Model.Person?,
                     _ relative: Model.Relative?, avatar: CGFloat = 36) {
        self.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let face = Avatar(actions.images, p, avatar)
        let name = Ui.label(p.displayName)
        name.font = Ui.font(0, bold: true)
        let lines = Ui.stack(1, [name])
        var sub = ""
        if let note, !note.isBlank { sub += note }
        if !p.lifespan.isBlank {
            if !sub.isEmpty { sub += "  ·  " }
            sub += p.lifespan
        }
        if !sub.isEmpty { lines.add(Ui.small(sub)) }
        addSubview(face)
        addSubview(lines)
        NSLayoutConstraint.activate([
            face.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            face.centerYAnchor.constraint(equalTo: centerYAnchor),
            face.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 6),
            lines.leadingAnchor.constraint(equalTo: face.trailingAnchor, constant: 10),
            lines.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            lines.centerYAnchor.constraint(equalTo: centerYAnchor),
            lines.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 6),
            heightAnchor.constraint(greaterThanOrEqualToConstant: avatar + 12),
        ])
        toolTip = p.displayName + " (" + p.key + ")"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(p.displayName)
        weak var a = actions
        onClick = { a?.openPerson(p.key) }
        onMenu = { [weak self] e in
            guard let self else { return }
            a?.personMenu(self, e, p, context, relative)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if hover {
            Ui.cardHover.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
    }

    /// People in a grid of `columns`, each with an optional note.
    static func grid(_ actions: Actions, _ people: [Model.PersonSummary], _ columns: Int,
                     note: ((Model.PersonSummary) -> String?)? = nil, context: Model.Person? = nil,
                     relative: ((Model.PersonSummary) -> Model.Relative?)? = nil) -> NSView {
        let chips: [NSView] = people.map {
            PersonChip(actions, $0, note?($0), context, relative?($0))
        }
        return Grid(chips, columns: columns, hgap: 4, vgap: 2)
    }

    /// A dashed "add" placeholder where a relative is missing ("Add father").
    static func placeholder(_ text: String, _ action: @escaping () -> Void) -> NSView {
        let v = DashedPlaceholder(frame: .zero)
        v.translatesAutoresizingMaskIntoConstraints = false
        let icon = NSImageView(image: Icons.tinted("plus", 14, Ui.muted))
        let l = Ui.label(text)
        l.textColor = Ui.muted
        let row = Ui.row(8, [icon, l])
        Ui.pin(row, in: v, NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14))
        v.onClick = action
        v.setAccessibilityElement(true)
        v.setAccessibilityRole(.button)
        v.setAccessibilityLabel(text)
        return v
    }
}

final class DashedPlaceholder: HoverView {
    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
        if hover {
            Ui.cardHover.setFill()
            path.fill()
        }
        Ui.mix(Ui.hairline, .black, 0.25).setStroke()
        path.setLineDash([4, 4], count: 2, phase: 0)
        path.lineCapStyle = .round
        path.stroke()
    }
}

/// Views in equal columns, row by row (Swing's `GridLayout(0, columns)`).
final class Grid: NSView {
    init(_ views: [NSView], columns: Int, hgap: CGFloat, vgap: CGFloat) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let cols = max(1, columns)
        var rows: [NSView] = []
        var i = 0
        while i < views.count {
            let rowViews = Array(views[i..<min(i + cols, views.count)])
            let r = NSStackView()
            r.orientation = .horizontal
            r.distribution = .fillEqually
            r.alignment = .top
            r.spacing = hgap
            r.translatesAutoresizingMaskIntoConstraints = false
            rowViews.forEach { r.addArrangedSubview($0) }
            // empty cells keep the columns equal
            for _ in rowViews.count..<cols { r.addArrangedSubview(NSView()) }
            rows.append(r)
            i += cols
        }
        let s = Ui.stack(vgap, rows)
        Ui.pin(s, in: self)
    }

    required init?(coder: NSCoder) { fatalError() }
}
