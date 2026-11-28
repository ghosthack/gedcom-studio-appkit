import AppKit

/// The dialogs that change who is related to whom: add a new relative, and
/// link an existing person. Both run the shell's own `add` and `link`, so
/// their rules and messages are the shell's; a refusal is shown in the dialog.
@MainActor
enum RelativeDialogs {

    struct Relation: Equatable {
        let code: String
        let label: String
    }

    static let relations = [
        Relation(code: "child", label: "Child"), Relation(code: "spouse", label: "Partner"), Relation(code: "father", label: "Father"),
        Relation(code: "mother", label: "Mother"), Relation(code: "sibling", label: "Sibling"),
    ]

    /// The name as the API wants it: the surname between slashes.
    nonisolated static func gedcomName(_ given: String, _ surname: String) -> String {
        let g = given.stripped
        let s = surname.stripped
        if s.isEmpty { return g + " //" }
        return (g.isEmpty ? "" : g + " ") + "/" + s + "/"
    }

    /// The sex a new relative most likely has.
    nonisolated static func likelySex(_ relation: String, _ personSex: String) -> String {
        switch relation {
        case "father": return "M"
        case "mother": return "F"
        case "spouse": return personSex == "M" ? "F" : personSex == "F" ? "M" : "U"
        default: return "U"
        }
    }

    /// The surname a new relative most likely has: a father's, sibling's or
    /// child's follows the family line; partners and mothers start empty.
    nonisolated static func likelySurname(_ relation: String, _ p: Model.Person, _ family: String?) -> String {
        let own = p.summary.surname
        switch relation {
        case "father", "sibling": return own
        case "child":
            if p.summary.sex == "M" { return own }
            guard let f = p.families.first(where: { family == nil || $0.family == family }) else { return own }
            if let partner = f.partner, partner.sex == "M" { return partner.surname }
            return own
        default: return ""
        }
    }

    /// The words of the unlink confirmation.
    nonisolated static func unlinkQuestion(_ person: Model.PersonSummary, _ r: Model.Relative) -> String {
        let who = r.person.displayName
        let relation = r.role == "Spouse" ? "partner" : r.role.lowercased()
        return who + " will no longer be linked as " + person.displayName + "’s " + relation + ".\n\n"
            + "Nobody is deleted: both stay in the file with everything recorded about them. "
            + "This only takes " + who + " out of the family that connects them; a family left connecting nobody is removed. "
            + "You can link them again at any time."
    }

    // ---- helpers ------------------------------------------------------------------

