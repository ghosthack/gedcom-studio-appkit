import AppKit

/// A family tree: ancestors drawn left to right (the chosen person at the
/// left, father above mother, generation by generation), descendants top
/// down (the chosen person at the top, each family, then its children).
///
/// Boxes are laid out like a tidy tree: leaves one under another, each parent
/// centred on its children. Clicking a person centres the chart on them;
/// clicking the person in the centre opens their page; clicking an empty slot
/// offers to add the missing parent.
@MainActor
final class TreeChart: NSView {

    /// A box: a person, a family (in descendant charts) or an empty slot.
    struct Node {
        enum Kind { case person, family, empty }
        var person: Model.PersonSummary?
        var kind: Kind
        var text: String?
        var owner: String?
        var relation: String?
        var next: [Node]

        static func person(_ p: Model.PersonSummary, _ next: [Node]) -> Node {
            Node(person: p, kind: .person, text: nil, owner: nil, relation: nil, next: next)
        }
    }

    /// What clicks on the chart mean.
    struct Listener {
        /// A person's box: `root` whether it is the chart's own person; `menu`
        /// for a right-click (with its event).
        var person: (Model.PersonSummary, _ root: Bool, _ menu: NSEvent?) -> Void
        var empty: (_ owner: String, _ relation: String) -> Void
    }

    static let boxW: CGFloat = 212, boxH: CGFloat = 56, familyW: CGFloat = 190, familyH: CGFloat = 44
    static let gapX: CGFloat = 40, gapY: CGFloat = 12, gapRows: CGFloat = 44, gapCols: CGFloat = 16, margin: CGFloat = 36

    private struct Placed {
        let node: Node
        let box: CGRect
        let depth: Int
    }

    private struct Edge {
        let from: CGRect, to: CGRect
    }

    private let images: Images?
    private let listener: Listener
    private var placed: [Placed] = []
    private var edges: [Edge] = []
    private var content = CGSize.zero
    private var hover: Int?
    let vertical: Bool
    private var rowSize: [CGFloat] = []

