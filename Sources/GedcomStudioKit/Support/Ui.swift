import AppKit

/// The app's visual vocabulary: colours that resolve for the current
/// appearance at draw time (so a theme switch needs no bookkeeping), a type
/// scale, and the few building blocks pages are made of. Port of `Ui.java`;
/// FlatLaf's colours become dynamic `NSColor`s and Swing panels become views
/// laid out with Auto Layout.
@MainActor
public enum Ui {

    // ---- spacing ----------------------------------------------------------------

    nonisolated public static let gap: CGFloat = 8
    nonisolated public static let pagePad: CGFloat = 28

    // ---- colours ----------------------------------------------------------------

    /// Whether `appearance` (the current drawing one by default) is dark.
    nonisolated static func isDark(_ appearance: NSAppearance = NSAppearance.currentDrawing()) -> Bool {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    /// Whether the app shows the dark appearance now.
    static func dark() -> Bool { isDark(NSApp.effectiveAppearance) }

    /// A colour with a light and a dark value.
    nonisolated static func dynamic(_ light: NSColor, _ dark: NSColor) -> NSColor {
        NSColor(name: nil) { isDark($0) ? dark : light }
    }

    nonisolated static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    /// `a` blended toward `b` by `t`, resolved per appearance.
    nonisolated static func mix(_ a: NSColor, _ b: NSColor, _ t: CGFloat) -> NSColor {
        NSColor(name: nil) { appearance in
            var out = NSColor.black
            appearance.performAsCurrentDrawingAppearance {
                let x = a.usingColorSpace(.sRGB) ?? .black, y = b.usingColorSpace(.sRGB) ?? .black
                out = NSColor(srgbRed: x.redComponent * (1 - t) + y.redComponent * t,
                              green: x.greenComponent * (1 - t) + y.greenComponent * t,
                              blue: x.blueComponent * (1 - t) + y.blueComponent * t, alpha: 1)
            }
            return out
        }
    }

    /// `c` with an alpha out of 255, as Java's `new Color(r, g, b, alpha)`.
    nonisolated static func alpha(_ c: NSColor, _ alpha: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            var out = NSColor.clear
            appearance.performAsCurrentDrawingAppearance { out = c.withAlphaComponent(CGFloat(alpha) / 255) }
            return out
        }
    }

