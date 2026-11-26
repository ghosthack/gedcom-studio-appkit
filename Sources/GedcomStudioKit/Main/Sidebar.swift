import AppKit

/// The left side of the window: which file, a search over its people, the
/// people themselves, and the file's other lists (families, notes, sources,
/// media, warnings). Port of `Sidebar.java`: the people list is a source-list
/// `NSTableView`, the search an `NSSearchField`.
@MainActor
final class Sidebar: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {

    static let limit = 5000

    private let api: Api
    private weak var actions: Actions?
    private let fileMenu: (NSView) -> Void

    let fileButton = NSButton(title: "", target: nil, action: nil)
    let fileDetail = Ui.small("")
    let search = NSSearchField()
    private(set) var sortButton: ActionButton!
    let table = PeopleTable()
    private let scroll = NSScrollView()
    let count = Ui.small("")
    let empty = Ui.mutedLabel("")
    private var nav: [NavRow] = []
    private var debounce: Timer?

    private(set) var people: [Model.PersonSummary] = []
    private var file: Model.FileInfo?
    private(set) var sort = Prefs.sort
    private var generation = 0
    private var adjusting = false
    private var selectedKey: String?

    init(api: Api, actions: Actions, fileMenu: @escaping (NSView) -> Void) {
        self.api = api
        self.actions = actions
        self.fileMenu = fileMenu
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false

        // ---- the file ------------------------------------------------------------
        fileButton.bezelStyle = .accessoryBarAction
        fileButton.isBordered = false
        fileButton.showsBorderOnlyWhileMouseInside = true
        fileButton.image = Icons.image("chevronDown", 12)
        fileButton.imagePosition = .imageTrailing
        fileButton.font = Ui.font(2, bold: true)
        fileButton.alignment = .left
        fileButton.toolTip = "Switch file, or open another (⌘O)"
        fileButton.target = self
        fileButton.action = #selector(fileClicked)
        fileButton.translatesAutoresizingMaskIntoConstraints = false
        fileButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        fileButton.lineBreakMode = .byTruncatingTail

        // ---- search and sort -----------------------------------------------------
        search.placeholderString = "Search people"
        search.toolTip = "Names, other names and nicknames; each word on its own (⌘F)"
        search.delegate = self
        search.sendsSearchStringImmediately = true
        search.translatesAutoresizingMaskIntoConstraints = false
        search.setAccessibilityLabel("Search people")
        sortButton = Ui.toolButton("sort", 14, "Sort people") { [weak self] in self?.showSortMenu() }
        let searchRow = Ui.row(4, [search, sortButton])

        let top = Ui.stack(8)
        top.add(fileButton, fill: false)
        top.add(fileDetail)
        top.add(searchRow)
        fileDetail.translatesAutoresizingMaskIntoConstraints = false

        // ---- people --------------------------------------------------------------
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("person"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .sourceList
        table.rowHeight = 46
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.dataSource = self
        table.delegate = self
        table.allowsEmptySelection = true
        table.target = self
        table.doubleAction = #selector(rowActivated)
        table.setAccessibilityLabel("People")
        table.onMenu = { [weak self] row, event in
            guard let self, row >= 0, row < self.people.count else { return }
            self.actions?.personMenu(self.table, event, self.people[row], nil, nil)
        }
        table.onReturn = { [weak self] in self?.rowActivated() }
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        empty.alignment = .center
        empty.isHidden = true

        // ---- the rest of the file ---------------------------------------------------
        let bottom = Ui.stack(0)
        let rule = HairlineView()
        bottom.add(rule)
        let countHolder = NSView()
        Ui.pin(count, in: countHolder, NSEdgeInsets(top: 8, left: 14, bottom: 6, right: 8))
        bottom.add(countHolder)
        nav = [
            NavRow("family", "Families", .recordList("families")),
            NavRow("note", "Notes", .recordList("notes")),
            NavRow("source", "Sources", .recordList("sources")),
            NavRow("media", "Media", .recordList("media")),
            NavRow("warning", "Warnings", .warnings),
        ]
        let navStack = Ui.stack(0)
        for n in nav {
            n.go = { [weak self] p in self?.actions?.go(p) }
            navStack.add(n)
        }
        let navHolder = NSView()
        Ui.pin(navStack, in: navHolder, NSEdgeInsets(top: 0, left: 6, bottom: 8, right: 6))
        bottom.add(navHolder)

        for v in [top, scroll, empty, bottom] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 8),
            top.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            top.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottom.topAnchor),
            empty.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 24),
            empty.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            empty.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            bottom.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bottom.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bottom.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            root.widthAnchor.constraint(greaterThanOrEqualToConstant: 220),
        ])
        view = root
        setFile(nil)
    }

    @objc private func fileClicked() { fileMenu(fileButton) }

    // ---- the file -----------------------------------------------------------------

    func setFile(_ info: Model.FileInfo?) {
        let changed = info == nil || file == nil || info!.id != file!.id
        file = info
        fileButton.title = info?.name ?? "No file"
        fileButton.toolTip = info?.path ?? "Open a file (⌘O)"
        updateInfo(info)
        search.isEnabled = info != nil
        sortButton.isEnabled = info != nil
        nav.forEach { $0.enabled = info != nil }
        if changed {
            search.stringValue = ""
            selectedKey = nil
            people = []
            table.reloadData()
        }
        reload(keepPosition: !changed)
    }

    func updateInfo(_ info: Model.FileInfo?) {
        guard let info else {
            fileDetail.stringValue = "Choose a file to start"
            fileDetail.textColor = Ui.muted
            nav.forEach { $0.setCount(-1, alert: false) }
            return
        }
        file = info
        var d = ["GEDCOM " + info.gedcom]
        if info.dirtyCount > 0 { d.append(info.dirtyCount == 1 ? "1 unsaved edit" : "\(info.dirtyCount) unsaved edits") }
        fileDetail.stringValue = d.joined(separator: "  ·  ")
        fileDetail.textColor = info.dirtyCount > 0 ? Ui.warning : Ui.muted
        nav[0].setCount(info.families, alert: false)
        nav[1].setCount(info.notes, alert: false)
        nav[2].setCount(info.sources, alert: false)
        nav[3].setCount(info.media, alert: false)
        nav[4].setCount(Int64(info.warnings.count), alert: !info.warnings.isEmpty)
    }

    /// Loads the people again (after an edit, or a change from elsewhere),
    /// keeping the selection and scroll position.
    func refresh() { reload(keepPosition: true) }

    private func reload(keepPosition: Bool) {
        guard let f = file else {
            people = []
            table.reloadData()
            count.stringValue = ""
            showEmpty("")
            return
        }
        generation += 1
        let gen = generation
        let q = search.stringValue
        let s = sort
        let api = self.api
        Bg.run({ try api.people(f.id, q: q, sort: s, limit: Sidebar.limit) }, { [weak self] people in
            guard let self, gen == self.generation else { return }
            self.fill(people, q, keepPosition)
        }, { [weak self] e in
            guard let self, gen == self.generation else { return }
            self.count.stringValue = "Couldn't load people: " + Api.message(e)
        })
    }

    private func fill(_ result: Model.People, _ q: String, _ keepPosition: Bool) {
        let pos = scroll.contentView.bounds.origin
        adjusting = true
        people = result.people
        table.reloadData()
        if let i = indexOf(selectedKey) {
            table.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
        } else {
            table.deselectAll(nil)
        }
        adjusting = false
        if keepPosition {
            scroll.contentView.scroll(to: pos)
            scroll.reflectScrolledClipView(scroll.contentView)
        } else if table.selectedRow >= 0 {
            table.scrollRowToVisible(table.selectedRow)
        } else {
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        let searching = !q.isBlank
        let total = result.total
        if searching {
            count.stringValue = total == 0 ? "No matches" : total == 1 ? "1 person matches" : "\(total) people match"
        } else {
            count.stringValue = total == 1 ? "1 person"
                : "\(total) people" + (total > Int64(result.people.count) ? " (first \(result.people.count) shown)" : "")
        }
        if result.people.isEmpty {
            showEmpty(searching ? "Nobody matches “" + q.stripped + "”." : "This file has no people yet.")
        } else {
            empty.isHidden = true
            scroll.isHidden = false
        }
    }

    private func showEmpty(_ text: String) {
        empty.stringValue = text
        empty.isHidden = false
        scroll.isHidden = true
    }

    private func indexOf(_ key: String?) -> Int? {
        guard let key else { return nil }
        return people.firstIndex { $0.key.caseInsensitiveCompare(key) == .orderedSame }
    }

    /// Shows `key` as selected without going anywhere (the window went there).
    func select(_ key: String) {
        selectedKey = key
        adjusting = true
        if let i = indexOf(key) {
            table.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
            table.scrollRowToVisible(i)
        } else {
            table.deselectAll(nil)
        }
        adjusting = false
    }

    /// Marks the library row for `place`, if it is one.
    func setPlace(_ place: Place) {
        for n in nav { n.active = n.place == place }
    }

    func focusSearch() {
        view.window?.makeFirstResponder(search)
        search.currentEditor()?.selectAll(nil)
    }

    private func showSortMenu() {
        let menu = NSMenu()
        for (code, label) in [("name", "Name (surname, then given)"), ("born", "Birth date"), ("file", "Order in the file")] {
            let item = ClosureMenuItem(label) { [weak self] in
                guard let self else { return }
                self.sort = code
                Prefs.sort = code
                self.reload(keepPosition: false)
            }
            item.state = code == sort ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sortButton.bounds.height + 2), in: sortButton)
    }

    // ---- search ---------------------------------------------------------------------

    func controlTextDidChange(_ obj: Notification) {
        debounce?.invalidate()
        debounce = Timer.scheduledTimer(withTimeInterval: 0.22, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload(keepPosition: false) }
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)) where !people.isEmpty:
            view.window?.makeFirstResponder(table)
            if table.selectedRow < 0 { table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
            return true
        case #selector(NSResponder.insertNewline(_:)) where !people.isEmpty:
            actions?.openPerson(people[max(0, table.selectedRow)].key)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            search.stringValue = ""
            controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            return true
        default:
            return false
        }
    }

    // ---- the table ---------------------------------------------------------------------

    func numberOfRows(in tableView: NSTableView) -> Int { people.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("PersonCell")
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? PersonCellView ?? PersonCellView(images: actions?.images)
        cell.identifier = id
        cell.show(people[row])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !adjusting, table.selectedRow >= 0, table.selectedRow < people.count else { return }
        let p = people[table.selectedRow]
        if p.key != selectedKey {
            selectedKey = p.key
            actions?.openPerson(p.key)
        }
    }

    @objc private func rowActivated() {
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard row >= 0, row < people.count else { return }
        actions?.openPerson(people[row].key)
    }
}