    /// `vertical`: the root at the top and each generation in a row below
    /// (descendants); otherwise the root at the left (ancestors).
    init(_ root: Node, vertical: Bool, images: Images?, listener: Listener) {
        self.images = images
        self.listener = listener
        self.vertical = vertical
        super.init(frame: .zero)
        var sizes: [CGFloat] = []
        measure(root, 0, &sizes)
        rowSize = sizes
        var main = [CGFloat](repeating: 0, count: sizes.count + 1)
        for i in 0..<sizes.count { main[i + 1] = main[i] + sizes[i] + (vertical ? TreeChart.gapRows : TreeChart.gapX) }
        var cursor: CGFloat = 0
        _ = place(root, 0, main, &cursor)
        var w: CGFloat = 0, h: CGFloat = 0
        for p in placed {
            w = max(w, p.box.maxX)
            h = max(h, p.box.maxY)
        }
        content = CGSize(width: w, height: h)
        setFrameSize(preferredSize)
        setAccessibilityRole(.group)
        setAccessibilityLabel(vertical ? "Descendants chart" : "Ancestors chart")
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    var preferredSize: CGSize {
        CGSize(width: content.width + 2 * TreeChart.margin, height: content.height + 2 * TreeChart.margin)
    }

    private static func width(_ n: Node) -> CGFloat {
        switch n.kind {
        case .family: return familyW
        case .empty: return 148
        case .person: return boxW
        }
    }

    private static func height(_ n: Node) -> CGFloat {
        switch n.kind {
        case .family: return familyH
        case .empty: return 36
        case .person: return boxH
        }
    }

    private func measure(_ n: Node, _ depth: Int, _ sizes: inout [CGFloat]) {
        while sizes.count <= depth { sizes.append(0) }
        sizes[depth] = max(sizes[depth], vertical ? TreeChart.height(n) : TreeChart.width(n))
        for c in n.next { measure(c, depth + 1, &sizes) }
    }

    /// Places `n` and its subtree along the cross axis (leaves one after
    /// another, each parent centred on its children); returns the box's centre
    /// on that axis.
    private func place(_ n: Node, _ depth: Int, _ main: [CGFloat], _ cursor: inout CGFloat) -> CGFloat {
        let w = TreeChart.width(n), h = TreeChart.height(n)
        let cross = vertical ? w : h
        let gap = vertical ? TreeChart.gapCols : TreeChart.gapY
        let c: CGFloat
        let start = placed.count
        if n.next.isEmpty {
            c = cursor + (cross / 2).rounded(.down)
            cursor += cross + gap
        } else {
            var centres: [CGFloat] = []
            for k in n.next { centres.append(place(k, depth + 1, main, &cursor)) }
            c = ((centres.first! + centres.last!) / 2).rounded(.down)
        }
        let box = vertical
            ? CGRect(x: c - (w / 2).rounded(.down), y: main[depth] + ((rowSize[depth] - h) / 2).rounded(.down), width: w, height: h)
            : CGRect(x: main[depth], y: c - (h / 2).rounded(.down), width: w, height: h)
        for i in start..<placed.count where placed[i].depth == depth + 1 {
            edges.append(Edge(from: box, to: placed[i].box))
        }
        placed.append(Placed(node: n, box: box, depth: depth))
        return c
    }

    /// Where the content starts: centred when the view is larger than it.
    private var offset: CGPoint {
        CGPoint(x: max(TreeChart.margin, ((bounds.width - content.width) / 2).rounded(.down)),
                y: max(TreeChart.margin, ((bounds.height - content.height) / 2).rounded(.down)))
    }

    private func boxRect(_ p: Placed) -> CGRect { p.box.offsetBy(dx: offset.x, dy: offset.y) }

    private func at(_ pt: CGPoint) -> Int? {
        placed.firstIndex { boxRect($0).contains(pt) }
    }

    /// Where the root box is, so a scroll view can bring it into view.
    var rootBounds: CGRect {
        placed.first { $0.depth == 0 }.map(boxRect) ?? .zero
    }

    /// Every box's [lines], in layout order: what the chart shows, for tests.
    var boxes: [[String]] { placed.map { TreeChart.lines($0.node) } }

    // ---- mouse ------------------------------------------------------------------

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        resetTips()
    }