    /// An alpha that differs between light and dark.
    nonisolated static func alpha(_ c: NSColor, light: Int, dark: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            var out = NSColor.clear
            appearance.performAsCurrentDrawingAppearance {
                out = c.withAlphaComponent(CGFloat(isDark(appearance) ? dark : light) / 255)
            }
            return out
        }
    }

    nonisolated static var foreground: NSColor { .labelColor }

    /// Secondary text: dates, places, keys.
    nonisolated static let muted: NSColor = NSColor(name: nil) { a in
        isDark(a) ? mixRGB(0x1F1F21, 0xDFDFE3, 0.58) : mixRGB(0xFFFFFF, 0x1D1D1F, 0.52)
    }

    nonisolated private static func mixRGB(_ a: UInt32, _ b: UInt32, _ t: CGFloat) -> NSColor {
        func ch(_ v: UInt32, _ s: UInt32) -> CGFloat { CGFloat((v >> s) & 0xFF) }
        return NSColor(srgbRed: (ch(a, 16) * (1 - t) + ch(b, 16) * t) / 255, green: (ch(a, 8) * (1 - t) + ch(b, 8) * t) / 255,
                       blue: (ch(a, 0) * (1 - t) + ch(b, 0) * t) / 255, alpha: 1)
    }

    /// The main area's background (a document surface).
    nonisolated static let pageBackground = dynamic(.white, rgb(0x1F1F21))
    /// The sidebar and toolbar: the window's own grey.
    nonisolated static var chromeBackground: NSColor { .windowBackgroundColor }
    nonisolated static let card = dynamic(rgb(0xF6F6F8), rgb(0x2A2A2D))
    nonisolated static let cardHover = dynamic(rgb(0xEDEDF1), rgb(0x343438))
    nonisolated static let hairline = dynamic(rgb(0xE2E2E6), rgb(0x3A3A3E))
    nonisolated static var accent: NSColor { .controlAccentColor }
    nonisolated static let link = dynamic(rgb(0x0868D8), rgb(0x5AA9FF))
    nonisolated static let danger = dynamic(rgb(0xD93025), rgb(0xFF6B61))
    nonisolated static let warning = dynamic(rgb(0xB86E00), rgb(0xFFB340))
    nonisolated static let success = dynamic(rgb(0x1E9E46), rgb(0x4CD36B))

    /// A soft tint per sex for chart boxes and avatars: blue, rose, grey.
    nonisolated static func sexColor(_ sex: String?) -> NSColor {
        switch sex ?? "" {
        case "M": return dynamic(rgb(0x4A8BD0), rgb(0x5B9BD5))
        case "F": return dynamic(rgb(0xD9668A), rgb(0xE07A9A))
        default: return dynamic(rgb(0x9A9AA0), rgb(0x8E8E93))
        }
    }

    nonisolated static let avatarPalette: [UInt32] = [0x5B8DEF, 0xE0795F, 0x4FAE8B, 0xB07CD8, 0xE2A23B, 0x4FA6C2, 0xD8679A, 0x7A8C5B]

    /// A pleasant, stable colour for a person's initials (Java's `String.hashCode`,
    /// so a person has the same colour in both apps).
    nonisolated static func avatarColor(_ seed: String?) -> NSColor {
        rgb(avatarPalette[avatarIndex(seed)])
    }

    nonisolated static func avatarIndex(_ seed: String?) -> Int {
        let h = javaHash(seed ?? "")
        let n = Int32(avatarPalette.count)
        return Int(((h % n) + n) % n)
    }

    /// `String.hashCode()`: s[0]·31^(n−1) + … over UTF-16 units, wrapping.
    nonisolated static func javaHash(_ s: String) -> Int32 {
        var h: Int32 = 0
        for u in s.utf16 { h = h &* 31 &+ Int32(u) }
        return h
    }

    // ---- type -------------------------------------------------------------------

    nonisolated static var baseSize: CGFloat { NSFont.systemFontSize }

    nonisolated static func font(_ delta: CGFloat, bold: Bool = false) -> NSFont {
        bold ? .boldSystemFont(ofSize: baseSize + delta) : .systemFont(ofSize: baseSize + delta)
    }

    static func label(_ text: String) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.lineBreakMode = .byTruncatingTail
        l.textColor = foreground
        l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return l
    }

    static func title(_ text: String) -> NSTextField {
        let l = wrapping(text)
        l.font = font(13, bold: true)
        return l
    }

    static func heading(_ text: String) -> NSTextField {
        let l = label(text)
        l.font = font(2, bold: true)
        return l
    }

    /// The small caps-like label above a card ("PARENTS").
    static func overline(_ text: String) -> NSTextField {
        let l = label(text.uppercased())
        l.font = font(-2, bold: true)
        l.textColor = muted
        return l
    }

    static func mutedLabel(_ text: String) -> NSTextField {
        let l = wrapping(text)
        l.textColor = muted
        return l
    }

    static func small(_ text: String) -> NSTextField {
        let l = label(text)
        l.font = font(-1.5)
        l.textColor = muted
        return l
    }

    /// Text that wraps to its width.
    static func wrapping(_ text: String) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: text)
        l.textColor = foreground
        l.font = font(0)
        l.isSelectable = false
        l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return l
    }

    /// Wrapping, selectable text for notes: looks like a label.
    static func paragraph(_ text: String) -> NSTextField {
        let l = wrapping(text)
        l.isSelectable = true
        return l
    }

    // ---- links and buttons ----------------------------------------------------------

    /// A text link: accent coloured, underlined on hover.
    static func link(_ text: String, _ action: @escaping () -> Void) -> LinkLabel {
        LinkLabel(text, action)
    }

    /// A borderless toolbar-style button with an icon (FlatLaf's `toolBarButton`).
    static func toolButton(_ icon: String?, _ size: CGFloat = 16, _ tooltip: String?, _ action: @escaping () -> Void) -> ActionButton {
        let b = ActionButton(action)
        b.bezelStyle = .accessoryBarAction
        b.isBordered = false
        b.showsBorderOnlyWhileMouseInside = true
        if let icon { b.image = Icons.image(icon, size) }
        b.imagePosition = .imageOnly
        b.toolTip = tooltip
        b.title = ""
        b.refusesFirstResponder = true
        b.contentTintColor = foreground
        return b
    }

    /// A normal push button, optionally with an icon.
    static func button(_ text: String, _ icon: String? = nil, _ action: @escaping () -> Void) -> ActionButton {
        let b = ActionButton(action)
        b.title = text
        b.bezelStyle = .rounded
        if let icon {
            b.image = Icons.image(icon, 16)
            b.imagePosition = .imageLeading
        }
        return b
    }

    // ---- containers -------------------------------------------------------------------

    /// A vertical stack of views, each as wide as the stack.
    static func stack(_ gap: CGFloat, _ views: [NSView] = []) -> Stack {
        let s = Stack(gap)
        views.forEach { s.add($0) }
        return s
    }

    /// Views side by side, from the left, vertically centred.
    static func row(_ gap: CGFloat, _ views: [NSView]) -> NSStackView {
        let s = NSStackView()
        s.orientation = .horizontal
        s.alignment = .centerY
        s.spacing = gap
        s.distribution = .gravityAreas
        // icons keep their size; the text takes what is left
        for v in views where v is NSImageView || v is NSButton {
            v.setContentHuggingPriority(.required, for: .horizontal)
        }
        // from the left, even when the row is stretched wider than its views
        s.setViews(views, in: .leading)
        s.setHuggingPriority(.defaultHigh, for: .horizontal)
        return s
    }

    /// A card with a small heading over its content.
    static func section(_ heading: String, _ icon: String?, _ content: NSView) -> Card {
        let card = Card()
        let h = overline(heading)
        let top: NSView
        if let icon {
            let iv = NSImageView(image: Icons.tinted(icon, 14, muted))
            top = row(6, [iv, h])
        } else {
            top = h
        }
        let s = stack(10)
        s.add(top, fill: false)
        s.add(content)
        card.setContent(s)
        return card
    }

    /// A pill-shaped tag ("aka Mary Ross").
    static func chip(_ text: String) -> NSView {
        let l = label(text)
        l.font = font(-1)
        let pill = Pill()
        pill.addSubview(l)
        l.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            l.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 10),
            l.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -10),
            l.topAnchor.constraint(equalTo: pill.topAnchor, constant: 3),
            l.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -3),
        ])
        return pill
    }

    /// Pins `view` inside `container` with `insets`.
    static func pin(_ view: NSView, in container: NSView, _ insets: NSEdgeInsets = NSEdgeInsets()) {
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: insets.left),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -insets.right),
            view.topAnchor.constraint(equalTo: container.topAnchor, constant: insets.top),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -insets.bottom),
        ])
    }

    static func fixedSize(_ view: NSView, _ w: CGFloat, _ h: CGFloat) {
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalToConstant: w).isActive = true
        view.heightAnchor.constraint(equalToConstant: h).isActive = true
    }

    /// A page's scroll view: content as wide as the view, centred and capped at
    /// a comfortable reading width (Java's `Ui.Page` in a `JScrollPane`).
    static func page(_ content: NSView, maxWidth: CGFloat, top: CGFloat = pagePad - 4) -> PageScrollView {
        PageScrollView(content, maxWidth: maxWidth, top: top)
    }
}

