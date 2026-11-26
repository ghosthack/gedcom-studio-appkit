import AppKit
import GedcomClient
import GedcomJSON

/// The edit form for a note, source or media record: a note's text, the
/// value of each line that can be edited, removing lines (with what lies
/// under them) and adding new ones at the end (`POST records/KEY/edit`).
///
/// Saving sends only what changed, with the values the form showed; a
/// conflict (`409`) moves the form onto the latest version, keeping the
/// user's own changes, or reloads it when lines were added or removed
/// meanwhile; a refusal (`422`) is shown with the line marked.
@MainActor
final class RecordEditDialog: DlgController {

    /// A line of the record as a row: `field` is nil for a line added here.
    private final class Line {
        var field: Model.RecordField?
        var row: NSView = NSView()
        var valueField: FormField?
        var valueArea: FormArea?
        var tag: NSComboBox?
        var remove: NSButton?
        var removed = false

        var key: String { "line:" + field!.ref }
        var hasValue: Bool { valueField != nil || valueArea != nil }
        var value: String {
            get { valueField?.stringValue ?? valueArea?.text ?? "" }
            set { if let valueField { valueField.stringValue = newValue } else { valueArea?.text = newValue } }
        }
        var valueView: (NSView & Outlinable)? { (valueField as (NSView & Outlinable)?) ?? valueArea }
        var focusView: NSView? { valueField ?? valueArea?.textView }
        func setValueName(_ n: String) {
            valueField?.setAccessibilityLabel(n)
            valueArea?.textView.setAccessibilityLabel(n)
        }
    }

    private static let lineError = try! NSRegularExpression(pattern: "^line ([0-9.]+)\\b.*", options: [.dotMatchesLineSeparators])

    private let kind: String
    private let saver: (JsonObject) throws -> JsonObject
    private let onSaved: @MainActor (JsonObject) -> Void
    let banner = Banner()
    let saveButton: ActionButton
    let cancelButton: ActionButton
    private let linesPanel = Ui.stack(0)
    private var lines: [Line] = []
    private var text: FormArea?
    private var session = EditSession(OrderedStrings())
    private var labelWidth: CGFloat = 130
    private var busy = false
    /// The version of the record the form shows (the latest after a conflict).
    private var shown: Model.RecordDetail

