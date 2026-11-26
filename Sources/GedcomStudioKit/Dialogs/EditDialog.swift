import AppKit
import GedcomClient
import GedcomJSON

// ---- shared by the dialogs ------------------------------------------------------------

/// A window for a dialog: Escape cancels, ⌘S and ⌘↩ save (Java binds the same keys).
final class DlgWindow: NSWindow {
    var onCancel: (() -> Void)?
    var onSave: (() -> Void)?
    var onKey: ((NSEvent) -> Bool)?

    override func cancelOperation(_ sender: Any?) { onCancel?() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, let onSave, event.charactersIgnoringModifiers == "s" || event.keyCode == 36 {
            onSave()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if let onKey, onKey(event) { return }
        super.keyDown(with: event)
    }

    override var canBecomeKey: Bool { true }
}

/// What the dialogs share: a window shown as a sheet on the owner (Java's
/// `DOCUMENT_MODAL`), kept alive while it shows, and `onClose` when it goes.
@MainActor
class DlgController: NSWindowController, NSWindowDelegate {
    let ownerWindow: NSWindow
    var onClose: (() -> Void)?
    private(set) var closed = false
    private static var live: [ObjectIdentifier: DlgController] = [:]

    init(owner: NSWindow, title: String, size: NSSize, sheet: Bool = true) {
        self.ownerWindow = owner
        let style: NSWindow.StyleMask = sheet ? [.titled, .resizable] : [.titled, .closable, .resizable, .miniaturizable]
        let w = DlgWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: true)
        w.title = title
        w.isReleasedWhenClosed = false
        super.init(window: w)
        w.delegate = self
        w.onCancel = { [weak self] in self?.cancelRequested() }
    }

    required init?(coder: NSCoder) { fatalError() }

    var dlgWindow: DlgWindow { window as! DlgWindow }

    /// Shows the dialog as a sheet on the owner.
    func present() {
        DlgController.live[ObjectIdentifier(self)] = self
        guard let w = window else { return }
        if ownerWindow.isVisible { ownerWindow.beginSheet(w) } else { w.center(); w.makeKeyAndOrderFront(nil) }
        focusFirst()
    }

    /// Where the cursor goes when the dialog shows.
    func focusFirst() {}

    /// Whether the dialog is still open (Java's `isDisplayable`).
    var isDisplayable: Bool { !closed }

    /// Closes the dialog for good.
    func dispose() {
        guard !closed else { return }
        closed = true
        if let w = window {
            if let parent = w.sheetParent { parent.endSheet(w) } else { w.orderOut(nil) }
        }
        DlgController.live[ObjectIdentifier(self)] = nil
        onClose?()
    }

    /// Escape or the close box.
    func cancelRequested() { dispose() }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        cancelRequested()
        return false
    }

    /// Asks a question in a sheet on this dialog; `then(true)` for the first button.
    func confirm(_ message: String, _ info: String, _ yes: String, _ no: String, warning: Bool = true,
                 then: @escaping @MainActor (Bool) -> Void) {
        let a = NSAlert()
        a.messageText = message
        a.informativeText = info
        a.alertStyle = warning ? .warning : .informational
        a.addButton(withTitle: yes)
        a.addButton(withTitle: no)
        // the safe choice is the default, as in Java
        a.buttons[0].keyEquivalent = ""
        a.buttons[1].keyEquivalent = "\r"
        if let w = window, w.isVisible {
            a.beginSheetModal(for: w) { r in MainActor.assumeIsolated { then(r == .alertFirstButtonReturn) } }
        } else {
            then(a.runModal() == .alertFirstButtonReturn)
        }
    }

    /// Sets the window's size: at least `minWidth` wide, as tall as the content
    /// wants up to `maxHeight`.
    func fit(minWidth: CGFloat, minHeight: CGFloat, fraction: CGFloat, content: NSView, wanted: CGFloat) {
        let ownerHeight = ownerWindow.frame.height > 100 ? ownerWindow.frame.height : (NSScreen.main?.visibleFrame.height ?? 800)
        let cap = max(minHeight, ownerHeight * fraction)
        window?.setContentSize(NSSize(width: minWidth, height: min(wanted, cap)))
        window?.contentMinSize = NSSize(width: min(minWidth, 520), height: min(minHeight, 300))
    }
}

/// A form field that can be outlined (FlatLaf's `JComponent.outline`: error in
/// red, warning in orange).
protocol Outlinable: NSView {
    var outline: String? { get set }
}

private func applyOutline(_ v: NSView, _ outline: String?) {
    v.wantsLayer = true
    let color: NSColor? = outline == "error" ? Ui.danger : outline == "warning" ? Ui.warning : nil
    v.layer?.borderWidth = color == nil ? 0 : 2
    v.layer?.cornerRadius = 4
    v.effectiveAppearance.performAsCurrentDrawingAppearance { v.layer?.borderColor = color?.cgColor }
}

/// A one-line text field (outlinable) that shows a long value from its start.
final class FormField: NSTextField, Outlinable {
    var outline: String? { didSet { applyOutline(self, outline) } }

    static func make(_ value: String, placeholder: String, name: String) -> FormField {
        let f = FormField(string: value)
        f.placeholderString = placeholder
        f.setAccessibilityLabel(name)
        f.translatesAutoresizingMaskIntoConstraints = false
        f.lineBreakMode = .byTruncatingTail
        f.cell?.isScrollable = true
        f.cell?.wraps = false
        f.font = Ui.font(0)
        f.setContentHuggingPriority(.defaultLow, for: .horizontal)
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return f
    }
}

/// A text area in a scroll view, `rows` lines high (Java's `JTextArea` in a `JScrollPane`).
final class FormArea: NSScrollView, Outlinable {
    let textView: NSTextView
    var outline: String? { didSet { applyOutline(self, outline) } }

    init(_ value: String, rows: Int, name: String) {
        textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 40))
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        hasVerticalScroller = true
        autohidesScrollers = true
        borderType = .bezelBorder
        textView.isRichText = false
        textView.font = Ui.font(0)
        textView.string = value
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 2, height: 3)
        textView.allowsUndo = true
        // Tab moves on, as in a form
        textView.isFieldEditor = false
        textView.setAccessibilityLabel(name)
        documentView = textView
        let line = (textView.font?.boundingRectForFont.height ?? 16)
        heightAnchor.constraint(equalToConstant: CGFloat(rows) * line + 10).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    var text: String {
        get { textView.string }
        set {
            textView.string = newValue
            textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
        }
    }
}