// ---- views ---------------------------------------------------------------------------

/// A view whose origin is at the top left, like Swing's.
public class FlippedView: NSView {
    public override var isFlipped: Bool { true }
}

/// A vertical stack whose children are as wide as it is.
public final class Stack: NSStackView {
    init(_ gap: CGFloat) {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = gap
        translatesAutoresizingMaskIntoConstraints = false
        setHuggingPriority(.defaultHigh, for: .vertical)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Adds `view`, stretched to the stack's width unless `fill` is false.
    @discardableResult
    func add(_ view: NSView, fill: Bool = true) -> NSView {
        view.translatesAutoresizingMaskIntoConstraints = false
        addArrangedSubview(view)
        if fill { view.widthAnchor.constraint(equalTo: widthAnchor).isActive = true }
        return view
    }

    /// Adds `view` centred across the stack.
    func addCentered(_ view: NSView) {
        let holder = NSView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        view.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(view)
        NSLayoutConstraint.activate([
            view.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            view.topAnchor.constraint(equalTo: holder.topAnchor),
            view.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
            view.leadingAnchor.constraint(greaterThanOrEqualTo: holder.leadingAnchor),
        ])
        add(holder)
    }
}

/// A push button that runs a closure.
public final class ActionButton: NSButton {
    var onClick: () -> Void

