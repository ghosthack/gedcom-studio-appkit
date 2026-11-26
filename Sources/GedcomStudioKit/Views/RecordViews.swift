import AppKit

/// The lists of families, notes, sources and media; a record's own page; and
/// the file's warnings.
@MainActor
enum RecordViews {

    /// One row of a list page.
    struct Item: Equatable {
        enum Icon { case family, note, source, media }
        var key, title, detail: String
        var kindIcon: Icon
        var target: Place
        var thumbnail: String?

        var iconName: String {
            switch kindIcon {
            case .family: return "family"
            case .note: return "note"
            case .source: return "source"
            case .media: return "media"
            }
        }
    }

    nonisolated static func familyItems(_ families: [Model.FamilySummary]) -> [Item] {
        families.map { f in
            var d: [String] = []
            if !f.married.isBlank { d.append("Married " + f.married) }
            d.append(f.children == 1 ? "1 child" : "\(f.children) children")
            return Item(key: f.key, title: f.title.isBlank ? "Family " + f.key : f.title, detail: d.joined(separator: "  ·  "),
                        kindIcon: .family, target: .familyPage(f.key), thumbnail: nil)
        }
    }

    nonisolated static func recordItems(_ records: [Model.RecordSummary]) -> [Item] {
        records.map { r in
            let icon: Item.Icon
            switch r.kind {
            case "notes": icon = .note
            case "media": icon = .media
            default: icon = .source
            }
            return Item(key: r.key, title: r.title.isBlank ? r.key : r.title,
                        detail: r.usedBy == 1 ? "Used once" : r.usedBy == 0 ? "Not used" : "Used \(r.usedBy) times",
                        kindIcon: icon, target: .recordPage(r.key), thumbnail: r.thumbnail)
        }
    }

    /// Items whose title or key contains every word of `q` (case- and accent-blind).
    nonisolated static func filter(_ items: [Item], _ q: String?) -> [Item] {
        guard let q, !q.isBlank else { return items }
        let words = fold(q).split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return items.filter { it in
            let hay = fold(it.title + " " + it.key)
            return words.allSatisfy { hay.contains($0) }
        }
    }

    nonisolated static func fold(_ s: String) -> String {
        s.decomposedStringWithCanonicalMapping.unicodeScalars
            .filter { ![.nonspacingMark, .spacingMark, .enclosingMark].contains($0.properties.generalCategory) }
            .reduce(into: "") { $0.unicodeScalars.append($1) }
            .lowercased()
    }

    // ---- list page --------------------------------------------------------------

    static func list(_ kind: String, _ items: [Item], _ actions: Actions) -> NSView {
        ListPage(kind, items, actions)
    }

    static let thumb: CGFloat = 44

    final class ListPage: FlippedView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
        let items: [Item]
        private(set) var shown: [Item]
        weak var actions: Actions?
        let table = ItemTable()
        let filterField = NSSearchField()

