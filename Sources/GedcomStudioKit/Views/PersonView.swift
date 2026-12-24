import AppKit

/// The person page: a header with their photo and names, their life as a
/// timeline, their family (parents, siblings, partners, children), notes,
/// sources and photos. Every relative is a link.
@MainActor
enum PersonView {

    static func build(_ p: Model.Person, _ actions: Actions) -> NSView {
        actions.images.learn(p)
        let page = Ui.stack(22)
        page.add(header(p, actions))

        let left = Ui.stack(16)
        left.add(Ui.section("Life", "calendar", timeline(p)))
        if !p.notes.isEmpty { left.add(Ui.section("Notes", "note", notes(p.notes))) }
        if !p.records.isEmpty { left.add(Ui.section("Sources and records", "source", records(p.records, actions))) }

        let right = Ui.stack(16)
        right.add(parents(p, actions))
        if !p.halfSiblings.isEmpty {
            right.add(Ui.section("Half-siblings", "users", PersonChip.grid(actions, p.halfSiblings, 1, context: p)))
        }
        // A family marked hidden (`1 _HIDE Y`) is left out until the link after the
        // others asks for it; its own page and every list still show it.
        var hidden: [NSView] = []
        for f in newestFirst(p.families) {
            let v = right.add(family(p, f, actions))
            if f.hidden { v.isHidden = true; hidden.append(v) }
        }
        if !hidden.isEmpty {
            var reveal: NSView?
            reveal = right.add(ViewKit.padded(Ui.link(hiddenLabel(hidden.count)) {
                hidden.forEach { $0.isHidden = false }
                reveal?.isHidden = true
            }, left: 8))
        }
        right.add(addFamilyRow(p, actions))

        page.add(Columns(left, right, leftShare: 0.5, gap: 16, breakpoint: 720))
        if !p.photos.isEmpty { page.add(Ui.section("Photos", "media", photoStrip(p, actions))) }
        return Ui.page(page, maxWidth: 1040)
    }

    // ---- header -----------------------------------------------------------------

    private static func header(_ p: Model.Person, _ actions: Actions) -> NSView {
        let s = p.summary
        let first = p.photos.first { $0.url != nil }
        let portrait = Portrait(actions.images, s, first?.url, first?.crop, 112, 136)
        if let first {
            portrait.toolTip = "Show photos"
            weak var a = actions
            let photos = p.photos
            let index = photos.firstIndex(of: first) ?? 0
            portrait.onClick = { a?.showPhotos(photos, index, s.displayName) }
        }

        let text = Ui.stack(6)
        text.add(Ui.title(headerName(s, p.suffix)))
        var facts: [String] = []
        if !s.lifespan.isBlank { facts.append(s.lifespan) }
        switch s.sex {
        case "M": facts.append("Male")
        case "F": facts.append("Female")
        default: facts.append("Sex unknown")
        }
        if s.deceased && s.died.isBlank { facts.append("Deceased") }
        facts.append(s.key)
        let line = Ui.wrapping(facts.joined(separator: "   ·   "))
        line.font = Ui.font(1)
        line.textColor = Ui.muted
        text.add(line)

        var chips: [NSView] = []
        for n in p.nicknames { chips.append(Ui.chip("“" + n + "”")) }
        for o in p.otherNames { chips.append(Ui.chip((o.type.isBlank ? "also" : o.type) + "  " + o.name)) }
        if !chips.isEmpty { text.add(FlowView(chips, hgap: 6, vgap: 4)) }

        let key = s.key
        weak var a = actions
        let buttons = Ui.row(8, [
            Ui.button("Edit", "edit") { a?.editPerson(key) },
            Ui.button("Add relative", "userPlus") { a?.addRelative(key, nil) },
            Ui.button("Ancestors", "ancestors") { a?.go(.ancestors(key, depth: 4)) },
            Ui.button("Descendants", "descendants") { a?.go(.descendants(key, depth: 3)) },
        ])
        text.add(ViewKit.padded(buttons, top: 8), fill: false)

        let h = FlippedView()
        h.translatesAutoresizingMaskIntoConstraints = false
        h.addSubview(portrait)
        h.addSubview(text)
        NSLayoutConstraint.activate([
            portrait.leadingAnchor.constraint(equalTo: h.leadingAnchor),
            portrait.topAnchor.constraint(equalTo: h.topAnchor),
            text.leadingAnchor.constraint(equalTo: portrait.trailingAnchor, constant: 22),
            text.trailingAnchor.constraint(equalTo: h.trailingAnchor),
            text.topAnchor.constraint(equalTo: h.topAnchor),
            h.bottomAnchor.constraint(greaterThanOrEqualTo: portrait.bottomAnchor),
            h.bottomAnchor.constraint(greaterThanOrEqualTo: text.bottomAnchor),
        ])
        let hug = h.bottomAnchor.constraint(equalTo: portrait.bottomAnchor)
        hug.priority = .defaultLow
        hug.isActive = true
        return h
    }