    init(_ action: @escaping () -> Void) {
        onClick = action
        super.init(frame: .zero)
        target = self
        self.action = #selector(clicked)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func clicked() { onClick() }
}

/// A view that knows when the mouse is over it, runs `onClick` on a click and
/// `onMenu` on a right-click; subclasses paint the hover.
public class HoverView: FlippedView {
    var hover = false { didSet { if hover != oldValue { needsDisplay = true } } }
    var onClick: (() -> Void)?
    var onMenu: ((NSEvent) -> Void)?
    var handCursor = true

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate],
                                       owner: self))
    }

    public override func mouseEntered(with event: NSEvent) { hover = true }
    public override func mouseExited(with event: NSEvent) { hover = false }

    public override func cursorUpdate(with event: NSEvent) {
        if handCursor && onClick != nil { NSCursor.pointingHand.set() } else { super.cursorUpdate(with: event) }
    }

    public override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), let onMenu { onMenu(event); return }
        if onClick == nil { super.mouseDown(with: event) }
    }

    public override func mouseUp(with event: NSEvent) {
        guard let onClick, !event.modifierFlags.contains(.control) else { return }
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() }
    }

    public override func rightMouseDown(with event: NSEvent) {
        if let onMenu { onMenu(event) } else { super.rightMouseDown(with: event) }
    }

    /// Children (labels, images) let clicks through to the row.
    public override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if onClick != nil || onMenu != nil, let hit, hit !== self, !(hit is NSButton), !(hit is NSTextView) {
            if let tf = hit as? NSTextField, tf.isEditable || tf.isSelectable { return hit }
            return self
        }
        return hit
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A text link: accent coloured, underlined on hover.
public final class LinkLabel: HoverView {
    let text: NSTextField

    init(_ string: String, _ action: @escaping () -> Void) {
        text = Ui.label(string)
        super.init(frame: .zero)
        text.textColor = Ui.link
        text.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        Ui.pin(text, in: self)
        onClick = action
        setAccessibilityRole(.link)
        setAccessibilityLabel(string)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var hover: Bool {
        didSet {
            let attrs: [NSAttributedString.Key: Any] = [.foregroundColor: Ui.link, .font: text.font ?? Ui.font(0),
                                                        .underlineStyle: hover ? NSUnderlineStyle.single.rawValue : 0]
            text.attributedStringValue = NSAttributedString(string: text.stringValue, attributes: attrs)
        }
    }

    var font: NSFont? {
        get { text.font }
        set { text.font = newValue }
    }
}

/// A rounded surface a little darker (or lighter) than the page.
public class Card: FlippedView {
    var arc: CGFloat = 14
    var fill: NSColor = Ui.card
    var insets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)

    convenience init(arc: CGFloat = 14) {
        self.init(frame: .zero)
        self.arc = arc
        translatesAutoresizingMaskIntoConstraints = false
    }

    func setContent(_ view: NSView) {
        subviews.forEach { $0.removeFromSuperview() }
        Ui.pin(view, in: self, insets)
    }

    public override func draw(_ dirtyRect: NSRect) {
        let r = arc / 2
        fill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r).fill()
        Ui.hairline.setStroke()
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: r, yRadius: r)
        p.lineWidth = 1
        p.stroke()
    }
}

/// A pill-shaped background.
final class Pill: FlippedView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.height / 2
        Ui.card.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: r, yRadius: r).fill()
        Ui.hairline.setStroke()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: r, yRadius: r).stroke()
    }
}

/// A message across the top of a form or page: info, warning or error.
public final class Banner: FlippedView {
    enum Kind { case info, warning, error }

    private let text = Ui.paragraph("")
    private let icon = NSImageView()
    private(set) var kind = Kind.info

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        icon.translatesAutoresizingMaskIntoConstraints = false
        text.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        addSubview(text)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            icon.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            text.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            text.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            text.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            text.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    var message: String { text.stringValue }

    func show(_ kind: Kind, _ message: String) {
        self.kind = kind
        text.stringValue = message
        icon.image = Icons.tinted(kind == .info ? "info" : "warning", 16, color)
        isHidden = false
        needsDisplay = true
    }

    func hideBanner() { isHidden = true }

    private var color: NSColor {
        switch kind {
        case .info: return Ui.accent
        case .warning: return Ui.warning
        case .error: return Ui.danger
        }
    }

    public override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        Ui.alpha(color, light: 26, dark: 40).setFill()
        path.fill()
        Ui.alpha(color, 110).setStroke()
        path.stroke()
    }
}

/// Two columns side by side when there is room, else one under the other.
public final class Columns: NSView {
    private let left: NSView, right: NSView
    private let gap: CGFloat, breakpoint: CGFloat, leftShare: CGFloat
    private var wideConstraints: [NSLayoutConstraint] = []
    private var narrowConstraints: [NSLayoutConstraint] = []
    private var isWide: Bool?