/// The people list: right-click and Return reach the sidebar.
final class PeopleTable: NSTableView {
    var onMenu: ((Int, NSEvent) -> Void)?
    var onReturn: (() -> Void)?

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        onMenu?(row, event)
        return nil
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 { onReturn?() } else { super.keyDown(with: event) }
    }
}

/// A row of the people list, laid out like a macOS source list: avatar, name,
/// and under it the lifespan (and, when searching, the other name or nickname
/// that matched), with the key at the right.
final class PersonCellView: NSTableCellView {
    let avatar: Avatar
    let name = Ui.label("")
    let detail = Ui.label("")
    let key = Ui.label("")
    private var matched = false

    init(images: Images?) {
        avatar = Avatar(images, nil, 32)
        super.init(frame: .zero)
        name.font = Ui.font(0, bold: true)
        detail.font = Ui.font(-1.5)
        key.font = Ui.font(-2.5)
        key.setContentCompressionResistancePriority(.required, for: .horizontal)
        key.setContentHuggingPriority(.required, for: .horizontal)
        let lines = Ui.stack(0, [name, detail])
        for v in [avatar, lines, key] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            avatar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            avatar.centerYAnchor.constraint(equalTo: centerYAnchor),
            lines.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 10),
            lines.centerYAnchor.constraint(equalTo: centerYAnchor),
            key.leadingAnchor.constraint(greaterThanOrEqualTo: lines.trailingAnchor, constant: 8),
            key.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            key.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        textField = name
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The second line: lifespan, and what a search matched if it wasn't the name.
    static func detail(_ p: Model.PersonSummary) -> String {
        var parts: [String] = []
        if !p.lifespan.isBlank { parts.append(p.lifespan) }
        if !p.matched.isBlank { parts.append("matches “" + p.matched + "”") }
        return parts.isEmpty ? " " : parts.joined(separator: "  ·  ")
    }