    /// The name with its suffix ("Jr."): the daemon's `name` carries it already;
    /// one that doesn't gets it added.
    static func headerName(_ s: Model.PersonSummary, _ suffix: String) -> String {
        let name = s.displayName
        return suffix.isBlank || name.hasSuffix(suffix) ? name : name + " " + suffix
    }

    // ---- life -------------------------------------------------------------------

    private static func timeline(_ p: Model.Person) -> NSView {
        let list = Ui.stack(0)
        let events = p.events
        if events.isEmpty {
            list.add(Ui.mutedLabel("No events recorded yet."))
            return list
        }
        let born = events.first { $0.tag == "BIRT" && $0.year != nil }?.year
        for (i, e) in events.enumerated() {
            list.add(TimelineRow(e, born, first: i == 0, last: i == events.count - 1))
        }
        return list
    }

    /// One event: its year on the left, a dot on the rail, and what and where.
    final class TimelineRow: FlippedView {
        private let first: Bool, last: Bool
        static let yearW: CGFloat = 46, railW: CGFloat = 22

        init(_ e: Model.Event, _ born: Int?, first: Bool, last: Bool) {
            self.first = first
            self.last = last
            super.init(frame: .zero)
            translatesAutoresizingMaskIntoConstraints = false
            let year = Ui.label(e.year.map { String($0) } ?? "")
            year.font = Ui.font(0, bold: true)
            year.textColor = Ui.muted
            year.translatesAutoresizingMaskIntoConstraints = false
            addSubview(year)

            let body = Ui.stack(2)
            var what = e.label
            if !e.value.isBlank { what += ": " + e.value }
            if !e.type.isBlank && e.type.caseInsensitiveCompare(e.label) != .orderedSame { what += " (" + e.type + ")" }
            let title = Ui.wrapping(what)
            title.font = Ui.font(0, bold: true)
            if let age = TimelineRow.age(e, born) {
                let a = Ui.small(age)
                a.setContentCompressionResistancePriority(.required, for: .horizontal)
                a.setContentHuggingPriority(.required, for: .horizontal)
                let row = NSStackView(views: [title, a])
                row.orientation = .horizontal
                row.alignment = .firstBaseline
                row.spacing = 8
                body.add(row)
            } else {
                body.add(title)
            }
            var detail: [String] = []
            if !e.date.isBlank { detail.append(e.date) }
            if !e.place.isBlank { detail.append(TimelineRow.place(e)) }
            if !detail.isEmpty {
                let d = Ui.paragraph(detail.joined(separator: "  ·  "))
                d.textColor = Ui.muted
                body.add(d)
            }
            addSubview(body)
            NSLayoutConstraint.activate([
                year.leadingAnchor.constraint(equalTo: leadingAnchor),
                year.topAnchor.constraint(equalTo: topAnchor, constant: 1),
                year.widthAnchor.constraint(equalToConstant: TimelineRow.yearW),
                body.leadingAnchor.constraint(equalTo: leadingAnchor, constant: TimelineRow.yearW + TimelineRow.railW),
                body.trailingAnchor.constraint(equalTo: trailingAnchor),
                body.topAnchor.constraint(equalTo: topAnchor),
                body.bottomAnchor.constraint(equalTo: bottomAnchor, constant: last ? 0 : -14),
            ])
        }

        required init?(coder: NSCoder) { fatalError() }

        /// Where a birth, death or burial happened says so, as a residence's
        /// address may sit beside it.
        static func place(_ e: Model.Event) -> String {
            switch e.tag {
            case "BIRT": return "Place of birth: " + e.place
            case "DEAT": return "Place of death: " + e.place
            case "BURI": return "Place of burial: " + e.place
            default: return e.place
            }
        }

        static func age(_ e: Model.Event, _ born: Int?) -> String? {
            guard let born, let year = e.year, e.tag != "BIRT" else { return nil }
            let a = year - born
            if a <= 0 || a > 130 { return nil }
            return (e.tag == "DEAT" ? "aged " : "age ") + String(a)
        }