    private func resetTips() {
        removeAllToolTips()
        for p in placed { addToolTip(boxRect(p), owner: self, userData: nil) }
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        for p in placed where !(p.node.kind == .family && p.node.person == nil) {
            addCursorRect(boxRect(p), cursor: .pointingHand)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        let i = at(convert(event.locationInWindow, from: nil))
        if i != hover {
            hover = i
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        hover = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { return }
        guard let i = at(convert(event.locationInWindow, from: nil)) else { return }
        let p = placed[i]
        if p.node.kind == .empty {
            listener.empty(p.node.owner ?? "", p.node.relation ?? "")
        } else if let s = p.node.person {
            listener.person(s, p.depth == 0, nil)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let i = at(convert(event.locationInWindow, from: nil)), let s = placed[i].node.person else { return }
        listener.person(s, placed[i].depth == 0, event)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // ---- painting -----------------------------------------------------------------

    override func draw(_ dirtyRect: NSRect) {
        Ui.pageBackground.setFill()
        bounds.fill()
        guard let g = NSGraphicsContext.current?.cgContext else { return }
        let o = offset
        g.saveGState()
        g.translateBy(x: o.x, y: o.y)
        g.setLineWidth(1.6)
        g.setLineCap(.round)
        g.setLineJoin(.round)
        g.setStrokeColor(cgColor(Ui.dynamic(Ui.mix(.white, .black, 0.24), Ui.mix(Ui.rgb(0x1F1F21), .white, 0.32))))
        for e in edges {
            g.addPath(vertical ? TreeChart.connectorDown(e.from, e.to) : TreeChart.connector(e.from, e.to))
        }
        g.strokePath()
        for (i, p) in placed.enumerated() { paintBox(p, hot: i == hover) }
        g.restoreGState()
    }

    /// A colour resolved for this view's appearance.
    private func cgColor(_ c: NSColor) -> CGColor {
        var out = c.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { out = c.cgColor }
        return out
    }

    /// An elbow from the right edge of `a` to the left edge of `b`, with rounded corners.
    nonisolated static func connector(_ a: CGRect, _ b: CGRect) -> CGPath {
        let x1 = a.maxX, y1 = a.midY, x2 = b.minX, y2 = b.midY
        let mx = (x1 + x2) / 2
        let r = min(8, abs(y2 - y1) / 2)
        let p = CGMutablePath()
        p.move(to: CGPoint(x: x1, y: y1))
        if r < 0.5 {
            p.addLine(to: CGPoint(x: x2, y: y2))
            return p
        }
        let dir: CGFloat = y2 > y1 ? 1 : -1
        p.addLine(to: CGPoint(x: mx - r, y: y1))
        p.addQuadCurve(to: CGPoint(x: mx, y: y1 + dir * r), control: CGPoint(x: mx, y: y1))
        p.addLine(to: CGPoint(x: mx, y: y2 - dir * r))
        p.addQuadCurve(to: CGPoint(x: mx + r, y: y2), control: CGPoint(x: mx, y: y2))
        p.addLine(to: CGPoint(x: x2, y: y2))
        return p
    }

    /// An elbow from the bottom of `a` to the top of `b`, with rounded corners.
    nonisolated static func connectorDown(_ a: CGRect, _ b: CGRect) -> CGPath {
        let x1 = a.midX, y1 = a.maxY, x2 = b.midX, y2 = b.minY
        let my = (y1 + y2) / 2
        let r = min(8, abs(x2 - x1) / 2)
        let p = CGMutablePath()
        p.move(to: CGPoint(x: x1, y: y1))
        if r < 0.5 {
            p.addLine(to: CGPoint(x: x2, y: y2))
            return p
        }
        let dir: CGFloat = x2 > x1 ? 1 : -1
        p.addLine(to: CGPoint(x: x1, y: my - r))
        p.addQuadCurve(to: CGPoint(x: x1 + dir * r, y: my), control: CGPoint(x: x1, y: my))
        p.addLine(to: CGPoint(x: x2 - dir * r, y: my))
        p.addQuadCurve(to: CGPoint(x: x2, y: my + r), control: CGPoint(x: x2, y: my))
        p.addLine(to: CGPoint(x: x2, y: y2))
        return p
    }

    private func drawText(_ s: String, _ font: NSFont, _ color: NSColor, x: CGFloat, baseline: CGFloat) {
        NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color])
            .draw(at: NSPoint(x: x, y: baseline - font.ascender))
    }

    /// The baseline that centres one line of `font` in `rect` (Java's (h + ascent − descent) / 2).
    private func centredBaseline(_ rect: CGRect, _ font: NSFont) -> CGFloat {
        rect.minY + (rect.height + font.ascender + font.descender) / 2
    }

    private func paintBox(_ p: Placed, hot: Bool) {
        let b = p.box
        let n = p.node
        let shape = NSBezierPath(roundedRect: b, xRadius: 7, yRadius: 7)
        let outline = NSBezierPath(roundedRect: b.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        if n.kind == .empty {
            (hot ? Ui.cardHover : Ui.pageBackground).setFill()
            shape.fill()
            (hot ? Ui.accent : Ui.mix(Ui.pageBackground, Ui.foreground, 0.25)).setStroke()
            outline.lineWidth = 1.2
            outline.setLineDash([4, 4], count: 2, phase: 0)
            outline.stroke()
            let font = Ui.font(-1)
            let t = TreeChart.lines(n)[0]
            let w = TreeChart.textWidth(t, font)
            drawText(t, font, hot ? Ui.accent : Ui.muted, x: b.minX + ((b.width - w) / 2).rounded(.down), baseline: centredBaseline(b, font))
            return
        }
        let s = n.person
        let family = n.kind == .family
        (hot && s != nil ? Ui.cardHover : family ? Ui.pageBackground : Ui.card).setFill()
        shape.fill()
        // the sex stripe on the left edge
        if let s, !family {
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            Ui.sexColor(s.sex).setFill()
            NSRect(x: b.minX, y: b.minY, width: 4, height: b.height).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        let root = p.depth == 0
        (root ? Ui.accent : hot && s != nil ? Ui.mix(Ui.hairline, Ui.accent, 0.6) : Ui.hairline).setStroke()
        outline.lineWidth = root ? 2 : 1
        if family && !root { outline.setLineDash([3, 3], count: 2, phase: 0) }
        outline.stroke()

        let av: CGFloat = family ? 26 : 36
        let ax = b.minX + (family ? 10 : 14)
        let ay = b.minY + ((b.height - av) / 2).rounded(.down)
        let tx = ax + av + 10
        let tw = b.maxX - tx - 10
        if let s { Avatar.paint(in: CGRect(x: ax, y: ay, width: av, height: av), images: images, person: s, view: self) }
        let nameFont = Ui.font(family ? -0.5 : 0, bold: true)
        let subFont = Ui.font(-1.5)
        let text = TreeChart.lines(n)
        if family {
            if s == nil {
                drawText(TreeChart.ellipsize(text[0], subFont, b.width - 20), subFont, Ui.muted, x: b.minX + 12,
                         baseline: centredBaseline(b, subFont))
                return
            }
            drawText(TreeChart.ellipsize(text[0], subFont, tw), subFont, Ui.muted, x: tx, baseline: b.minY + 17)
            drawText(TreeChart.ellipsize(text[1], nameFont, tw), nameFont, Ui.foreground, x: tx, baseline: b.minY + 33)
            return
        }
        let hasSub = text.count > 1
        let nameY = hasSub ? b.minY + 24 : centredBaseline(b, nameFont)
        drawText(TreeChart.ellipsize(text[0], nameFont, tw), nameFont, Ui.foreground, x: tx, baseline: nameY)
        if hasSub {
            drawText(TreeChart.ellipsize(text[1], subFont, tw), subFont, Ui.muted, x: tx, baseline: b.minY + 41)
        }
    }

    /// What a box says, top to bottom, as painted (before any ellipsis): a
    /// person's name and lifespan; a family's line, then its partner's name;
    /// an empty slot's offer.
    nonisolated static func lines(_ n: Node) -> [String] {
        switch n.kind {
        case .empty: return ["+  " + (n.text ?? "")]
        case .family:
            guard let s = n.person else { return [n.text ?? ""] }
            return [n.text ?? "", s.displayName]
        case .person:
            let s = n.person!
            return s.lifespan.isBlank ? [s.displayName] : [s.displayName, s.lifespan]
        }
    }

    nonisolated static func textWidth(_ s: String, _ font: NSFont) -> CGFloat {
        NSAttributedString(string: s, attributes: [.font: font]).size().width
    }

    nonisolated static func ellipsize(_ s: String, _ font: NSFont, _ width: CGFloat) -> String {
        if textWidth(s, font) <= width { return s }
        let e = "…"
        var chars = Array(s)
        while !chars.isEmpty && textWidth(String(chars) + e, font) > width { chars.removeLast() }
        var cut = String(chars)
        while cut.last?.isWhitespace == true { cut.removeLast() }
        return cut + e
    }

    // ---- building the trees ---------------------------------------------------------

    /// Ancestors: father above mother; a missing parent becomes an empty slot
    /// (only for people shown, so the chart doesn't fill with blanks).
    nonisolated static func ancestors(_ p: Model.Pedigree, _ depth: Int) -> Node {
        var next: [Node] = []
        if depth > 0 {
            next.append(p.father.map { ancestors($0, depth - 1) }
                ?? Node(person: nil, kind: .empty, text: "Add father", owner: p.person.key, relation: "father", next: []))
            next.append(p.mother.map { ancestors($0, depth - 1) }
                ?? Node(person: nil, kind: .empty, text: "Add mother", owner: p.person.key, relation: "mother", next: []))
        }
        return .person(p.person, next)
    }

    /// Descendants: each family as a small box naming the partner, then its children.
    nonisolated static func descendants(_ d: Model.Descendants) -> Node {
        var next: [Node] = []
        for f in d.families {
            let kids = f.children.map { descendants($0) }
            next.append(Node(person: f.partner, kind: .family, text: familyLabel(f), owner: d.person.key, relation: f.family, next: kids))
        }
        return .person(d.person, next)
    }

    /// A family box's small line: the marriage if known, else the family's key.
    nonisolated static func familyLabel(_ f: Model.DescendantFamily) -> String {
        var parts: [String] = []
        if let m = f.married, !m.date.isBlank {
            parts.append("m. " + m.date.replacingOccurrences(of: "^(ABT|EST|CAL) ", with: "c. ", options: .regularExpression))
        } else if f.married != nil {
            parts.append("Married")
        }
        if f.divorced { parts.append("divorced") }
        parts.append(f.family)
        let line = parts.joined(separator: "  ·  ")
        return f.partner == nil ? line + "  ·  partner unknown" : line
    }
}

extension TreeChart: NSViewToolTipOwner {
    nonisolated func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        MainActor.assumeIsolated {
            guard let i = at(point) else { return "" }
            let p = placed[i]
            if p.node.kind == .empty { return "Add " + (p.node.relation ?? "") + "…" }
            guard let s = p.node.person else { return "" }
            return s.displayName + (s.lifespan.isBlank ? "" : " (" + s.lifespan + ")")
                + (p.depth == 0 ? " — click to open" : " — click to centre the chart; right-click for more")
        }
    }
}

/// The chart's scroll view: the chart fills the visible area when it is
/// smaller (and centres itself in it), and the root box is brought into view
/// the first time it is shown.
@MainActor
final class ChartScrollView: NSScrollView {
    let chart: TreeChart
    private var revealed = false

    init(_ chart: TreeChart) {
        self.chart = chart
        super.init(frame: .zero)
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        borderType = .noBorder
        drawsBackground = true
        backgroundColor = Ui.pageBackground
        documentView = chart
    }

    required init?(coder: NSCoder) { fatalError() }

    override func tile() {
        super.tile()
        let clip = contentView.bounds.size
        let want = chart.preferredSize
        let size = NSSize(width: max(want.width, clip.width), height: max(want.height, clip.height))
        if chart.frame.size != size { chart.setFrameSize(size) }
        if !revealed && clip.width > 0 && clip.height > 0 {
            revealed = true
            DispatchQueue.main.async { [weak self] in self?.revealRoot() }
        }
    }

    /// Scrolls so the root box is in view (vertically centred when possible).
    func revealRoot() {
        let r = chart.rootBounds
        let vp = contentView.bounds.size
        let y = chart.vertical ? 0 : max(0, r.midY - vp.height / 2)
        let x = chart.vertical ? max(0, r.midX - vp.width / 2) : max(0, r.minX - TreeChart.margin)
        contentView.scroll(to: NSPoint(x: min(x, max(0, chart.frame.width - vp.width)),
                                       y: min(y, max(0, chart.frame.height - vp.height))))
        reflectScrolledClipView(contentView)
    }
}