/// Lines in `s` (Java's `String.lines().count()`).
func lineCount(_ s: String) -> Int {
    if s.isEmpty { return 0 }
    var lines = s.components(separatedBy: "\n")
    if lines.last == "" { lines.removeLast() }
    return lines.count
}

/// Dialog building blocks.
@MainActor
enum Dlg {
    /// The header of a dialog: an icon or face, a big title and a muted line.
    static func head(_ face: NSView?, _ title: String, _ subtitle: String) -> NSView {
        let t = Ui.wrapping(title)
        t.font = Ui.font(5, bold: true)
        let text = Ui.stack(3, [t, Ui.mutedLabel(subtitle)])
        let row = FlippedView()
        row.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(text)
        var cs = [text.trailingAnchor.constraint(equalTo: row.trailingAnchor),
                  text.centerYAnchor.constraint(equalTo: row.centerYAnchor),
                  text.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor),
                  row.bottomAnchor.constraint(greaterThanOrEqualTo: text.bottomAnchor)]
        if let face {
            face.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(face)
            cs += [face.leadingAnchor.constraint(equalTo: row.leadingAnchor),
                   face.topAnchor.constraint(equalTo: row.topAnchor),
                   row.bottomAnchor.constraint(greaterThanOrEqualTo: face.bottomAnchor),
                   text.leadingAnchor.constraint(equalTo: face.trailingAnchor, constant: 14)]
        } else {
            cs.append(text.leadingAnchor.constraint(equalTo: row.leadingAnchor))
        }
        // as tall as the taller of the face and the text, no taller
        for v in [face, text].compactMap({ $0 }) {
            let tight = row.bottomAnchor.constraint(equalTo: v.bottomAnchor)
            tight.priority = .defaultHigh
            cs.append(tight)
        }
        NSLayoutConstraint.activate(cs)
        row.setContentHuggingPriority(.required, for: .vertical)
        return row
    }

    /// An icon in the accent colour, as a view.
    static func icon(_ name: String, _ size: CGFloat) -> NSView {
        let iv = NSImageView(image: Icons.tinted(name, size, Ui.accent))
        Ui.fixedSize(iv, size, size)
        return iv
    }

    /// The small overline heading of a form section.
    static func header(_ title: String, first: Bool) -> NSView {
        let h = Ui.overline(title)
        let v = FlippedView()
        v.translatesAutoresizingMaskIntoConstraints = false
        Ui.pin(h, in: v, NSEdgeInsets(top: first ? 0 : 18, left: 0, bottom: 6, right: 0))
        return v
    }

    /// A borderless button with a "+" (Java's tool buttons "Add note", "Add event…").
    static func addButton(_ text: String, _ tooltip: String?, _ action: @escaping () -> Void) -> ActionButton {
        let b = ActionButton(action)
        b.title = text
        b.image = Icons.image("plus", 14)
        b.imagePosition = .imageLeading
        b.bezelStyle = .accessoryBarAction
        b.isBordered = false
        b.showsBorderOnlyWhileMouseInside = true
        b.contentTintColor = Ui.foreground
        b.toolTip = tooltip
        return b
    }

    static func removeButton(_ tooltip: String, _ action: @escaping () -> Void) -> ActionButton {
        let b = Ui.toolButton("close", 14, tooltip, action)
        b.refusesFirstResponder = false
        b.setContentHuggingPriority(.required, for: .horizontal)
        Ui.fixedSize(b, 24, 22)
        return b
    }

    /// Cancel and the default button, at the bottom right.
    static func buttons(_ cancel: NSButton, _ ok: NSButton) -> NSView {
        cancel.keyEquivalent = "\u{1b}"
        ok.keyEquivalent = "\r"
        let row = Ui.row(8, [cancel, ok])
        let v = FlippedView()
        v.translatesAutoresizingMaskIntoConstraints = false
        row.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(row)
        NSLayoutConstraint.activate([
            row.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            row.topAnchor.constraint(equalTo: v.topAnchor),
            row.bottomAnchor.constraint(equalTo: v.bottomAnchor),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: v.leadingAnchor),
        ])
        return v
    }

    /// A muted label of a form row, right-aligned in a column `width` wide.
    static func rowLabel(_ text: String, _ width: CGFloat) -> NSTextField {
        let l = Ui.label(text)
        l.alignment = .right
        l.textColor = Ui.muted
        l.toolTip = text
        l.translatesAutoresizingMaskIntoConstraints = false
        l.widthAnchor.constraint(equalToConstant: width).isActive = true
        return l
    }

    /// A form row: the label, then `cells` side by side (the first one that
    /// isn't fixed takes the room), and optionally `second` under them.
    static func row(_ label: NSView, _ cells: [NSView], second: NSView? = nil, labelGap: CGFloat = 12) -> FlippedView {
        let row = FlippedView()
        row.translatesAutoresizingMaskIntoConstraints = false
        let line = NSStackView(views: cells)
        line.orientation = .horizontal
        line.alignment = .top
        line.spacing = 8
        line.distribution = .fill
        line.translatesAutoresizingMaskIntoConstraints = false
        label.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(label)
        row.addSubview(line)
        var cs = [
            label.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            line.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: labelGap),
            line.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            line.topAnchor.constraint(equalTo: row.topAnchor, constant: 4),
        ]
        if let first = cells.first {
            let c = label.firstBaselineAnchor.constraint(equalTo: first.firstBaselineAnchor)
            c.priority = .defaultHigh
            cs.append(c)
            cs.append(label.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor, constant: 4))
        }
        if let second {
            second.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(second)
            cs += [second.leadingAnchor.constraint(equalTo: line.leadingAnchor),
                   second.trailingAnchor.constraint(equalTo: line.trailingAnchor, constant: -32),
                   second.topAnchor.constraint(equalTo: line.bottomAnchor, constant: 4),
                   row.bottomAnchor.constraint(equalTo: second.bottomAnchor, constant: 4)]
        } else {
            cs.append(row.bottomAnchor.constraint(equalTo: line.bottomAnchor, constant: 4))
        }
        cs.append(row.bottomAnchor.constraint(greaterThanOrEqualTo: label.bottomAnchor, constant: 4))
        NSLayoutConstraint.activate(cs)
        return row
    }

    /// A view indented to the field column.
    static func indented(_ v: NSView, _ left: CGFloat) -> NSView {
        let holder = FlippedView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        v.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: left),
            v.topAnchor.constraint(equalTo: holder.topAnchor, constant: 2),
            v.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
            v.trailingAnchor.constraint(lessThanOrEqualTo: holder.trailingAnchor),
        ])
        return holder
    }

    /// A vertical scroll view around `content`, which is as wide as the view.
    static func scroll(_ content: NSView) -> NSScrollView {
        let s = NSScrollView()
        s.translatesAutoresizingMaskIntoConstraints = false
        s.hasVerticalScroller = true
        s.autohidesScrollers = true
        s.drawsBackground = false
        s.borderType = .noBorder
        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        s.documentView = doc
        content.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(content)
        NSLayoutConstraint.activate([
            doc.leadingAnchor.constraint(equalTo: s.contentView.leadingAnchor),
            doc.trailingAnchor.constraint(equalTo: s.contentView.trailingAnchor),
            doc.topAnchor.constraint(equalTo: s.contentView.topAnchor),
            content.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -10),
            content.topAnchor.constraint(equalTo: doc.topAnchor),
            doc.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        return s
    }

    /// The dialog's frame: `north` (header and banner), the scrolling middle
    /// and `south` (buttons), with Java's 18/20/16/20 padding.
    static func frame(_ north: NSView, _ middle: NSView, _ south: NSView) -> NSView {
        let root = NSView()
        for v in [north, middle, south] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        NSLayoutConstraint.activate([
            north.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            north.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            north.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            middle.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            middle.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            middle.topAnchor.constraint(equalTo: north.bottomAnchor, constant: 12),
            south.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            south.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            south.topAnchor.constraint(equalTo: middle.bottomAnchor, constant: 14),
            south.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
        ])
        // the middle takes what height there is; the header and buttons keep theirs
        for v in [north, south] {
            v.setContentHuggingPriority(.required, for: .vertical)
            v.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        middle.setContentHuggingPriority(.defaultLow, for: .vertical)
        middle.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return root
    }

    /// The text width of `s` in the base font.
    static func textWidth(_ s: String) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: Ui.font(0)]).width)
    }

    /// Dates hint as a tooltip.
    static func datesTip(_ hint: String) -> String { "Dates as GEDCOM writes them:\n" + hint }
}

