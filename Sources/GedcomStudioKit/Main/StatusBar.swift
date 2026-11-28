import AppKit

/// The line at the bottom of the window: whether the daemon is there, and
/// what the current file holds.
@MainActor
final class StatusBar: NSView {
    let connection = Ui.label("")
    let file = Ui.label("")
    private let dot = Dot()

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        connection.font = Ui.font(-1.5)
        file.font = Ui.font(-1.5)
        connection.textColor = Ui.muted
        file.textColor = Ui.muted
        file.alignment = .right
        file.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        let rule = HairlineView()
        for v in [rule, dot, connection, file] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            rule.topAnchor.constraint(equalTo: topAnchor),
            rule.leadingAnchor.constraint(equalTo: leadingAnchor),
            rule.trailingAnchor.constraint(equalTo: trailingAnchor),
            dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8),
            connection.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 7),
            connection.centerYAnchor.constraint(equalTo: centerYAnchor),
            file.leadingAnchor.constraint(greaterThanOrEqualTo: connection.trailingAnchor, constant: 12),
            file.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            file.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: 24),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        Ui.chromeBackground.setFill()
        bounds.fill()
    }

    func connection(_ s: Connection.Status) {
        switch s.state {
        case .connected: dot.color = Ui.success
        case .reconnecting: dot.color = Ui.warning
        case .lost: dot.color = Ui.danger
        }
        connection.stringValue = s.text
        connection.toolTip = s.text
    }

    func file(_ info: Model.FileInfo?) {
        guard let info else {
            file.stringValue = ""
            return
        }
        var parts = ["\(info.people) people", "\(info.families) families"]
        if info.sources > 0 { parts.append(info.sources == 1 ? "1 source" : "\(info.sources) sources") }
        parts.append("GEDCOM " + info.gedcom + ", " + info.encoding)
        parts.append("revision \(info.revision)")
        if info.changedOnDisk { parts.append("changed on disk") }
        file.stringValue = parts.joined(separator: "  ·  ")
        file.toolTip = info.path
    }

    final class Dot: NSView {
        var color: NSColor = .gray { didSet { needsDisplay = true } }
        override func draw(_ dirtyRect: NSRect) {
            color.setFill()
            NSBezierPath(ovalIn: bounds).fill()
        }
    }
}

/// A short message floating at the bottom of the main area ("Added Ana
/// Bianchi as a child of…"), with an optional action, that goes away by itself.
@MainActor
final class Toast: NSView {
    private let icon = NSImageView()
    let text = Ui.wrapping("")
    private let action: ActionButton
    private var close: ActionButton!
    private var timer: Timer?
    private var onAction: (() -> Void)?
    private(set) var error = false

    override init(frame: NSRect) {
        action = ActionButton({})
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        action.bezelStyle = .accessoryBarAction
        action.isBordered = false
        action.contentTintColor = Ui.link
        action.onClick = { [weak self] in
            guard let self else { return }
            self.dismiss()
            self.onAction?()
        }
        close = Ui.toolButton("close", 12, "Dismiss") { [weak self] in self?.dismiss() }
        let buttons = Ui.row(2, [action, close])
        icon.translatesAutoresizingMaskIntoConstraints = false
        text.isSelectable = false
        for v in [icon, text, buttons] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        buttons.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            icon.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            text.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            text.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            text.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            buttons.leadingAnchor.constraint(equalTo: text.trailingAnchor, constant: 10),
            buttons.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            buttons.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 42),
        ])
        shadow = NSShadow()
        wantsLayer = true
        layer?.shadowOpacity = 0.18
        layer?.shadowRadius = 8
        layer?.shadowOffset = CGSize(width: 0, height: -3)
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError() }

    var message: String { text.stringValue }

    func show(_ message: String, error isError: Bool, action actionText: String? = nil, _ onAction: (() -> Void)? = nil) {
        error = isError
        self.onAction = onAction
        text.stringValue = message
        icon.image = Icons.tinted(isError ? "warning" : "check", 16, isError ? Ui.danger : Ui.success)
        action.title = actionText ?? ""
        action.isHidden = actionText == nil
        isHidden = false
        alphaValue = 1
        needsDisplay = true
        setAccessibilityLabel(message)
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        timer?.invalidate()
        let delay = isError ? 10.0 : min(12.0, 4.5 + Double(message.count) * 0.03)
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
    }

    func dismiss() {
        timer?.invalidate()
        isHidden = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        Ui.dynamic(.white, Ui.rgb(0x323236)).setFill()
        shape.fill()
        (error ? Ui.alpha(Ui.danger, 140) : Ui.hairline).setStroke()
        shape.stroke()
    }
}