    static func header(_ icon: NSView, _ title: String, _ subtitle: String) -> NSView {
        let t = Ui.wrapping(title)
        t.font = Ui.font(5, bold: true)
        let text = Ui.stack(3, [t, Ui.mutedLabel(subtitle)])
        let row = NSStackView(views: [icon, text])
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 14
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    static func rowLabel(_ text: String) -> NSTextField {
        let l = Ui.label(text)
        l.textColor = Ui.muted
        l.alignment = .right
        return l
    }

    static func buttons(_ cancel: NSButton, _ ok: NSButton) -> NSView {
        let row = Ui.row(8, [cancel, ok])
        let holder = NSView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        row.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(row)
        NSLayoutConstraint.activate([
            row.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
            row.topAnchor.constraint(equalTo: holder.topAnchor),
            row.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
        ])
        return holder
    }

    static func textField(_ placeholder: String) -> NSTextField {
        let f = NSTextField(string: "")
        f.placeholderString = placeholder
        f.translatesAutoresizingMaskIntoConstraints = false
        f.setAccessibilityLabel(placeholder)
        return f
    }

    // ---- add a relative -----------------------------------------------------------

    final class AddRelative: DlgController, NSTextFieldDelegate {
        typealias Adder = (_ relation: String?, _ name: String, _ sex: String, _ fields: OrderedStrings, _ family: String?) throws -> Model.Outcome

        private struct FamilyChoice { let key: String?; let label: String }

        private let person: Model.Person?
        let banner = Banner()
        let given = RelativeDialogs.textField("Given names")
        let surname = RelativeDialogs.textField("Surname")
        let sex = NSPopUpButton(frame: .zero, pullsDown: false)
        let born = RelativeDialogs.textField("Date")
        let place = RelativeDialogs.textField("Birth place")
        let family = NSPopUpButton(frame: .zero, pullsDown: false)
        private var familyChoices: [FamilyChoice] = []
        private var grid: NSGridView!
        private var familyRow: NSGridRow?
        private var relationSwitch: NSSegmentedControl?
        private var addButton: ActionButton!
        private(set) var relation: String
        private var surnameTouched = false
        private let adder: Adder
        private let done: @MainActor (Model.Outcome) -> Void

        init(owner: NSWindow, images: Images, person: Model.Person?, relation preset0: String?, dates: String,
             adder: @escaping Adder, done: @escaping @MainActor (Model.Outcome) -> Void) {
            self.person = person
            self.adder = adder
            self.done = done
            var preset = preset0
            var presetFamily: String?
            if let p = preset, p.hasPrefix("child:") {
                presetFamily = String(p.dropFirst(6))
                preset = "child"
            }
            relation = preset ?? "child"
            super.init(owner: owner, title: person == nil ? "Add a person" : "Add a relative", size: NSSize(width: 600, height: 360))

            let icon: NSView = person == nil ? NSImageView(image: Icons.tinted("userPlus", 32, Ui.accent)) : Avatar(images, person!.summary, 44)
            let head = RelativeDialogs.header(icon, person == nil ? "Add a person" : "Add a relative of " + person!.summary.displayName,
                                              person == nil ? "A new person, not linked to anyone yet. Link relatives from their page."
                                                            : "A new person, linked to " + person!.summary.given + " in the right family.")

            sex.addItems(withTitles: ["Male", "Female", "Unknown"])
            sex.setAccessibilityLabel("Sex")
            for f in person?.families ?? [] {
                familyChoices.append(FamilyChoice(key: f.family, label: f.partner == nil
                    ? "Family " + f.family + " (no partner)" : "With " + f.partner!.displayName + " (" + f.family + ")"))
            }
            familyChoices.append(FamilyChoice(key: nil, label: "A new family (partner unknown)"))
            family.addItems(withTitles: familyChoices.map { $0.label })
            if let presetFamily, let i = familyChoices.firstIndex(where: { $0.key == presetFamily }) { family.selectItem(at: i) }
            family.target = self
            family.action = #selector(familyChanged)
            surname.delegate = self
            born.toolTip = "Dates as GEDCOM writes them:\n" + dates

            var rows: [[NSView]] = []
            if person != nil {
                let seg = NSSegmentedControl(labels: RelativeDialogs.relations.map { $0.label }, trackingMode: .selectOne,
                                             target: self, action: #selector(relationChanged))
                seg.selectedSegment = RelativeDialogs.relations.firstIndex { $0.code == relation } ?? 0
                seg.setAccessibilityLabel("Relation")
                relationSwitch = seg
                rows.append([RelativeDialogs.rowLabel("Relation"), seg])
            }
            rows.append([RelativeDialogs.rowLabel("Family"), family])
            let names = NSStackView(views: [given, surname])
            names.orientation = .horizontal
            names.distribution = .fillProportionally
            names.spacing = 8
            given.widthAnchor.constraint(equalTo: surname.widthAnchor, multiplier: 0.55 / 0.45).isActive = true
            rows.append([RelativeDialogs.rowLabel("Name"), names])
            rows.append([RelativeDialogs.rowLabel("Sex"), sex])
            born.widthAnchor.constraint(equalToConstant: 170).isActive = true
            let birth = NSStackView(views: [born, place])
            birth.orientation = .horizontal
            birth.spacing = 8
            rows.append([RelativeDialogs.rowLabel("Born"), birth])
            grid = NSGridView(views: rows)
            grid.rowSpacing = 10
            grid.columnSpacing = 12
            grid.column(at: 0).xPlacement = .trailing
            grid.rowAlignment = .firstBaseline
            grid.translatesAutoresizingMaskIntoConstraints = false
            familyRow = grid.row(at: person != nil ? 1 : 0)

            let cancel = Ui.button("Cancel") { [weak self] in self?.dispose() }
            cancel.keyEquivalent = "\u{1b}"
            addButton = Ui.button("Add") { [weak self] in self?.add() }
            addButton.keyEquivalent = "\r"

            let root = Ui.stack(14, [head, banner, grid, RelativeDialogs.buttons(cancel, addButton)])
            let content = NSView()
            Ui.pin(root, in: content, NSEdgeInsets(top: 18, left: 20, bottom: 16, right: 20))
            window!.contentView = content
            dlgWindow.onSave = { [weak self] in self?.add() }
            setRelation(relation)
            let h = content.fittingSize.height
            window!.setContentSize(NSSize(width: max(600, content.fittingSize.width), height: h))
        }

        required init?(coder: NSCoder) { fatalError() }

        override func focusFirst() { window?.makeFirstResponder(given) }

        @objc private func relationChanged() {
            guard let seg = relationSwitch else { return }
            setRelation(RelativeDialogs.relations[seg.selectedSegment].code)
        }

        @objc private func familyChanged() { suggest() }

        func controlTextDidChange(_ obj: Notification) {
            if (obj.object as? NSTextField) === surname { surnameTouched = true }
        }

        func setRelation(_ r: String) {
            relation = r
            guard let person else {
                familyRow?.isHidden = true
                sex.selectItem(at: 2)
                return
            }
            let choose = r == "child" && person.families.count > 1
            familyRow?.isHidden = !choose
            sex.selectItem(at: ["M", "F", "U"].firstIndex(of: RelativeDialogs.likelySex(r, person.summary.sex)) ?? 2)
            suggest()
        }

        private func suggest() {
            guard !surnameTouched, let person else { return }
            let fam = familyChoices[max(0, family.indexOfSelectedItem)].key
            surname.stringValue = RelativeDialogs.likelySurname(relation, person, fam)
        }

        /// What Add sends: the fields, the family, or a message why not.
        func request() -> (name: String, sex: String, fields: OrderedStrings, family: String?)? {
            var fields = OrderedStrings()
            if !born.stringValue.isBlank { fields["birth.date"] = born.stringValue.stripped }
            if !place.stringValue.isBlank { fields["birth.place"] = place.stringValue.stripped }
            if given.stringValue.isBlank && surname.stringValue.isBlank { return nil }
            let fam = relation == "child" && !(familyRow?.isHidden ?? true) ? familyChoices[max(0, family.indexOfSelectedItem)].key : nil
            return (RelativeDialogs.gedcomName(given.stringValue, surname.stringValue),
                    ["M", "F", "U"][max(0, sex.indexOfSelectedItem)], fields, fam)
        }

        func add() {
            guard addButton.isEnabled else { return }
            guard let r = request() else {
                banner.show(.error, "Give the new person a name (a given name, a surname, or both).")
                window?.makeFirstResponder(given)
                return
            }
            addButton.isEnabled = false
            addButton.title = "Adding…"
            let rel = person == nil ? nil : relation
            let adder = self.adder
            Bg.run({ try adder(rel, r.name, r.sex, r.fields, r.family) }, { [weak self] outcome in
                guard let self else { return }
                self.dispose()
                self.done(outcome)
            }, { [weak self] err in
                guard let self else { return }
                self.addButton.isEnabled = true
                self.addButton.title = "Add"
                self.banner.show(.error, Api.message(err))
            })
        }
    }

    // ---- link an existing person -------------------------------------------------------

    final class Link: DlgController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
        private struct As { let code: String; let label: String }

        let banner = Banner()
        let search = NSSearchField()
        let table = PeopleTable()
        let asPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        private var linkButton: ActionButton!
        private var choices: [As] = []
        private(set) var people: [Model.PersonSummary] = []
        private var generation = 0
        private var timer: Timer?
        private let images: Images
        private let selfKey: String
        private let searcher: (String) throws -> Model.People
        private let linker: (String, String) throws -> Model.Outcome
        private let done: @MainActor (Model.Outcome) -> Void

        init(owner: NSWindow, images: Images, person: Model.Person, search searcher: @escaping (String) throws -> Model.People,
             linker: @escaping (_ person: String, _ as: String) throws -> Model.Outcome, done: @escaping @MainActor (Model.Outcome) -> Void) {
            self.images = images
            self.selfKey = person.key
            self.searcher = searcher
            self.linker = linker
            self.done = done
            super.init(owner: owner, title: "Link an existing person", size: NSSize(width: 520, height: 520))
            let title = Ui.wrapping("Link someone to " + person.summary.displayName)
            title.font = Ui.font(5, bold: true)
            let head = Ui.stack(3, [title, Ui.mutedLabel("Choose a person already in the file and how they are related."), banner])

            search.placeholderString = "Search people"
            search.delegate = self
            search.translatesAutoresizingMaskIntoConstraints = false
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("person"))
            table.addTableColumn(column)
            table.headerView = nil
            table.style = .inset
            table.rowHeight = 46
            table.dataSource = self
            table.delegate = self
            table.onReturn = { [weak self] in self?.link() }
            let scroll = NSScrollView()
            scroll.documentView = table
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            scroll.translatesAutoresizingMaskIntoConstraints = false
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true

            choices.append(As(code: "children", label: "Child"))
            if person.families.count > 1 {
                for f in person.families {
                    choices.append(As(code: "families/" + f.family + "/children", label: "Child in the family "
                                      + (f.partner == nil ? f.family : "with " + f.partner!.displayName)))
                }
            }
            choices += [As(code: "spouses", label: "Partner"), As(code: "father", label: "Father"),
                        As(code: "mother", label: "Mother"), As(code: "siblings", label: "Sibling")]
            asPopup.addItems(withTitles: choices.map { $0.label })
            asPopup.setAccessibilityLabel("Link as")
            let asLabel = Ui.label("Link as")
            asLabel.textColor = Ui.muted
            let asRow = Ui.row(10, [asLabel, asPopup])

            let cancel = Ui.button("Cancel") { [weak self] in self?.dispose() }
            cancel.keyEquivalent = "\u{1b}"
            linkButton = Ui.button("Link") { [weak self] in self?.link() }
            linkButton.keyEquivalent = "\r"
            linkButton.isEnabled = false

            let root = Ui.stack(12, [head, search, scroll, asRow, RelativeDialogs.buttons(cancel, linkButton)])
            let content = NSView()
            Ui.pin(root, in: content, NSEdgeInsets(top: 18, left: 20, bottom: 16, right: 20))
            window!.contentView = content
            runSearch()
        }

        required init?(coder: NSCoder) { fatalError() }

        override func focusFirst() { window?.makeFirstResponder(search) }

        func controlTextDidChange(_ obj: Notification) {
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.runSearch() }
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.moveDown(_:)), !people.isEmpty {
                window?.makeFirstResponder(table)
                if table.selectedRow < 0 { table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
                return true
            }
            return false
        }