// ---- the edit form ------------------------------------------------------------------

/// The edit form for a person or a family: everything their page shows.
///
/// - **Name** (a person): given names, surname, suffix and sex from `GET
///   fields`, further names (given, surname, type) and nicknames;
/// - **Events**: one row per event, in the page's (date) order, each with
///   its type, date, place and, for facts, its value; rows can be removed
///   and "Add event…" appends one of the tags the record can have;
/// - **Notes**: each note as text; a shared note is only shown, and can be
///   unlinked.
///
/// Saving sends one `edit` with the changed name fields (`set`/`seen`) and
/// only the changed items of each list, each with the values the form
/// showed. A refused value (`422`) is shown at its row; a conflict (`409`)
/// moves the form onto the latest version, keeping the user's own changes
/// and marking what changed meanwhile, so the user can look and save again.
/// When a list changed shape meanwhile (an item added or removed elsewhere),
/// that list is reloaded instead, and the banner says so.
@MainActor
final class EditDialog: DlgController {

    /// What the form edits, read from a `PERSON` or a `FAMILY`. `names` and
    /// `nicknames` are nil for a family.
    struct Content: Equatable {
        var fields: OrderedStrings
        var events: [Model.Event]
        var notes: [Model.NoteItem]
        var names: [Model.OtherName]?
        var nicknames: [String]?

        static func of(_ p: Model.Person) -> Content {
            Content(fields: p.fields, events: p.events, notes: p.noteItems, names: p.otherNames, nicknames: p.nicknames)
        }

        static func of(_ f: Model.Family) -> Content {
            Content(fields: f.fields, events: f.events, notes: f.noteItems, names: nil, nicknames: nil)
        }

        /// The latest version in a reply (`person` or `family`).
        static func from(_ replyKey: String, _ m: JsonObject) -> Content {
            replyKey == "family" ? of(Model.Family.from(m)) : of(Model.Person.from(m))
        }
    }

    /// A name field's editor: reads and writes the value as the API spells it.
    private struct Editor {
        let def: Model.FieldDef
        let component: NSView
        let get: () -> String
        let set: (String) -> Void
    }

    /// One editable part of an item (an event's date): what it is typed in.
    private final class Part {
        let field: FormField?
        let area: FormArea?
        init(_ f: FormField) { field = f; area = nil }
        init(_ a: FormArea) { area = a; field = nil }
        var shown: NSView & Outlinable { (field as (NSView & Outlinable)?) ?? area! }
        var focus: NSView { field ?? area!.textView }
        func get() -> String { field?.stringValue ?? area!.text }
        func set(_ v: String) { if let field { field.stringValue = v } else { area!.text = v } }
        func setName(_ n: String) {
            field?.setAccessibilityLabel(n)
            area?.textView.setAccessibilityLabel(n)
        }
    }

    enum ListKind: String, CaseIterable {
        case events, notes, names
    }

    /// An event, a note or a further name, as a row of the form. `ref` is nil
    /// for an item added here; `session` holds what the form showed.
    private final class Item {
        let kind: ListKind
        let tag: String
        let label: String
        var ref: String?
        var details = false
        var shared: String?
        var session: EditSession
        var parts: [(String, Part)] = []
        var row: NSView = NSView()
        var remove: NSButton?
        /// The "+ Type" button while the type field is hidden.
        var revealType: ActionButton?
        var name = ""
        var removed = false