    init(owner: NSWindow, record r: Model.RecordDetail, save: @escaping (JsonObject) throws -> JsonObject,
         done: @escaping @MainActor (JsonObject) -> Void) {
        kind = r.kind
        saver = save
        onSaved = done
        shown = r
        saveButton = ActionButton({})
        cancelButton = ActionButton({})
        super.init(owner: owner, title: "Edit " + Place.Kinds.singular(r.kind).lowercased() + " " + r.key,
                   size: NSSize(width: 640, height: 480))
        saveButton.onClick = { [weak self] in self?.save() }
        cancelButton.onClick = { [weak self] in self?.cancelRequested() }
        saveButton.title = "Save"
        saveButton.bezelStyle = .rounded
        cancelButton.title = "Cancel"
        cancelButton.bezelStyle = .rounded
        dlgWindow.onSave = { [weak self] in self?.save() }

        let head = Dlg.head(Dlg.icon(Icons.forKind(r.kind), 30), r.title.isBlank ? r.key : r.title,
                            Place.Kinds.singular(r.kind) + " " + r.key
                                + ". Changes go to the daemon right away; save the file (⌘S) to write them.")
        let north = Ui.stack(12, [head, banner])

        let form = Ui.stack(0)
        if r.kind == "notes" {
            form.add(Dlg.header("Text", first: true))
            let t = FormArea(r.text, rows: min(12, max(3, lineCount(r.text) + 1)), name: "Note text")
            text = t
            form.add(t)
        }
        form.add(Dlg.header("Details", first: text == nil))
        form.add(linesPanel)
        build(r)
        let add = Dlg.addButton("Add line", "Add a line at the end: a tag (such as PUBL) and its value") { [weak self] in
            self?.addLine()
        }
        form.add(Dlg.indented(add, 0))

        let root = Dlg.frame(north, Dlg.scroll(form), Dlg.buttons(cancelButton, saveButton))
        window!.contentView = root
        root.layoutSubtreeIfNeeded()
        let wanted = north.fittingSize.height + form.fittingSize.height + 30 + 18 + 12 + 14 + 16 + 10
        fit(minWidth: 640, minHeight: 440, fraction: 0.86, content: root, wanted: wanted)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func focusFirst() {
        if let t = text { window?.makeFirstResponder(t.textView) }
        else if let f = lines.first(where: { $0.focusView != nil })?.focusView { window?.makeFirstResponder(f) }
    }

    /// (Re)builds the rows from the record, and what the form showed.
    private func build(_ r: Model.RecordDetail) {
        shown = r
        // one column for the values, however deep their lines
        labelWidth = 130
        for f in r.fields {
            labelWidth = max(labelWidth, Dlg.textWidth(f.label.isBlank ? f.tag : f.label) + CGFloat(f.depth) * 18 + 6)
        }
        labelWidth = min(labelWidth, 260)
        lines.removeAll()
        linesPanel.arrangedSubviews.forEach { $0.removeFromSuperview() }
        var seen = OrderedStrings()
        if text != nil { seen["text"] = r.text }
        for f in r.fields {
            let line = Line()
            line.field = f
            lines.append(line)
            if f.editable && f.link == nil { seen[line.key] = f.value }
            layoutLine(line)
        }
        session = EditSession(seen)
        nameLines()
    }

    private func layoutLine(_ line: Line) {
        let f = line.field!
        let label = Ui.label(f.label.isBlank ? f.tag : f.label)
        label.textColor = Ui.muted
        label.toolTip = f.tag
        let labelBox = FlippedView()
        labelBox.translatesAutoresizingMaskIntoConstraints = false
        label.translatesAutoresizingMaskIntoConstraints = false
        labelBox.addSubview(label)
        NSLayoutConstraint.activate([
            labelBox.widthAnchor.constraint(equalToConstant: labelWidth),
            label.leadingAnchor.constraint(equalTo: labelBox.leadingAnchor, constant: CGFloat(f.depth) * 18),
            label.trailingAnchor.constraint(lessThanOrEqualTo: labelBox.trailingAnchor),
            label.topAnchor.constraint(equalTo: labelBox.topAnchor),
            labelBox.bottomAnchor.constraint(equalTo: label.bottomAnchor),
        ])
        let shownView: NSView
        if f.link != nil || !f.editable {
            let v = Ui.paragraph(f.value)
            v.textColor = Ui.muted
            v.toolTip = f.link != nil ? "A link to " + f.link! + ": it can be removed, not changed here"
                : "Kept by the program; it can't be changed here"
            shownView = v
        } else if RecordEditDialog.multiline(f.tag, f.value) {
            let area = FormArea(f.value, rows: min(8, max(2, lineCount(f.value) + 1)), name: "")
            line.valueArea = area
            shownView = area
        } else {
            let field = FormField.make(f.value, placeholder: "", name: "")
            line.valueField = field
            shownView = field
        }
        shownView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let remove = Dlg.removeButton("Remove (with any lines under it)") { [weak self] in self?.remove(line) }
        line.remove = remove
        let row = Dlg.row(labelBox, [shownView, remove])
        line.row = row
        linesPanel.add(row)
    }

    private static func multiline(_ tag: String, _ value: String) -> Bool {
        value.contains("\n") || tag == "TEXT" || tag == "NOTE" || value.count > 90
    }

    /// Tags worth offering for a new line of this kind of record; any other can be typed.
    private func suggestedTags() -> [String] {
        switch kind {
        case "sources": return ["TITL", "AUTH", "PUBL", "ABBR", "TEXT", "NOTE", "REFN"]
        case "media": return ["TITL", "FILE", "FORM", "NOTE", "REFN"]
        default: return ["REFN", "RIN"]
        }
    }

    func addLine() {
        let line = Line()
        let combo = NSComboBox()
        combo.addItems(withObjectValues: suggestedTags())
        combo.isEditable = true
        combo.completes = true
        combo.stringValue = suggestedTags().first ?? ""
        combo.toolTip = "The line's GEDCOM tag, such as PUBL (publication) or NOTE"
        combo.translatesAutoresizingMaskIntoConstraints = false
        combo.widthAnchor.constraint(equalToConstant: 130).isActive = true
        line.tag = combo
        let value = FormField.make("", placeholder: "Value", name: "")
        line.valueField = value
        let remove = Dlg.removeButton("Remove") { [weak self] in self?.remove(line) }
        line.remove = remove
        let row = Dlg.row(combo, [value, remove])
        line.row = row
        lines.append(line)
        linesPanel.add(row)
        nameLines()
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.window?.makeFirstResponder(value)
                row.scrollToVisible(row.bounds.insetBy(dx: 0, dy: -20))
            }
        }
    }

    /// Accessible names: "Title", "Note 2", "Remove Author"; new lines "New line tag", "New line 2 value".
    private func nameLines() {
        var counts: [String: Int] = [:]
        for l in lines { counts[RecordEditDialog.lineName(l), default: 0] += 1 }
        var seen: [String: Int] = [:]
        for l in lines {
            let base = RecordEditDialog.lineName(l)
            seen[base, default: 0] += 1
            let name = counts[base]! > 1 ? base + " \(seen[base]!)" : base
            if l.hasValue { l.setValueName(l.field == nil ? name + " value" : name) }
            l.tag?.setAccessibilityLabel(name + " tag")
            l.remove?.setAccessibilityLabel("Remove " + name)
        }
    }

    private static func lineName(_ l: Line) -> String {
        guard let f = l.field else { return "New line" }
        return f.label.isBlank ? f.tag : f.label
    }

    private func remove(_ line: Line) {
        line.removed = true
        line.row.isHidden = true
        if let f = line.field {
            // what lies under it goes with it
            for l in lines where l.field != nil && l.field!.ref.hasPrefix(f.ref + ".") {
                l.removed = true
                l.row.isHidden = true
            }
        }
    }

    // ---- saving -----------------------------------------------------------------

    private func values() -> OrderedStrings {
        var out = OrderedStrings()
        if let text { out["text"] = text.text }
        for l in lines where l.field != nil && l.hasValue && !l.removed { out[l.key] = l.value }
        return out
    }

    private func underRemoved(_ line: Line) -> Bool {
        lines.contains { l in
            l !== line && l.removed && l.field != nil && line.field!.ref.hasPrefix(l.field!.ref + ".")
        }
    }

    func request() -> JsonObject {
        var body = JsonObject()
        let changes = session.changes(values())
        if changes.containsKey("text"), let text {
            body["seenText"] = .string(session.seen["text"] ?? "")
            body["text"] = .string(text.text)
        }
        var ops: [JsonValue] = []
        for l in lines {
            if let f = l.field {
                if l.removed {
                    if !underRemoved(l) { ops.append(.object(Json.obj("ref", f.ref, "seen", Json.obj("tag", f.tag), "remove", true))) }
                } else if changes.containsKey(l.key) {
                    ops.append(.object(Json.obj("ref", f.ref, "seen", Json.obj("value", session.seen[l.key] ?? ""),
                                                "set", Json.obj("value", l.value))))
                }
            } else {
                if l.removed { continue }
                let tag = (l.tag?.stringValue ?? "").stripped.uppercased()
                let value = l.value.stripped
                if tag.isEmpty && value.isEmpty { continue }
                ops.append(.object(Json.obj("add", tag, "set", Json.obj("value", value, "under", ""))))
            }
        }
        if !ops.isEmpty { body["lines"] = .array(ops) }
        return body
    }

    func save() {
        if busy { return }
        lines.forEach { $0.valueView?.outline = nil }
        let body = request()
        if body.isEmpty {
            dispose()
            return
        }
        setBusy(true)
        let saver = self.saver
        Bg.run({ try saver(body) }, { [weak self] reply in
            guard let self else { return }
            self.setBusy(false)
            self.dispose()
            self.onSaved(reply)
        }, { [weak self] e in self?.failed(e) })
    }

    private func failed(_ e: Error) {
        setBusy(false)
        let status = Api.status(e)
        if status == 409, let a = e as? DaemonClient.ApiException, a.body.bool("conflict") == true {
            rebase(Model.RecordDetail.from(a.body.object("record") ?? JsonObject()))
            return
        }
        if status == 422 {
            let msg = Api.message(e)
            let ns = msg as NSString
            if let m = RecordEditDialog.lineError.firstMatch(in: msg, range: NSRange(location: 0, length: ns.length)) {
                let ref = ns.substring(with: m.range(at: 1))
                for l in lines where l.field?.ref == ref {
                    l.valueView?.outline = "error"
                    if let f = l.focusView { window?.makeFirstResponder(f) }
                }
            }
            banner.show(.error, msg)
            return
        }
        banner.show(.error, "Couldn't save: " + Api.message(e)
                    + (status == 0 ? "\nYour edits are still in this form; try again once the daemon is back." : ""))
    }

    /// After a conflict: the latest version, keeping the user's changes when
    /// the lines are still the same ones; otherwise the form is reloaded.
    private func rebase(_ latest: Model.RecordDetail) {
        shown = latest
        let shape = lines.compactMap { $0.field.map { $0.ref + " " + $0.tag } }
        let latestShape = latest.fields.map { $0.ref + " " + $0.tag }
        if shape != latestShape {
            let added = lines.filter { $0.field == nil && !$0.removed }
            text?.text = latest.text
            build(latest)
            for l in added {
                lines.append(l)
                linesPanel.add(l.row)
            }
            nameLines()
            banner.show(.warning, "Someone changed this record while you were editing: lines were added or removed. "
                        + "Nothing was saved yet. The form now shows the latest version; your changes to existing lines weren't kept "
                        + "(new lines were). Make them again, then save.")
            return
        }
        var latestValues = OrderedStrings()
        if text != nil { latestValues["text"] = latest.text }
        for f in latest.fields where f.editable && f.link == nil { latestValues["line:" + f.ref] = f.value }
        var mine = OrderedStrings()
        if let text { mine["text"] = text.text }
        for l in lines where l.field != nil && l.hasValue { mine[l.key] = l.value }
        let rb = session.rebase(mine, latestValues)
        let clash = !rb.clashes.isEmpty
        if let text, let v = rb.values["text"], text.text != v { text.text = v }
        for l in lines where l.field != nil && l.hasValue {
            if let v = rb.values[l.key], v != l.value { l.value = v }
            if rb.changedElsewhere.contains(l.key) {
                if l.removed {
                    l.removed = false
                    l.row.isHidden = false
                }
                l.valueView?.outline = rb.clashes.contains(l.key) ? "error" : "warning"
            }
        }
        banner.show(.warning, "Someone changed this record while you were editing. Nothing was saved yet.\n"
                    + "The form now shows the latest values, with your own changes kept. "
                    + (clash ? "Lines marked in red were changed by you and by them; check them, then save again."
                        : "Lines marked in orange changed meanwhile; check them, then save again."))
    }

    private func setBusy(_ b: Bool) {
        busy = b
        saveButton.isEnabled = !b
        saveButton.title = b ? "Saving…" : "Save"
    }

    override func cancelRequested() {
        if busy { return }
        if !request().isEmpty {
            confirm("Discard changes", "Discard your changes to this record?", "Discard", "Keep editing") { [weak self] yes in
                if yes { self?.dispose() }
            }
            return
        }
        dispose()
    }

    /// The file changed elsewhere while the form is open: when this record's
    /// text or lines changed (`latest` is the record now, nil when unknown),
    /// say so, keeping the form.
    func externalChange(_ latest: Model.RecordDetail?) {
        if let latest, latest.text == shown.text, latest.fields == shown.fields { return }
        if !banner.isHidden { return }
        banner.show(.info, "This record was just changed elsewhere (another window, the shell or the web app). "
                    + "Your edits here are kept; saving checks them against the latest version and points out anything that clashes.")
    }
}