        override func draw(_ dirtyRect: NSRect) {
            let cx = TimelineRow.yearW + TimelineRow.railW / 2 - 3
            let cy: CGFloat = 9
            let rail = NSBezierPath()
            rail.lineWidth = 2
            if !first { rail.move(to: NSPoint(x: cx, y: 0)); rail.line(to: NSPoint(x: cx, y: cy)) }
            if !last { rail.move(to: NSPoint(x: cx, y: cy)); rail.line(to: NSPoint(x: cx, y: bounds.height)) }
            Ui.mix(Ui.card, Ui.foreground, 0.2).setStroke()
            rail.stroke()
            Ui.pageBackground.setFill()
            NSBezierPath(ovalIn: NSRect(x: cx - 6, y: cy - 6, width: 12, height: 12)).fill()
            let dot = NSBezierPath(ovalIn: NSRect(x: cx - 4.5, y: cy - 4.5, width: 9, height: 9))
            dot.lineWidth = 2.4
            Ui.accent.setStroke()
            dot.stroke()
        }
    }

    // ---- family -----------------------------------------------------------------

    private static func parents(_ p: Model.Person, _ actions: Actions) -> NSView {
        let s = p.summary
        let body = Ui.stack(6)
        weak var a = actions
        let key = s.key
        if p.parents.isEmpty {
            body.add(ViewKit.pair(PersonChip.placeholder("Add father") { a?.addRelative(key, "father") },
                                  PersonChip.placeholder("Add mother") { a?.addRelative(key, "mother") }))
            return Ui.section("Parents", "users", body)
        }
        for pf in p.parents {
            let father: NSView = pf.father.map {
                PersonChip(actions, $0, "Father", p, Model.Relative(person: $0, role: "Father", unlinkPath: "father"))
            } ?? PersonChip.placeholder("Add father") { a?.addRelative(key, "father") }
            let mother: NSView = pf.mother.map {
                PersonChip(actions, $0, "Mother", p, Model.Relative(person: $0, role: "Mother", unlinkPath: "mother"))
            } ?? PersonChip.placeholder("Add mother") { a?.addRelative(key, "mother") }
            body.add(ViewKit.pair(father, mother))
            if !pf.siblings.isEmpty {
                body.add(ViewKit.padded(Ui.overline(pf.siblings.count == 1 ? "Sibling" : "Siblings"), top: 8, left: 8))
                body.add(PersonChip.grid(actions, pf.siblings, 2, context: p,
                                         relative: { Model.Relative(person: $0, role: "Sibling", unlinkPath: "siblings/" + $0.key) }))
            }
            let fam = pf.family
            let links = Ui.row(14, [
                Ui.link("Family " + fam) { a?.go(.familyPage(fam)) },
                Ui.link("Add sibling") { a?.addRelative(key, "sibling") },
            ])
            body.add(ViewKit.padded(links, top: 4, left: 8), fill: false)
        }
        return Ui.section(p.parents.count > 1 ? "Parents (\(p.parents.count) families)" : "Parents", "users", body)
    }

    /// A person's own families, most recent first (unlike the Java app, which keeps
    /// file order). A family is dated by its marriage year, or failing that by its
    /// eldest child's birth year. Undated families go last, latest in the file first,
    /// since files usually list a person's families in the order they were made.
    static func newestFirst(_ families: [Model.OwnFamily]) -> [Model.OwnFamily] {
        let reversed = Array(families.reversed())
        let dated = reversed.compactMap { f in familyYear(f).map { (f, $0) } }
            .enumerated()
            .sorted { $0.element.1 != $1.element.1 ? $0.element.1 > $1.element.1 : $0.offset < $1.offset }
            .map { $0.element.0 }
        return dated + reversed.filter { familyYear($0) == nil }
    }

    static func hiddenLabel(_ n: Int) -> String {
        n == 1 ? "Show 1 hidden family" : "Show \(n) hidden families"
    }

    static func familyYear(_ f: Model.OwnFamily) -> Int? {
        if let y = f.married?.year { return y }
        return f.children.compactMap { firstYear($0.born) }.min()
    }