    func show(_ p: Model.PersonSummary) {
        avatar.person = p
        name.stringValue = p.displayName
        detail.stringValue = PersonCellView.detail(p)
        key.stringValue = p.key
        matched = !p.matched.isBlank
        setAccessibilityLabel(p.displayName + ", " + PersonCellView.detail(p))
        applyColors()
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    private func applyColors() {
        let strong = backgroundStyle == .emphasized
        name.textColor = strong ? .alternateSelectedControlTextColor : Ui.foreground
        let muted = strong ? NSColor.alternateSelectedControlTextColor.withAlphaComponent(200 / 255) : Ui.muted
        detail.textColor = matched && !strong ? Ui.mix(Ui.muted, Ui.accent, 0.35) : muted
        key.textColor = muted
    }
}

/// A row of the library (Families, Notes…): icon, name and a count.
final class NavRow: HoverView {
    let place: Place
    private let icon: NSImageView
    private let label: NSTextField
    private let badge = Ui.label("")
    private var alert = false
    var go: ((Place) -> Void)?
    var active = false { didSet { needsDisplay = true } }
    var enabled = true {
        didSet {
            label.textColor = enabled ? Ui.foreground : .disabledControlTextColor
            icon.alphaValue = enabled ? 1 : 0.35
        }
    }