        init(_ kind: String, _ items: [Item], _ actions: Actions) {
            self.items = items
            shown = items
            self.actions = actions
            super.init(frame: .zero)
            wantsLayer = true
            layer?.backgroundColor = nil

            let head = Ui.stack(6)
            head.add(Ui.overline(items.count == 1 ? "1 record" : "\(items.count) records"), fill: false)
            let title = Ui.title(Place.Kinds.plural(kind))
            title.setContentCompressionResistancePriority(.required, for: .horizontal)
            let titleView = ViewKit.iconTitle(Icons.forKind(kind), 26, title)
            filterField.placeholderString = "Filter " + Place.Kinds.plural(kind).lowercased()
            filterField.delegate = self
            filterField.translatesAutoresizingMaskIntoConstraints = false
            filterField.widthAnchor.constraint(equalToConstant: 200).isActive = true
            head.add(ViewKit.spread(titleView, filterField, gap: 12))
            head.translatesAutoresizingMaskIntoConstraints = false
            addSubview(head)

            let body: NSView
            if items.isEmpty {
                let empty = Ui.mutedLabel("This file has no " + Place.Kinds.plural(kind).lowercased() + ".")
                empty.alignment = .center
                body = ViewKit.padded(empty, top: 40)
            } else {
                let col = NSTableColumn(identifier: .init("item"))
                table.addTableColumn(col)
                table.headerView = nil
                table.rowHeight = RecordViews.thumb + 16
                table.style = .inset
                table.backgroundColor = Ui.pageBackground
                table.dataSource = self
                table.delegate = self
                table.target = self
                table.action = #selector(clicked)
                table.onEnter = { [weak self] in self?.openSelected() }
                table.allowsEmptySelection = true
                let scroll = NSScrollView()
                scroll.documentView = table
                scroll.hasVerticalScroller = true
                scroll.autohidesScrollers = true
                scroll.drawsBackground = true
                scroll.backgroundColor = Ui.pageBackground
                scroll.borderType = .noBorder
                body = scroll
            }
            body.translatesAutoresizingMaskIntoConstraints = false
            addSubview(body)
            let pad = Ui.pagePad
            NSLayoutConstraint.activate([
                head.topAnchor.constraint(equalTo: topAnchor, constant: pad - 4),
                head.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
                head.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
                body.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 12),
                body.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad - 8 - 10),
                body.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -(pad - 8 - 10)),
                body.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }

        required init?(coder: NSCoder) { fatalError() }

        override func draw(_ dirtyRect: NSRect) {
            Ui.pageBackground.setFill()
            dirtyRect.fill()
        }

        @objc private func clicked() {
            let r = table.clickedRow
            if r >= 0 && r < shown.count { actions?.go(shown[r].target) }
        }

        private func openSelected() {
            let r = table.selectedRow
            if r >= 0 && r < shown.count { actions?.go(shown[r].target) }
        }

        func controlTextDidChange(_ obj: Notification) {
            shown = RecordViews.filter(items, filterField.stringValue)
            table.reloadData()
        }

        func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let cell = (tableView.makeView(withIdentifier: ItemCell.id, owner: nil) as? ItemCell) ?? ItemCell(actions?.images)
            cell.show(shown[row])
            return cell
        }
    }

    /// A table that opens the selected row on Return.
    final class ItemTable: NSTableView {
        var onEnter: (() -> Void)?
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 36 || event.keyCode == 76 { onEnter?() } else { super.keyDown(with: event) }
        }
    }

    final class ItemCell: NSTableCellView {
        static let id = NSUserInterfaceItemIdentifier("RecordItemCell")
        let icon: ThumbView
        let title = Ui.label("")
        let detail = Ui.label("")
        let key = Ui.label("")

        init(_ images: Images?) {
            icon = ThumbView(images)
            super.init(frame: .zero)
            identifier = ItemCell.id
            title.font = Ui.font(0, bold: true)
            detail.font = Ui.font(-1.5)
            key.font = Ui.font(-1.5)
            key.setContentCompressionResistancePriority(.required, for: .horizontal)
            key.setContentHuggingPriority(.required, for: .horizontal)
            let lines = NSStackView(views: [title, detail])
            lines.orientation = .vertical
            lines.alignment = .leading
            lines.spacing = 1
            for v in [icon, lines, key] as [NSView] {
                v.translatesAutoresizingMaskIntoConstraints = false
                addSubview(v)
            }
            NSLayoutConstraint.activate([
                icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
                icon.centerYAnchor.constraint(equalTo: centerYAnchor),
                lines.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
                lines.centerYAnchor.constraint(equalTo: centerYAnchor),
                lines.trailingAnchor.constraint(lessThanOrEqualTo: key.leadingAnchor, constant: -12),
                key.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
                key.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            applyColors()
        }

        required init?(coder: NSCoder) { fatalError() }

        func show(_ it: Item) {
            title.stringValue = it.title
            detail.stringValue = it.detail
            key.stringValue = it.key
            icon.url = it.thumbnail
            icon.iconName = it.iconName
            icon.needsDisplay = true
            setAccessibilityLabel(it.title)
        }

        override var backgroundStyle: NSView.BackgroundStyle {
            didSet { applyColors() }
        }

        private func applyColors() {
            let selected = backgroundStyle == .emphasized
            title.textColor = selected ? .white : Ui.foreground
            detail.textColor = selected ? NSColor.white.withAlphaComponent(200 / 255) : Ui.muted
            key.textColor = detail.textColor
            icon.selected = selected
        }
    }

    /// A media record's picture, cropped to a rounded square; its kind's icon
    /// while it loads or if it can't be read.
    final class ThumbView: FlippedView {
        let images: Images?
        var url: String?
        var iconName = "source"
        var selected = false { didSet { needsDisplay = true } }

        init(_ images: Images?) {
            self.images = images
            super.init(frame: .zero)
            Ui.fixedSize(self, RecordViews.thumb, RecordViews.thumb)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func draw(_ dirtyRect: NSRect) {
            let t = Int(RecordViews.thumb)
            if let url, let images, let img = images.cover(url, nil, true, t, t, self) {
                let shape = NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5)
                NSGraphicsContext.saveGraphicsState()
                shape.addClip()
                Avatar.draw(img, in: bounds)
                NSGraphicsContext.restoreGraphicsState()
                NSColor.black.withAlphaComponent(30 / 255).setStroke()
                NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5).stroke()
                return
            }
            let color: NSColor = selected ? NSColor.white.withAlphaComponent(200 / 255) : Ui.muted
            let img = Icons.tinted(iconName, 20, color)
            img.draw(in: NSRect(x: (bounds.width - 20) / 2, y: (bounds.height - 20) / 2, width: 20, height: 20),
                     from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    // ---- a record's page --------------------------------------------------------

    static func record(_ r: Model.RecordDetail, _ actions: Actions) -> NSView {
        let page = Ui.stack(22)
        weak var a = actions
        let key = r.key
        let head = Ui.stack(6)
        head.add(ViewKit.iconRow(Icons.forKind(r.kind), Ui.muted, Ui.overline(Place.Kinds.singular(r.kind) + " " + r.key)), fill: false)
        head.add(Ui.title(r.title.isBlank ? r.key : r.title))
        let used = Ui.label(r.usedBy == 0 ? "Not used by anyone" : r.usedBy == 1 ? "Used once" : "Used \(r.usedBy) times")
        used.font = Ui.font(1)
        used.textColor = Ui.muted
        head.add(used)
        let edit = Ui.button("Edit " + Place.Kinds.singular(r.kind).lowercased(), "edit") { a?.editRecord(key) }
        head.add(ViewKit.padded(Ui.row(8, [edit]), top: 8), fill: false)
        page.add(head)

        if r.file != nil { page.add(mediaPreview(r, actions)) }
        if !r.text.isBlank {
            let t = Ui.paragraph(r.text)
            t.font = Ui.font(1)
            page.add(Ui.section("Text", "note", t))
        }
        if !r.fields.isEmpty { page.add(Ui.section("Details", "file", fields(r.fields, actions))) }
        if !r.users.isEmpty { page.add(Ui.section("Used by", "link", users(r.users, actions))) }
        return Ui.page(page, maxWidth: 900)
    }

    private static func mediaPreview(_ r: Model.RecordDetail, _ actions: Actions) -> NSView {
        let holder = Ui.stack(10)
        weak var a = actions
        let image = MediaPreview(actions.images, r.file!)
        let photo = Model.Photo(url: r.file, file: fileValue(r), title: r.title, date: "", crop: nil)
        let title = r.title
        image.onClick = { a?.showPhotos([photo], 0, title) }
        holder.add(image)
        let file = r.file!
        let name = PersonView.fileName(fileValue(r))
        let open = Ui.link("Open in the default app") { a?.openExternally(file, name) }
        holder.add(ViewKit.iconRow("external", Ui.link, open), fill: false)
        return holder
    }

    /// The picture, as large as fits (at most 520 high), rounded; a grey card
    /// while it loads; nothing if it can't be read.
    final class MediaPreview: HoverView, ImageWaiter {
        let images: Images
        let url: String
        private var lastWidth: CGFloat = -1

        init(_ images: Images, _ url: String) {
            self.images = images
            self.url = url
            super.init(frame: .zero)
            translatesAutoresizingMaskIntoConstraints = false
            setContentHuggingPriority(.defaultHigh, for: .vertical)
        }

        required init?(coder: NSCoder) { fatalError() }

        private func fitted(_ width: CGFloat) -> NSSize {
            guard let img = images.original(url, self) else {
                return NSSize(width: 10, height: images.failed(url) ? 0 : 240)
            }
            let d = PhotoMath.fit(img.width, img.height, Int(max(100, width)), 520)
            return NSSize(width: d.width, height: d.height)
        }

        override var intrinsicContentSize: NSSize {
            NSSize(width: NSView.noIntrinsicMetric, height: fitted(bounds.width > 0 ? bounds.width : 640).height)
        }

        func imageArrived() { invalidateIntrinsicContentSize() }

        override func layout() {
            super.layout()
            if bounds.width != lastWidth {
                lastWidth = bounds.width
                invalidateIntrinsicContentSize()
            }
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let img = images.original(url, self) else {
                Ui.card.setFill()
                NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
                return
            }
            let d = PhotoMath.fit(img.width, img.height, Int(bounds.width), Int(bounds.height))
            let rect = NSRect(x: 0, y: 0, width: d.width, height: d.height)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).addClip()
            Avatar.draw(img, in: rect)
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private static func fileValue(_ r: Model.RecordDetail) -> String {
        r.fields.first { $0.tag == "FILE" }?.value ?? r.key
    }

    private static func fields(_ fields: [Model.RecordField], _ actions: Actions) -> NSView {
        weak var a = actions
        var rows: [[NSView]] = []
        for f in fields {
            let label = Ui.label(f.label.isBlank ? f.tag : f.label)
            label.textColor = Ui.muted
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
            let labelView = ViewKit.padded(label, left: CGFloat(f.depth) * 18)
            let value: NSView
            if let target = f.link {
                let l = Ui.link(f.value.isBlank ? target : f.value) { a?.resolve(target) }
                value = ViewKit.iconRow(Icons.forKind(f.linkKind ?? ""), Ui.link, l)
            } else {
                value = Ui.paragraph(f.value)
            }
            rows.append([labelView, value])
        }
        let grid = NSGridView(views: rows)
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.columnSpacing = 18
        grid.rowSpacing = 8
        grid.rowAlignment = .none
        if grid.numberOfColumns > 1 {
            grid.column(at: 0).xPlacement = .leading
            grid.column(at: 1).xPlacement = .fill
        }
        for i in 0..<grid.numberOfRows { grid.row(at: i).yPlacement = .top }
        return grid
    }

    private static func users(_ users: [Model.RecordUser], _ actions: Actions) -> NSView {
        let s = Ui.stack(4)
        weak var a = actions
        let people = users.compactMap { $0.person }
        if !people.isEmpty { s.add(PersonChip.grid(actions, people, 2)) }
        for u in users where u.person == nil {
            let target: Place = u.kind == "family" ? .familyPage(u.key) : .recordPage(u.key)
            let l = Ui.link(u.title.isBlank ? u.key : u.title) { a?.go(target) }
            let left = ViewKit.iconRow(Icons.forKind(u.kind), Ui.link, l, gap: 8)
            s.add(ViewKit.padded(ViewKit.spread(left, Ui.small(Place.Kinds.singular(u.kind) + " " + u.key), gap: 8),
                                 top: 4, left: 8, bottom: 4, right: 8))
        }
        return s
    }

    // ---- warnings ---------------------------------------------------------------

    private static let id = try! NSRegularExpression(pattern: "@([^@\\s]+)@")

    static func warnings(_ info: Model.FileInfo, _ actions: Actions) -> NSView {
        let page = Ui.stack(18)
        let head = Ui.stack(6)
        head.add(Ui.overline(info.name))
        head.add(ViewKit.iconTitle("warning", 26, Ui.title("Warnings")), fill: false)
        let sub = Ui.wrapping(info.warnings.isEmpty
            ? "Nothing to report: the file reads cleanly."
            : "What the daemon noticed while reading " + info.name + ". The file is still usable; these are worth a look.")
        sub.textColor = Ui.muted
        head.add(sub)
        page.add(head)
        if !info.warnings.isEmpty {
            let list = Ui.stack(0)
            for (i, w) in info.warnings.enumerated() { list.add(warningRow(w, last: i == info.warnings.count - 1, actions)) }
            let card = Card(arc: 14)
            card.insets = NSEdgeInsets(top: 4, left: 14, bottom: 4, right: 14)
            card.setContent(list)
            page.add(card)
        }
        return Ui.page(page, maxWidth: 900)
    }

    /// The keys a warning names (`@I12@`), each once, in order.
    nonisolated static func warningKeys(_ text: String) -> [String] {
        let ns = text as NSString
        var out: [String] = []
        for m in id.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let k = ns.substring(with: m.range(at: 1))
            if !out.contains(k) { out.append(k) }
        }
        return out
    }

    private static func warningRow(_ text: String, last: Bool, _ actions: Actions) -> NSView {
        weak var a = actions
        let row = HairlineRow(frame: .zero)
        row.drawsLine = true
        row.translatesAutoresizingMaskIntoConstraints = false
        let icon = NSImageView(image: Icons.tinted("warning", 16, Ui.warning))
        icon.translatesAutoresizingMaskIntoConstraints = false
        let body = Ui.stack(4)
        body.add(Ui.paragraph(text))
        let links = warningKeys(text).map { key in Ui.link("Show " + key) { a?.resolve(key) } as NSView }
        if !links.isEmpty { body.add(Ui.row(14, links), fill: false) }
        row.addSubview(icon)
        row.addSubview(body)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            icon.topAnchor.constraint(equalTo: row.topAnchor, constant: 10),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            body.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
            body.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            body.topAnchor.constraint(equalTo: row.topAnchor, constant: 10),
            body.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -10),
        ])
        return row
    }

    /// A row with a hairline along its bottom.
    final class HairlineRow: FlippedView {
        var drawsLine = true
        override func draw(_ dirtyRect: NSRect) {
            guard drawsLine else { return }
            Ui.hairline.setFill()
            NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
        }
    }
}