        init(_ kind: ListKind, _ tag: String, _ ref: String?, _ seen: OrderedStrings) {
            self.kind = kind
            self.tag = tag
            self.ref = ref
            switch kind {
            case .events: label = EventKinds.label(tag)
            case .notes: label = "Note"
            case .names: label = "Other name"
            }
            session = EditSession(seen)
        }

        func part(_ k: String) -> Part? { parts.first { $0.0 == k }?.1 }

        func values() -> OrderedStrings {
            var out = OrderedStrings()
            for (k, p) in parts { out[k] = p.get() }
            return out
        }

        var isNew: Bool { ref == nil }

        /// This item's entry in the request, or nil when there is nothing to send.
        func request() -> JsonObject? {
            if removed {
                if isNew { return nil }
                return Json.obj("ref", ref, "seen", session.seen.json, "remove", true)
            }
            if isNew {
                var set = OrderedStrings()
                for (k, v) in values() where !v.isBlank { set[k] = kind == .notes ? v : v.stripped }
                // an event with nothing in it still says it happened (`1 DEAT Y`)
                if set.isEmpty && kind != .events { return nil }
                return Json.obj("add", kind == .events ? tag : "", "set", set.json)
            }
            let r = session.request(values())
            if r.isEmpty { return nil }
            let set: JsonObject = kind == .notes ? Json.obj("text", part("text")!.get()) : r.set.json
            return Json.obj("ref", ref, "seen", r.seen.json, "set", set)
        }

        func mark(_ part: String, _ outline: String?) {
            guard let p = self.part(part) else { return }
            if outline != nil && part == "type", let b = revealType { b.onClick() }
            p.shown.outline = outline
        }

        func unmark() { parts.forEach { mark($0.0, nil) } }

        /// The part to focus first: the type an event needs, a fact's value, else the date.
        func first() -> Part? {
            if kind != .events { return parts.first?.1 }
            if EventKinds.needType.contains(tag) { return part("type") }
            if EventKinds.attribute(tag) { return part("value") }
            return part("date")
        }
    }

    private static let dateW: CGFloat = 130
    /// The type/value column's starting width; it grows with the place, the date doesn't.
    private static let typeW: CGFloat = 140
    private static let typeNameW: CGFloat = 110

    private let noun: String
    private let replyKey: String
    private let saver: (JsonObject) throws -> JsonObject
    private let onSaved: @MainActor (JsonObject) -> Void
    private let openRecord: (@MainActor (String) -> Void)?
    private let session: EditSession
    private let nameDefs: [Model.FieldDef]
    private let addable: [EventKinds.Group]
    private var editors: [(String, Editor)] = []
    private var items: [ListKind: [Item]] = [:]
    private var lists: [ListKind: Stack] = [:]
    private var seenNicknames: [String]?
    private var nicknames: FormField?
    let banner = Banner()
    let saveButton: ActionButton
    let cancelButton: ActionButton
    private var addEventButton: ActionButton!
    private let form = Ui.stack(0)
    private let datesHint: String
    private var labelWidth: CGFloat = 100
    private var busy = false
    /// The version of the record the form shows (the latest after a conflict).
    private var shown: Content