    init(_ iconName: String, _ text: String, _ place: Place) {
        self.place = place
        icon = NSImageView(image: Icons.image(iconName, 16))
        icon.contentTintColor = Ui.foreground
        label = Ui.label(text)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        badge.font = Ui.font(-1.5)
        badge.alignment = .right
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = Ui.row(10, [icon, label])
        for v in [row, badge] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
            badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            badge.centerYAnchor.constraint(equalTo: centerYAnchor),
            badge.leadingAnchor.constraint(greaterThanOrEqualTo: row.trailingAnchor, constant: 8),
        ])
        onClick = { [weak self] in
            guard let self, self.enabled else { return }
            self.go?(self.place)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(text)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setCount(_ n: Int64, alert: Bool) {
        self.alert = alert
        badge.stringValue = n < 0 ? "" : String(n)
        badge.textColor = alert ? Ui.warning : Ui.muted
    }

    override func draw(_ dirtyRect: NSRect) {
        if active || hover && enabled {
            (active ? Ui.alpha(Ui.accent, light: 40, dark: 70) : Ui.alpha(Ui.foreground, light: 14, dark: 22)).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
    }
}

/// A one-pixel rule in the hairline colour.
final class HairlineView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 1).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        Ui.hairline.setFill()
        bounds.fill()
    }
}

/// A menu item that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = .command, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        keyEquivalentModifierMask = modifiers
        target = self
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func fire() { run() }
}