    /// The first run of 3–4 digits in a short date (`1850`, `ABT 1850`, `BET 1800 AND 1810`).
    static func firstYear(_ s: String) -> Int? {
        guard let r = s.range(of: #"\d{3,4}"#, options: .regularExpression) else { return nil }
        return Int(s[r])
    }

    private static func family(_ p: Model.Person, _ f: Model.OwnFamily, _ actions: Actions) -> NSView {
        let body = Ui.stack(6)
        weak var a = actions
        let key = p.key
        if let partner = f.partner {
            let role: String
            switch f.role {
            case "husband": role = partner.sex == "M" ? "Partner" : "Wife"
            case "wife": role = partner.sex == "F" ? "Partner" : "Husband"
            default: role = "Partner"
            }
            body.add(PersonChip(actions, partner, role, p,
                                Model.Relative(person: partner, role: "Spouse", unlinkPath: "spouses/" + partner.key), avatar: 40))
        } else {
            body.add(PersonChip.placeholder("Add partner") { a?.addRelative(key, "spouse") })
        }
        var marriage: [String] = []
        if let m = f.married {
            marriage.append(m.label.isBlank ? "Married" : m.label)
            if !m.date.isBlank { marriage.append(m.date) }
            if !m.place.isBlank { marriage.append(m.place) }
        }
        if f.divorced { marriage.append("Divorced") }
        if !marriage.isEmpty {
            let ml = Ui.wrapping(marriage.joined(separator: "  ·  "))
            ml.textColor = Ui.muted
            let row = ViewKit.iconRow("calendar", Ui.muted, ml, gap: 8)
            body.add(ViewKit.padded(row, top: 2, left: 10, bottom: 4))
        }
        if !f.children.isEmpty {
            body.add(ViewKit.padded(Ui.overline(f.children.count == 1 ? "Child" : "\(f.children.count) children"), top: 6, left: 8))
            body.add(PersonChip.grid(actions, f.children, 2, context: p,
                                     relative: { Model.Relative(person: $0, role: "Child", unlinkPath: "children/" + $0.key) }))
        }
        let fam = f.family
        let links = Ui.row(14, [
            Ui.link("Family " + fam) { a?.go(.familyPage(fam)) },
            Ui.link("Add child") { a?.addRelative(key, "child:" + fam) },
            Ui.link("Edit family") { a?.editFamily(fam) },
        ])
        body.add(ViewKit.padded(links, top: 4, left: 8), fill: false)
        let title = f.partner.map { "Family with " + $0.given } ?? "Family " + f.family
        return Ui.section(title, "family", body)
    }

    private static func addFamilyRow(_ p: Model.Person, _ actions: Actions) -> NSView {
        weak var a = actions
        let key = p.key
        let row = Ui.row(14, [
            Ui.link(p.families.isEmpty ? "Add a partner" : "Add another partner") { a?.addRelative(key, "spouse") },
            Ui.link("Link an existing person…") { a?.linkExisting(key) },
        ])
        return ViewKit.padded(row, left: 8)
    }

    // ---- notes, records, photos -------------------------------------------------

    private static func notes(_ notes: [String]) -> NSView {
        Ui.stack(12, notes.map { Ui.paragraph($0) })
    }

    static func records(_ refs: [Model.RecordRef], _ actions: Actions) -> NSView {
        let s = Ui.stack(6)
        weak var a = actions
        for r in refs {
            let key = r.key
            let link = Ui.link(r.title.isBlank ? r.key : r.title) { a?.go(.recordPage(key)) }
            let left = ViewKit.iconRow(Icons.forKind(r.kind), Ui.muted, link, gap: 8)
            let right = Ui.small(Place.Kinds.singular(r.kind) + " " + r.key)
            s.add(ViewKit.spread(left, right, gap: 8))
        }
        return s
    }

    private static func photoStrip(_ p: Model.Person, _ actions: Actions) -> NSView {
        let photos = p.photos
        weak var a = actions
        var cells: [NSView] = []
        for (i, ph) in photos.enumerated() {
            let thumb = Portrait(actions.images, p.summary, ph.url, ph.crop, 120, 120)
            thumb.toolTip = ph.file
            let name = p.summary.displayName
            thumb.onClick = { a?.showPhotos(photos, i, name) }
            let cap = Ui.small(caption(ph))
            cap.translatesAutoresizingMaskIntoConstraints = false
            cap.widthAnchor.constraint(equalToConstant: 120).isActive = true
            let cell = NSStackView(views: [thumb, cap])
            cell.orientation = .vertical
            cell.alignment = .leading
            cell.spacing = 6
            cells.append(cell)
        }
        return FlowView(cells, hgap: 12, vgap: 12)
    }

    static func caption(_ ph: Model.Photo) -> String {
        let t = ph.title.isBlank ? fileName(ph.file) : ph.title
        return ph.url == nil ? t + " (missing)" : t
    }

    static func fileName(_ path: String) -> String {
        let p = path.replacingOccurrences(of: "\\", with: "/")
        if let i = p.lastIndex(of: "/") { return String(p[p.index(after: i)...]) }
        return p
    }
}

// ---- small layout helpers shared by the page views -------------------------------------

@MainActor
enum ViewKit {
    /// `view` with empty space around it.
    static func padded(_ view: NSView, top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0) -> NSView {
        let holder = NSView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        view.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(view)
        let trailing = view.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -right)
        trailing.priority = .defaultLow
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: left),
            view.trailingAnchor.constraint(lessThanOrEqualTo: holder.trailingAnchor, constant: -right),
            trailing,
            view.topAnchor.constraint(equalTo: holder.topAnchor, constant: top),
            view.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -bottom),
        ])
        return holder
    }

    /// Two views of equal width side by side (Swing's `GridLayout(1, 2, 8, 0)`).
    static func pair(_ a: NSView, _ b: NSView, gap: CGFloat = 8) -> NSView {
        let s = NSStackView(views: [a, b])
        s.orientation = .horizontal
        s.distribution = .fillEqually
        s.alignment = .top
        s.spacing = gap
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }

    /// A small tinted icon before `view`.
    static func iconRow(_ icon: String, _ color: NSColor, _ view: NSView, gap: CGFloat = 6, size: CGFloat = 14) -> NSView {
        let iv = NSImageView(image: Icons.tinted(icon, size, color))
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.setContentHuggingPriority(.required, for: .horizontal)
        iv.setContentCompressionResistancePriority(.required, for: .horizontal)
        let s = NSStackView(views: [iv, view])
        s.orientation = .horizontal
        s.alignment = .centerY
        s.spacing = gap
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }

    /// `left` at the left and `right` at the right (BorderLayout CENTER/EAST).
    static func spread(_ left: NSView, _ right: NSView, gap: CGFloat) -> NSView {
        right.setContentHuggingPriority(.required, for: .horizontal)
        right.setContentCompressionResistancePriority(.required, for: .horizontal)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let s = NSStackView(views: [left, spacer, right])
        s.orientation = .horizontal
        s.alignment = .centerY
        s.spacing = gap
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }

    /// A big title with an icon in front ("Warnings", a record kind).
    static func iconTitle(_ icon: String, _ size: CGFloat, _ title: NSTextField, gap: CGFloat = 12, template: Bool = true) -> NSView {
        let iv = NSImageView(image: template ? Icons.image(icon, size) : Icons.tinted(icon, size, Ui.muted))
        iv.contentTintColor = Ui.foreground
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.setContentHuggingPriority(.required, for: .horizontal)
        let s = NSStackView(views: [iv, title])
        s.orientation = .horizontal
        s.alignment = .centerY
        s.spacing = gap
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }
}

