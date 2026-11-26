import AppKit

/// The ancestors and descendants pages: a heading with the generations to
/// show, over a scrollable `TreeChart`.
@MainActor
enum ChartView {

    static func ancestors(_ key: String, _ depth: Int, _ data: Model.Pedigree, _ actions: Actions) -> NSView {
        let root = TreeChart.ancestors(data, depth)
        return page("Ancestors of " + data.person.displayName,
                    "Father above mother, generation by generation. Click someone to centre the chart on them.",
                    depth, [2, 3, 4, 5, 6], { .ancestors(key, depth: $0) }, { .ancestors($0, depth: depth) },
                    root, data.person, true, actions)
    }

    static func descendants(_ key: String, _ depth: Int, _ data: Model.Descendants, _ actions: Actions) -> NSView {
        let root = TreeChart.descendants(data)
        return page("Descendants of " + data.person.displayName,
                    "Each family with its partner, then its children. Click someone to centre the chart on them.",
                    depth, [1, 2, 3, 4, 5], { .descendants(key, depth: $0) }, { .descendants($0, depth: depth) },
                    root, data.person, false, actions)
    }

    /// `at(depth)` is this chart at another depth; `centred(key)` the same
    /// chart on someone else.
    private static func page(_ title: String, _ subtitle: String, _ depth: Int, _ depths: [Int],
                             _ at: @escaping (Int) -> Place, _ centred: @escaping (String) -> Place,
                             _ root: TreeChart.Node, _ who: Model.PersonSummary, _ ancestors: Bool, _ actions: Actions) -> NSView {
        weak var a = actions
        let page = ChartPage(frame: .zero)

        let text = Ui.stack(4)
        let t = Ui.heading(title)
        t.font = Ui.font(6, bold: true)
        text.add(ViewKit.iconTitle(ancestors ? "ancestors" : "descendants", 22, t, gap: 10), fill: false)
        text.add(Ui.mutedLabel(subtitle))

        let gens = NSSegmentedControl(labels: depths.map(String.init), trackingMode: .selectOne, target: nil, action: nil)
        gens.segmentStyle = .rounded
        for (i, d) in depths.enumerated() {
            gens.setToolTip("\(d)" + (d == 1 ? " generation" : " generations"), forSegment: i)
            if d == depth { gens.selectedSegment = i }
        }
        let handler = SegmentHandler { i in a?.go(at(depths[i])) }
        gens.target = handler
        gens.action = #selector(SegmentHandler.changed(_:))
        objc_setAssociatedObject(gens, &SegmentHandler.key, handler, .OBJC_ASSOCIATION_RETAIN)
        gens.setAccessibilityLabel("Generations")
        let firstName = who.given.stripped.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
        let whoKey = who.key
        let open = Ui.button("Open " + firstName, "user") { a?.openPerson(whoKey) }
        let generations = Ui.mutedLabel("Generations")
        generations.setContentCompressionResistancePriority(.required, for: .horizontal)
        let controls = Ui.row(6, [generations, gens, open])
        controls.setCustomSpacing(12, after: generations)
        controls.setCustomSpacing(14, after: gens)
        controls.setContentCompressionResistancePriority(.required, for: .horizontal)

        let head = FlippedView()
        head.translatesAutoresizingMaskIntoConstraints = false
        controls.translatesAutoresizingMaskIntoConstraints = false
        head.addSubview(text)
        head.addSubview(controls)
        let pad = Ui.pagePad
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: head.leadingAnchor, constant: pad),
            text.topAnchor.constraint(equalTo: head.topAnchor, constant: pad - 6),
            text.bottomAnchor.constraint(lessThanOrEqualTo: head.bottomAnchor, constant: -16),
            controls.leadingAnchor.constraint(greaterThanOrEqualTo: text.trailingAnchor, constant: 16),
            controls.trailingAnchor.constraint(equalTo: head.trailingAnchor, constant: -pad),
            controls.centerYAnchor.constraint(equalTo: text.centerYAnchor),
            head.bottomAnchor.constraint(greaterThanOrEqualTo: controls.bottomAnchor, constant: 16),
        ])
        let fit = head.bottomAnchor.constraint(equalTo: text.bottomAnchor, constant: 16)
        fit.priority = .defaultLow
        fit.isActive = true

        let chart = TreeChart(root, vertical: !ancestors, images: actions.images, listener: TreeChart.Listener(
            person: { [weak page] p, isRoot, menu in
                if let menu, let page {
                    let view = page.scroll?.chart ?? page
                    a?.personMenu(view, menu, p, nil, nil)
                } else if isRoot {
                    a?.openPerson(p.key)
                } else {
                    a?.go(centred(p.key))
                }
            },
            empty: { owner, relation in a?.addRelative(owner, relation) }))
        let scroll = ChartScrollView(chart)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        page.scroll = scroll
        page.addSubview(head)
        page.addSubview(scroll)
        NSLayoutConstraint.activate([
            head.topAnchor.constraint(equalTo: page.topAnchor),
            head.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            head.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 1),
            scroll.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: page.bottomAnchor),
        ])
        page.headView = head
        return page
    }

    /// The page: the heading, a hairline, then the chart.
    final class ChartPage: FlippedView {
        var scroll: ChartScrollView?
        var headView: NSView?

        override func draw(_ dirtyRect: NSRect) {
            Ui.pageBackground.setFill()
            bounds.fill()
            if let h = headView {
                Ui.hairline.setFill()
                NSRect(x: 0, y: h.frame.maxY, width: bounds.width, height: 1).fill()
            }
        }
    }

    /// Target for the generations control.
    final class SegmentHandler: NSObject {
        nonisolated(unsafe) static var key = 0
        let onChange: (Int) -> Void
        init(_ onChange: @escaping (Int) -> Void) { self.onChange = onChange }
        @objc func changed(_ sender: NSSegmentedControl) { onChange(sender.selectedSegment) }
    }
}