    /// - kind: "person" or "family", for messages
    /// - replyKey: where the reply carries the latest record: `person` or `family`
    /// - defs: the field definitions; the form uses the `name` group's
    /// - openRecord: opens a record's page (a shared note's)
    init(owner: NSWindow, title: String, subtitle: String, face: NSView, kind: String, replyKey: String,
         defs: [Model.FieldDef], dates: String, content: Content, save: @escaping (JsonObject) throws -> JsonObject,
         done: @escaping @MainActor (JsonObject) -> Void, openRecord: @escaping @MainActor (String) -> Void) {
        noun = kind
        self.replyKey = replyKey
        saver = save
        onSaved = done
        self.openRecord = openRecord
        datesHint = dates
        shown = content
        // a person's name fields; a family's `hidden` (`1 _HIDE Y`), its other fields being the events
        nameDefs = defs.filter { replyKey == "family" ? $0.key == "hidden" : $0.group == "name" }
        var nameFields = OrderedStrings()
        for d in nameDefs { nameFields[d.key] = content.fields[d.key] ?? "" }
        session = EditSession(nameFields)
        addable = replyKey == "family" ? EventKinds.family : EventKinds.person
        saveButton = ActionButton({})
        cancelButton = ActionButton({})
        super.init(owner: owner, title: title, size: NSSize(width: 760, height: 600))
        saveButton.onClick = { [weak self] in self?.save() }
        cancelButton.onClick = { [weak self] in self?.cancelRequested() }
        saveButton.title = "Save"
        saveButton.bezelStyle = .rounded
        cancelButton.title = "Cancel"
        cancelButton.bezelStyle = .rounded
        dlgWindow.onSave = { [weak self] in self?.save() }
        labelWidth = computeLabelWidth(content)
        for k in ListKind.allCases {
            items[k] = []
            lists[k] = Ui.stack(0)
        }

        let north = Ui.stack(12, [Dlg.head(face, title, subtitle), banner])
        buildForm(content)
        let scroll = Dlg.scroll(form)
        let root = Dlg.frame(north, scroll, Dlg.buttons(cancelButton, saveButton))
        window!.contentView = root
        root.layoutSubtreeIfNeeded()
        let wanted = north.fittingSize.height + form.fittingSize.height + 30 + 18 + 12 + 14 + 16 + 10
        fit(minWidth: 760, minHeight: 520, fraction: 0.86, content: root, wanted: wanted)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Wide enough for every label the form may show, so the fields line up.
    private func computeLabelWidth(_ content: Content) -> CGFloat {
        var w = Dlg.textWidth("Other name")
        for d in nameDefs { w = max(w, Dlg.textWidth(d.label)) }
        for e in content.events { w = max(w, Dlg.textWidth(EventKinds.label(e.tag))) }
        for g in addable { for tag in g.tags { w = max(w, Dlg.textWidth(EventKinds.label(tag))) } }
        w = max(w, Dlg.textWidth("Shared note"))
        return min(w + 4, 170)
    }

    override func focusFirst() {
        if let first = editors.first?.1.component ?? items[.events]?.first?.first()?.focus {
            window?.makeFirstResponder(first)
        }
    }

    // ---- the form -----------------------------------------------------------------

    private func buildForm(_ content: Content) {
        if let names = content.names {
            form.add(Dlg.header("Name", first: true))
            for d in nameDefs { form.add(fieldRow(d, content.fields)) }
            form.add(lists[.names]!)
            for n in names { _ = addName(n.ref, n.fields) }
            form.add(addLink("Add other name") { [weak self] in
                guard let self else { return }
                self.focusNew(self.addName(nil, OrderedStrings()))
            })
            let nicks = content.nicknames ?? []
            let field = FormField.make(nicks.joined(separator: ", "), placeholder: "Separate several with commas", name: "Nicknames")
            nicknames = field
            seenNicknames = nicks
            form.add(Dlg.row(Dlg.rowLabel("Nicknames", labelWidth), [field]))
        }

        if content.names == nil && !nameDefs.isEmpty {
            form.add(Dlg.header("Person pages", first: true))
            for d in nameDefs { form.add(fieldRow(d, content.fields)) }
        }
        form.add(Dlg.header("Events", first: content.names == nil && nameDefs.isEmpty))
        form.add(lists[.events]!)
        for e in content.events { _ = addEvent(e.tag, e.ref, e.fields, e.details) }
        addEventButton = Dlg.addButton("Add event…", "Add an event or a fact") { [weak self] in self?.showAddMenu() }
        addEventButton.setAccessibilityLabel("Add event")
        form.add(Dlg.indented(addEventButton, labelWidth + 12 - 6))

        form.add(Dlg.header("Notes", first: false))
        form.add(lists[.notes]!)
        for n in content.notes { _ = addNote(n.ref, n.text, n.shared) }
        form.add(addLink("Add note") { [weak self] in
            guard let self else { return }
            self.focusNew(self.addNote(nil, "", nil))
        })
        renameAll()
    }

    private func addLink(_ text: String, _ action: @escaping () -> Void) -> NSView {
        Dlg.indented(Dlg.addButton(text, nil, action), labelWidth + 12 - 6)
    }

    private func fieldRow(_ def: Model.FieldDef, _ fields: OrderedStrings) -> NSView {
        let ed = editor(def, fields[def.key] ?? "")
        let grow = def.kind != "sex" && def.kind != "yesno"
        var cells = [ed.component]
        if !grow {
            let spacer = NSView()
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            cells.append(spacer)
        }
        return Dlg.row(Dlg.rowLabel(def.label, labelWidth), cells)
    }

    private func editor(_ f: Model.FieldDef, _ value: String) -> Editor {
        let ed: Editor
        if f.kind == "sex" {
            let codes = ["M", "F", "U"]
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.addItems(withTitles: ["Male", "Female", "Unknown"])
            popup.translatesAutoresizingMaskIntoConstraints = false
            popup.setAccessibilityLabel(f.label)
            let index = { (v: String) in max(0, codes.firstIndex(of: v.isBlank ? "U" : v) ?? 0) }
            popup.selectItem(at: index(value))
            ed = Editor(def: f, component: popup, get: { codes[max(0, popup.indexOfSelectedItem)] },
                        set: { popup.selectItem(at: index($0)) })
        } else if f.kind == "yesno" {
            let box = NSButton(checkboxWithTitle: f.key == "hidden" ? "Hide this family on person pages" : f.label, target: nil, action: nil)
            box.translatesAutoresizingMaskIntoConstraints = false
            box.state = value == "yes" ? .on : .off
            box.setAccessibilityLabel(f.label)
            ed = Editor(def: f, component: box, get: { box.state == .on ? "yes" : "no" },
                        set: { box.state = $0 == "yes" ? .on : .off })
        } else {
            let field = FormField.make(value, placeholder: f.label, name: f.label)
            ed = Editor(def: f, component: field, get: { field.stringValue }, set: { field.stringValue = $0 })
        }
        editors.append((f.key, ed))
        return ed
    }

    private func editorFor(_ key: String) -> Editor? { editors.first { $0.0 == key }?.1 }

    /// A name field's value as the form shows it, and typing into it (for tests).
    func field(_ key: String) -> String? { editorFor(key)?.get() }
    func setField(_ key: String, _ value: String) { editorFor(key)?.set(value) }
    var bannerMessage: String? { banner.isHidden ? nil : banner.message }

    private static func sized(_ f: FormField, _ width: CGFloat) -> FormField {
        let c = f.widthAnchor.constraint(equalToConstant: width)
        c.priority = .defaultHigh
        c.isActive = true
        f.widthAnchor.constraint(greaterThanOrEqualToConstant: min(width, 80)).isActive = true
        return f
    }

    // ---- events -------------------------------------------------------------------

    private func addEvent(_ tag: String, _ ref: String?, _ fields: OrderedStrings, _ details: Bool) -> Item {
        var seen = OrderedStrings()
        for k in ["type", "date", "place", "value"] { seen[k] = fields[k] ?? "" }
        let it = Item(.events, tag, ref, seen)
        it.details = details
        let attribute = EventKinds.attribute(tag)
        let needsType = EventKinds.needType.contains(tag)
        let type = FormField.make(seen["type"]!, placeholder: needsType ? "Type (needed)" : "Type", name: "")
        type.toolTip = needsType ? "What it was: First communion, Eye colour…" : "What kind: a degree, a reason… (optional)"
        let date = EditDialog.sized(FormField.make(seen["date"]!, placeholder: "Date", name: ""), EditDialog.dateW)
        date.toolTip = Dlg.datesTip(datesHint)
        date.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        let place = FormField.make(seen["place"]!, placeholder: "Town, region, country", name: "")
        let value = FormField.make(seen["value"]!, placeholder: EventKinds.valueHint(tag), name: "")
        it.parts = [("type", Part(type)), ("date", Part(date)), ("place", Part(place)), ("value", Part(value))]

        // the first column says what: a fact's value, else the type; the other
        // one goes on a second line when it says something
        let primary = attribute && !needsType ? value : type
        let secondary = primary === value ? type : value
        let showSecondary = secondary === value ? attribute || !seen["value"]!.isBlank : !seen["type"]!.isBlank

        // an event with no type shows "+ Type" until asked, as the web app does;
        // the same holder in every row, so the columns line up row to row
        let first = Column()
        if primary === type && seen["type"]!.isBlank && !needsType { typeReveal(it, type, first) } else { first.set(primary) }
        let placeColumn = Column()
        placeColumn.set(place)
        let firstWidth = first.widthAnchor.constraint(equalTo: placeColumn.widthAnchor, multiplier: 0.8)
        firstWidth.priority = .defaultHigh
        let remove = Dlg.removeButton("Remove") { [weak self] in self?.removeItem(it) }
        it.remove = remove
        var second: NSView?
        if showSecondary {
            second = secondary
        } else if secondary === type {
            // a fact's type ("Occupation: Engineer", of what kind) is on request too
            let holder = Column()
            typeReveal(it, type, holder)
            second = holder
        }
        let row = Dlg.row(Dlg.rowLabel(it.label, labelWidth), [first, date, placeColumn, remove], second: second)
        firstWidth.isActive = true
        first.widthAnchor.constraint(greaterThanOrEqualToConstant: 60).isActive = true
        it.row = row
        items[.events]!.append(it)
        lists[.events]!.add(row)
        return it
    }

    /// A holder for one cell of a row, whose content can be swapped ("+ Type" → the field).
    private final class Column: FlippedView {
        override init(frame: NSRect) {
            super.init(frame: frame)
            translatesAutoresizingMaskIntoConstraints = false
            setContentHuggingPriority(.defaultLow, for: .horizontal)
            heightAnchor.constraint(greaterThanOrEqualToConstant: 22).isActive = true
        }
        required init?(coder: NSCoder) { fatalError() }

        /// Shows `v`, filling the column, or (`fill` false) at its left.
        func set(_ v: NSView, fill: Bool = true) {
            subviews.forEach { $0.removeFromSuperview() }
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
            var cs = [v.leadingAnchor.constraint(equalTo: leadingAnchor),
                      v.topAnchor.constraint(equalTo: topAnchor),
                      bottomAnchor.constraint(equalTo: v.bottomAnchor)]
            cs.append(fill ? v.trailingAnchor.constraint(equalTo: trailingAnchor) : v.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor))
            NSLayoutConstraint.activate(cs)
        }

        override var firstBaselineOffsetFromTop: CGFloat { subviews.first?.firstBaselineOffsetFromTop ?? 16 }
    }