        private func runSearch() {
            generation += 1
            let gen = generation
            let q = search.stringValue
            let searcher = self.searcher, me = selfKey
            Bg.run({ try searcher(q) }, { [weak self] result in
                guard let self, gen == self.generation else { return }
                self.people = Array(result.people.filter { $0.key.caseInsensitiveCompare(me) != .orderedSame }.prefix(300))
                self.table.reloadData()
                self.linkButton.isEnabled = self.table.selectedRow >= 0
            }, { [weak self] err in self?.banner.show(.error, Api.message(err)) })
        }

        func numberOfRows(in tableView: NSTableView) -> Int { people.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let cell = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("PersonCell"), owner: nil) as? PersonCellView
                ?? PersonCellView(images: images)
            cell.identifier = NSUserInterfaceItemIdentifier("PersonCell")
            cell.show(people[row])
            return cell
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            linkButton.isEnabled = table.selectedRow >= 0
        }

        /// The person chosen and how, as `link` takes them.
        func request() -> (person: String, as: String)? {
            guard table.selectedRow >= 0, table.selectedRow < people.count else { return nil }
            return (people[table.selectedRow].key, choices[max(0, asPopup.indexOfSelectedItem)].code)
        }

        func select(_ key: String, as code: String) {
            if let i = people.firstIndex(where: { $0.key == key }) { table.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false) }
            if let j = choices.firstIndex(where: { $0.code == code }) { asPopup.selectItem(at: j) }
        }

        func link() {
            guard linkButton.isEnabled, let r = request() else { return }
            linkButton.isEnabled = false
            let linker = self.linker
            Bg.run({ try linker(r.person, r.as) }, { [weak self] outcome in
                guard let self else { return }
                self.dispose()
                self.done(outcome)
            }, { [weak self] err in
                guard let self else { return }
                self.linkButton.isEnabled = true
                self.banner.show(.error, Api.message(err))
            })
        }
    }
}