    init(_ left: NSView, _ right: NSView, leftShare: CGFloat, gap: CGFloat, breakpoint: CGFloat) {
        self.left = left
        self.right = right
        self.gap = gap
        self.breakpoint = breakpoint
        self.leftShare = leftShare
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        for v in [left, right] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        let leftWidth = left.widthAnchor.constraint(equalTo: widthAnchor, multiplier: leftShare, constant: -gap * leftShare)
        wideConstraints = [
            left.leadingAnchor.constraint(equalTo: leadingAnchor),
            left.topAnchor.constraint(equalTo: topAnchor),
            leftWidth,
            right.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: gap),
            right.trailingAnchor.constraint(equalTo: trailingAnchor),
            right.topAnchor.constraint(equalTo: topAnchor),
            bottomAnchor.constraint(greaterThanOrEqualTo: left.bottomAnchor),
            bottomAnchor.constraint(greaterThanOrEqualTo: right.bottomAnchor),
        ]
        // each column as tall as its content (as in Java), the whole as tall as the
        // taller one (the >= above): weak pulls toward zero, like fittingSize's
        let fit = heightAnchor.constraint(equalToConstant: 0)
        fit.priority = .fittingSizeCompression
        let fitLeft = left.heightAnchor.constraint(equalToConstant: 0)
        fitLeft.priority = NSLayoutConstraint.Priority(49)
        let fitRight = right.heightAnchor.constraint(equalToConstant: 0)
        fitRight.priority = NSLayoutConstraint.Priority(49)
        wideConstraints += [fit, fitLeft, fitRight]
        narrowConstraints = [
            left.leadingAnchor.constraint(equalTo: leadingAnchor),
            left.trailingAnchor.constraint(equalTo: trailingAnchor),
            left.topAnchor.constraint(equalTo: topAnchor),
            right.leadingAnchor.constraint(equalTo: leadingAnchor),
            right.trailingAnchor.constraint(equalTo: trailingAnchor),
            right.topAnchor.constraint(equalTo: left.bottomAnchor, constant: gap),
            right.bottomAnchor.constraint(equalTo: bottomAnchor),
        ]
        apply(wide: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func apply(wide: Bool) {
        guard wide != isWide else { return }
        isWide = wide
        NSLayoutConstraint.deactivate(wide ? narrowConstraints : wideConstraints)
        NSLayoutConstraint.activate(wide ? wideConstraints : narrowConstraints)
    }

    public override func layout() {
        let w = bounds.width >= breakpoint
        if w != isWide {
            apply(wide: w)
            needsLayout = true
        }
        super.layout()
    }
}

/// A page in a scroll view: the content as wide as the view, centred, at most
/// `maxWidth`, with the page padding, on the page background.
public final class PageScrollView: NSScrollView {
    let content: NSView

    init(_ content: NSView, maxWidth: CGFloat, top: CGFloat) {
        self.content = content
        super.init(frame: .zero)
        hasVerticalScroller = true
        autohidesScrollers = true
        drawsBackground = true
        backgroundColor = Ui.pageBackground
        borderType = .noBorder
        verticalScrollElasticity = .allowed
        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        documentView = doc
        content.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(content)
        let pad = Ui.pagePad
        // as wide as the page allows, up to maxWidth: stronger than labels hugging (250),
        // weaker than the sidebar holding its width (260), so a page never resizes it
        let wide = content.widthAnchor.constraint(equalToConstant: maxWidth)
        wide.priority = NSLayoutConstraint.Priority(255)
        NSLayoutConstraint.activate([
            doc.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            doc.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            doc.topAnchor.constraint(equalTo: contentView.topAnchor),
            doc.heightAnchor.constraint(greaterThanOrEqualTo: contentView.heightAnchor),
            content.topAnchor.constraint(equalTo: doc.topAnchor, constant: top),
            content.centerXAnchor.constraint(equalTo: doc.centerXAnchor),
            content.widthAnchor.constraint(lessThanOrEqualToConstant: maxWidth),
            content.widthAnchor.constraint(lessThanOrEqualTo: doc.widthAnchor, constant: -2 * pad),
            wide,
            // as short as its content: a short page doesn't stretch to the window
            { let c = content.heightAnchor.constraint(equalToConstant: 0); c.priority = .fittingSizeCompression; return c }(),
            doc.bottomAnchor.constraint(greaterThanOrEqualTo: content.bottomAnchor, constant: pad + 8),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    var scrollY: CGFloat {
        get { contentView.bounds.origin.y }
        set {
            layoutSubtreeIfNeeded()
            let maxY = max(0, (documentView?.frame.height ?? 0) - contentView.bounds.height)
            contentView.scroll(to: NSPoint(x: 0, y: min(newValue, maxY)))
            reflectScrolledClipView(contentView)
        }
    }
}