/// Views left to right, wrapping onto new rows (Swing's `FlowLayout(LEFT)`).
final class FlowView: NSView {
    private let items: [NSView]
    private let hgap: CGFloat, vgap: CGFloat
    private var lastWidth: CGFloat = -1
    private var height: CGFloat = 0

    init(_ items: [NSView], hgap: CGFloat, vgap: CGFloat) {
        self.items = items
        self.hgap = hgap
        self.vgap = vgap
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        for v in items {
            v.translatesAutoresizingMaskIntoConstraints = true
            addSubview(v)
        }
        setContentHuggingPriority(.defaultHigh, for: .vertical)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private func arrange(_ width: CGFloat, apply: Bool) -> CGFloat {
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for v in items {
            let s = v.fittingSize
            if x > 0 && x + s.width > width {
                x = 0
                y += rowH + vgap
                rowH = 0
            }
            if apply { v.frame = NSRect(x: x, y: y, width: s.width, height: s.height) }
            x += s.width + hgap
            rowH = max(rowH, s.height)
        }
        return items.isEmpty ? 0 : y + rowH
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: arrange(bounds.width > 0 ? bounds.width : 600, apply: false))
    }

    override func layout() {
        super.layout()
        _ = arrange(bounds.width, apply: true)
        if bounds.width != lastWidth {
            lastWidth = bounds.width
            invalidateIntrinsicContentSize()
        }
    }
}