    /// A "+ Type" button in the type's place; clicking it shows the field, focused.
    private func typeReveal(_ it: Item, _ type: FormField, _ holder: Column) {
        let add = ActionButton({})
        add.title = "Type"
        add.image = Icons.image("plus", 12)
        add.imagePosition = .imageLeading
        add.bezelStyle = .accessoryBarAction
        add.isBordered = false
        add.showsBorderOnlyWhileMouseInside = true
        add.contentTintColor = Ui.muted
        add.toolTip = "Add a type: a degree, a reason, what kind…"
        it.revealType = add
        add.onClick = { [weak self, weak it, weak holder] in
            guard let it, let holder else { return }
            holder.set(type)
            it.revealType = nil
            self?.window?.makeFirstResponder(type)
        }
        holder.set(add, fill: false)
    }

    private func showAddMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        var firstGroup = true
        for g in addable {
            if !firstGroup { menu.addItem(.separator()) }
            firstGroup = false
            let h = NSMenuItem(title: g.title, action: nil, keyEquivalent: "")
            h.isEnabled = false
            menu.addItem(h)
            for tag in g.tags {
                let item = MenuAction(EventKinds.menuLabel(tag)) { [weak self] in self?.addNewEvent(tag) }
                menu.addItem(item)
            }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: addEventButton.bounds.height + 4), in: addEventButton)
    }

    /// Appends a new, empty event of `tag` and puts the cursor in it.
    func addNewEvent(_ tag: String) {
        focusNew(addEvent(tag, nil, OrderedStrings(), false))
    }

    private func focusNew(_ it: Item) {
        renameAll()
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let f = it.first()?.focus else { return }
                self.window?.makeFirstResponder(f)
                it.row.scrollToVisible(it.row.bounds.insetBy(dx: 0, dy: -20))
            }
        }
    }

    private func removeItem(_ it: Item) {
        if it.kind == .events && it.details && !it.isNew {
            confirm("Remove " + it.label.lowercased() + "?", "This event also has notes or sources, which will be removed too.",
                    "Remove", "Keep it") { [weak self] yes in
                if yes { self?.doRemove(it) }
            }
            return
        }
        doRemove(it)
    }

    private func doRemove(_ it: Item) {
        it.removed = true
        it.row.isHidden = true
    }

    // ---- notes and names ---------------------------------------------------------

    private func addNote(_ ref: String?, _ text: String, _ shared: String?) -> Item {
        let it = Item(.notes, "NOTE", ref, ["text": text])
        it.shared = shared
        let remove = Dlg.removeButton(shared == nil ? "Remove" : "Unlink this shared note (the note itself stays)") { [weak self] in
            self?.removeItem(it)
        }
        it.remove = remove
        let content: NSView
        if shared == nil {
            let area = FormArea(text, rows: min(8, max(2, lineCount(text) + 1)), name: "")
            it.parts = [("text", Part(area))]
            content = area
        } else {
            let box = Card(arc: 10)
            box.insets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
            let hint = Ui.small("Shared note " + shared! + ", also used elsewhere: edit it on its own page.")
            hint.lineBreakMode = .byWordWrapping
            hint.maximumNumberOfLines = 0
            var hintRow: [NSView] = [hint]
            if openRecord != nil {
                hintRow.append(Ui.link("Open " + shared!) { [weak self] in self?.openShared(shared!) })
            }
            let h = Ui.row(8, hintRow)
            h.alignment = .firstBaseline
            box.setContent(Ui.stack(6, [Ui.paragraph(text), h]))
            content = box
        }
        content.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = Dlg.row(Dlg.rowLabel(shared == nil ? "Note" : "Shared note", labelWidth), [content, remove])
        it.row = row
        items[.notes]!.append(it)
        lists[.notes]!.add(row)
        return it
    }

    private func openShared(_ key: String) {
        cancel { [weak self] closed in
            if closed { self?.openRecord?(key) }
        }
    }

    private func addName(_ ref: String?, _ fields: OrderedStrings) -> Item {
        var seen = OrderedStrings()
        for k in ["given", "surname", "type"] { seen[k] = fields[k] ?? "" }
        let it = Item(.names, "NAME", ref, seen)
        let given = FormField.make(seen["given"]!, placeholder: "Given names", name: "")
        let surname = FormField.make(seen["surname"]!, placeholder: "Surname", name: "")
        let type = EditDialog.sized(FormField.make(seen["type"]!, placeholder: "Type", name: ""), EditDialog.typeNameW)
        type.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        type.toolTip = "aka, birth, married, maiden, immigrant…"
        it.parts = [("given", Part(given)), ("surname", Part(surname)), ("type", Part(type))]
        let remove = Dlg.removeButton("Remove") { [weak self] in self?.removeItem(it) }
        it.remove = remove
        let row = Dlg.row(Dlg.rowLabel("Other name", labelWidth), [given, surname, type, remove])
        given.widthAnchor.constraint(equalTo: surname.widthAnchor).isActive = true
        it.row = row
        items[.names]!.append(it)
        lists[.names]!.add(row)
        return it
    }

    /// Gives every row's fields their accessible names: "Residence 2 date",
    /// "Note", "Other name surname". Rows sharing a label are numbered.
    private func renameAll() {
        for kind in ListKind.allCases {
            let list = items[kind]!
            var counts: [String: Int] = [:]
            for it in list { counts[it.label, default: 0] += 1 }
            var seen: [String: Int] = [:]
            for it in list {
                seen[it.label, default: 0] += 1
                let n = seen[it.label]!
                it.name = counts[it.label]! > 1 ? it.label + " \(n)" : it.label
                for (k, p) in it.parts { p.setName(it.kind == .notes ? it.name : it.name + " " + k) }
                it.remove?.setAccessibilityLabel("Remove " + it.name)
                it.revealType?.setAccessibilityLabel("Add type to " + it.name)
            }
        }
    }

    // ---- saving -----------------------------------------------------------------------

    private func values() -> OrderedStrings {
        var out = OrderedStrings()
        for (k, e) in editors { out[k] = e.get() }
        return out
    }

    private func nicknameList() -> [String] {
        guard let nicknames else { return [] }
        return nicknames.stringValue.components(separatedBy: ",").map { $0.stripped }.filter { !$0.isEmpty }
    }

    /// The whole request: changed name fields and the changed items of each list.
    func request() -> JsonObject {
        var body = JsonObject()
        let r = session.request(values())
        if !r.isEmpty {
            body["set"] = .object(r.set.json)
            body["seen"] = .object(r.seen.json)
        }
        for kind in ListKind.allCases {
            let ops = items[kind]!.compactMap { $0.request() }
            if !ops.isEmpty { body[kind.rawValue] = .array(ops.map { .object($0) }) }
        }
        if nicknames != nil, let seen = seenNicknames, nicknameList() != seen {
            body["nicknames"] = .object(Json.obj("seen", seen, "set", nicknameList()))
        }
        return body
    }

    private func changed() -> Bool { !request().isEmpty }

    private func unmarkAll() {
        for (_, e) in editors { (e.component as? Outlinable)?.outline = nil }
        items.values.forEach { $0.forEach { $0.unmark() } }
        nicknames?.outline = nil
    }

    func save() {
        if busy { return }
        unmarkAll()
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
            rebase(a.message, Content.from(replyKey, a.body.object(replyKey) ?? JsonObject()))
            return
        }
        if status == 422 {
            showRefusal(Api.message(e))
            return
        }
        banner.show(.error, "Couldn't save: " + Api.message(e)
                    + (status == 0 ? "\nYour edits are still in this form; try again once the daemon is back." : ""))
    }

    // ---- refusals -------------------------------------------------------------------

    /// `RESI:1.date: …`, `EVEN: an event needs a type…`, `NAME:1.given: …`.
    private static let itemError = try! NSRegularExpression(pattern: "^([A-Z_][A-Z0-9_]*)(?::(\\d+))?(?:\\.(\\w+))?:\\s*(.*)$",
                                                            options: [.dotMatchesLineSeparators])

    /// Shows a refused edit (`422`) in the banner, marking the field it is about.
    func showRefusal(_ message: String?) {
        let msg = message ?? ""
        if let key = EditSession.fieldOf(message, Set(editors.map { $0.0 })), let ed = editorFor(key) {
            let rest = msg[msg.index(after: msg.firstIndex(of: ":")!)...]
            banner.show(.error, ed.def.label + ": " + String(rest).stripped)
            (ed.component as? Outlinable)?.outline = "error"
            window?.makeFirstResponder(ed.component)
            return
        }
        let ns = msg as NSString
        if let m = EditDialog.itemError.firstMatch(in: msg, range: NSRange(location: 0, length: ns.length)) {
            func group(_ i: Int) -> String? { m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i)) }
            if let it = itemFor(group(1)!, group(2)) {
                let part = group(3) ?? (it.kind == .events && EventKinds.needType.contains(it.tag) ? "type" : nil)
                banner.show(.error, it.name + (part == nil || it.kind == .notes ? "" : " " + part!) + ": " + (group(4) ?? ""))
                let p = part == nil ? it.first() : it.part(part!)
                if let part { it.mark(part, "error") }
                if let p {
                    window?.makeFirstResponder(p.focus)
                    it.row.scrollToVisible(it.row.bounds)
                }
                return
            }
        }
        banner.show(.error, msg)
    }

    /// The row a message names: `RESI:1` by its ref, a bare `EVEN` the first new one.
    private func itemFor(_ tag: String, _ index: String?) -> Item? {
        for kind in ListKind.allCases {
            for it in items[kind]! where !it.removed {
                if let index, tag + ":" + index == it.ref { return it }
                if index == nil && it.isNew && it.tag == tag { return it }
            }
        }
        return nil
    }

    // ---- conflicts ------------------------------------------------------------------

    /// Moves the form onto `latest`, keeping the user's own changes, and says what happened.
    private func rebase(_ server: String?, _ latest: Content) {
        shown = latest
        var marked: [String] = []
        var clash = false
        var nameFields = OrderedStrings()
        for d in nameDefs { nameFields[d.key] = latest.fields[d.key] ?? "" }
        let rb = session.rebase(values(), nameFields)
        for (k, v) in rb.values { editorFor(k)?.set(v) }
        for k in rb.changedElsewhere {
            guard let ed = editorFor(k) else { continue }
            let c = rb.clashes.contains(k)
            clash = clash || c
            (ed.component as? Outlinable)?.outline = c ? "error" : "warning"
            ed.component.toolTip = "Changed elsewhere meanwhile; now “" + (nameFields[k] ?? "") + "”"
            marked.append(ed.def.label)
        }

        var reloaded: [String] = []
        var latestLists: [(ListKind, [(String, OrderedStrings)])] = [
            (.events, latest.events.map { ($0.ref, $0.fields) }),
            (.notes, latest.notes.map { ($0.ref, ["text": $0.text]) }),
        ]
        if let names = latest.names { latestLists.append((.names, names.map { ($0.ref, $0.fields) })) }
        for (kind, theirs) in latestLists {
            let list = items[kind]!
            let mine = Set(list.compactMap { $0.ref })
            let theirKeys = theirs.map { $0.0 }
            if mine != Set(theirKeys) || mine.count != theirKeys.count {
                reload(kind, latest)
                reloaded.append(kind.rawValue)
                continue
            }
            for it in list where !it.isNew {
                guard let fields = theirs.first(where: { $0.0 == it.ref })?.1 else { continue }
                var latestParts = OrderedStrings()
                for (k, _) in it.parts { latestParts[k] = fields[k] ?? "" }
                if it.shared != nil { continue }
                let r = it.session.rebase(it.values(), latestParts)
                for (k, v) in r.values { if let p = it.part(k), p.get() != v { p.set(v) } }
                if !r.changedElsewhere.isEmpty && it.removed {
                    // changed meanwhile: show it again rather than remove what nobody here saw
                    it.removed = false
                    it.row.isHidden = false
                }
                for k in r.changedElsewhere {
                    let c = r.clashes.contains(k)
                    clash = clash || c
                    it.mark(k, c ? "error" : "warning")
                    marked.append(it.name)
                }
            }
        }
        if let nicknames, let latestNicks = latest.nicknames, let seen = seenNicknames, latestNicks != seen {
            let userChanged = nicknameList() != seen
            let c = userChanged && nicknameList() != latestNicks
            if !userChanged { nicknames.stringValue = latestNicks.joined(separator: ", ") }
            clash = clash || c
            nicknames.outline = c ? "error" : "warning"
            marked.append("Nicknames")
        }
        if nicknames != nil, let latestNicks = latest.nicknames { seenNicknames = latestNicks }
        renameAll()
        banner.show(.warning, EditDialog.conflictMessage(noun, server, clash, reloaded))
    }

    /// Replaces a list's rows by the latest ones, keeping the rows added here.
    private func reload(_ kind: ListKind, _ latest: Content) {
        let added = items[kind]!.filter { $0.isNew && !$0.removed }
        items[kind] = []
        let stack = lists[kind]!
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switch kind {
        case .events: latest.events.forEach { _ = addEvent($0.tag, $0.ref, $0.fields, $0.details) }
        case .notes: latest.notes.forEach { _ = addNote($0.ref, $0.text, $0.shared) }
        case .names: (latest.names ?? []).forEach { _ = addName($0.ref, $0.fields) }
        }
        for it in added {
            items[kind]!.append(it)
            stack.add(it.row)
        }
    }

    static func conflictMessage(_ noun: String, _ server: String?, _ clash: Bool, _ reloaded: [String]) -> String {
        let what = (server ?? "").replacingOccurrences(of: "changed elsewhere meanwhile: ", with: "")
            .replacingOccurrences(of: "; nothing was applied", with: "")
        var sb = "Someone changed this " + noun + " while you were editing"
        if !what.isBlank { sb += " (" + what + ")" }
        sb += ". Nothing was saved yet.\n"
        sb += "The form now shows the latest values, with your own changes kept. "
        sb += clash ? "Fields marked in red were changed by you and by them; check them, then save again."
            : "Fields marked in orange changed meanwhile; check them, then save again."
        if !reloaded.isEmpty {
            sb += "\nThe " + reloaded.joined(separator: " and ") + (reloaded.count == 1 ? " list" : " lists")
                + " gained or lost items meanwhile, so it was reloaded: your changes to existing "
                + reloaded.joined(separator: " and ") + " weren't kept (new ones were). Make them again, then save."
        }
        return sb
    }

    private func setBusy(_ b: Bool) {
        busy = b
        saveButton.isEnabled = !b
        saveButton.title = b ? "Saving…" : "Save"
    }

    override func cancelRequested() { cancel { _ in } }

    /// Closes the form, asking first if that would lose changes; `then(false)`
    /// if the user kept editing.
    private func cancel(_ then: @escaping @MainActor (Bool) -> Void) {
        if busy { then(false); return }
        if changed() {
            confirm("Discard changes", "Discard your changes to this " + noun + "?", "Discard", "Keep editing") { [weak self] yes in
                if yes { self?.dispose() }
                then(yes)
            }
            return
        }
        dispose()
        then(true)
    }

    /// The file changed elsewhere while the form is open: when what the form
    /// shows changed (`latest` is the record now, nil when unknown), say so,
    /// keeping the form; edits to other records aren't this form's business.
    func externalChange(_ latest: Content?) {
        if let latest, latest == shown { return }
        if !banner.isHidden { return }
        banner.show(.info, "This " + noun + " was just changed elsewhere (another window, the shell or the web app). "
                    + "Your edits here are kept; saving checks them against the latest version and points out anything that clashes.")
    }

    static func face(_ images: Images, _ p: Model.PersonSummary) -> NSView {
        Avatar(images, p, 44)
    }
}

/// A menu item that runs a closure.
final class MenuAction: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func fire() { run() }
}
