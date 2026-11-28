import AppKit

/// A person's photos, large, one at a time: the whole picture, with the part
/// the GEDCOM crop names outlined (the rest dimmed), and arrows to step
/// through them. A modeless window, as in Java.
@MainActor
final class PhotoViewer: DlgController {
    private let images: Images
    private let photos: [Model.Photo]
    private(set) var index: Int
    let caption = Ui.label("")
    let counter = Ui.label("")
    let showCrop = NSButton(checkboxWithTitle: "Show crop", target: nil, action: nil)
    private let canvas = Canvas()
    private var prev: ActionButton!
    private var next: ActionButton!

    init(owner: NSWindow, images: Images, photos: [Model.Photo], index: Int, title: String) {
        self.images = images
        self.photos = photos
        self.index = max(0, min(index, photos.count - 1))
        let screen = owner.screen?.visibleFrame.size ?? NSSize(width: 1280, height: 800)
        super.init(owner: owner, title: title + " — photos",
                   size: NSSize(width: min(1100, screen.width - 120), height: min(820, screen.height - 120)), sheet: false)
        canvas.viewer = self
        let root = DarkView()
        caption.textColor = Ui.rgb(0xF2F2F2)
        caption.font = Ui.font(1, bold: true)
        counter.textColor = Ui.rgb(0xA0A0A6)
        let text = Ui.stack(2, [caption, counter])
        prev = Ui.toolButton(nil, 18, "Previous (←)") { [weak self] in self?.step(-1) }
        prev.image = Icons.tinted("chevronLeft", 18, .white)
        next = Ui.toolButton(nil, 18, "Next (→)") { [weak self] in self?.step(1) }
        next.image = Icons.tinted("chevronRight", 18, .white)
        showCrop.state = .on
        showCrop.target = self
        showCrop.action = #selector(cropToggled)
        showCrop.attributedTitle = NSAttributedString(string: "Show crop", attributes: [.foregroundColor: Ui.rgb(0xD0D0D4)])
        let buttons = Ui.row(6, [showCrop, prev, next])
        for v in [canvas, text, buttons] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        NSLayoutConstraint.activate([
            canvas.topAnchor.constraint(equalTo: root.topAnchor),
            canvas.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            text.topAnchor.constraint(equalTo: canvas.bottomAnchor, constant: 10),
            text.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            text.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
            buttons.leadingAnchor.constraint(greaterThanOrEqualTo: text.trailingAnchor, constant: 12),
            buttons.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            buttons.centerYAnchor.constraint(equalTo: text.centerYAnchor),
        ])
        window!.contentView = root
        window!.appearance = NSAppearance(named: .darkAqua)
        dlgWindow.onKey = { [weak self] e in
            switch e.keyCode {
            case 123: self?.step(-1); return true
            case 124: self?.step(1); return true
            default: return false
            }
        }
        update()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Shows the viewer beside the main window (modeless).
    func show() {
        present()
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    @objc private func cropToggled() { canvas.needsDisplay = true }

    func step(_ d: Int) {
        guard photos.count >= 2 else { return }
        index = ((index + d) % photos.count + photos.count) % photos.count
        update()
    }

    private func update() {
        let ph = photos[index]
        caption.stringValue = PersonView.caption(ph) + (ph.date.isBlank ? "" : "  ·  " + ph.date)
        counter.stringValue = (photos.count > 1 ? "\(index + 1) of \(photos.count)  ·  " : "") + ph.file
        showCrop.isHidden = ph.crop == nil
        prev.isHidden = photos.count < 2
        next.isHidden = photos.count < 2
        canvas.needsDisplay = true
    }

    final class DarkView: FlippedView {
        override func draw(_ dirtyRect: NSRect) {
            Ui.rgb(0x161618).setFill()
            bounds.fill()
        }
    }

    final class Canvas: FlippedView {
        weak var viewer: PhotoViewer?

        override func draw(_ dirtyRect: NSRect) {
            guard let v = viewer else { return }
            let ph = v.photos[v.index]
            let img = ph.url.flatMap { v.images.original($0, self) }
            let pad: CGFloat = 24
            guard let img else {
                let msg = ph.url == nil ? "This picture is not on this computer."
                    : v.images.failed(ph.url!) ? "This picture can't be shown." : "Loading…"
                let s = NSAttributedString(string: msg, attributes: [.font: Ui.font(1), .foregroundColor: Ui.rgb(0x9A9AA0)])
                let sz = s.size()
                s.draw(at: NSPoint(x: (bounds.width - sz.width) / 2, y: bounds.height / 2 - sz.height))
                return
            }
            let d = PhotoMath.fit(img.width, img.height, Int(bounds.width - 2 * pad), Int(bounds.height - 2 * pad))
            let x = (bounds.width - CGFloat(d.width)) / 2, y = (bounds.height - CGFloat(d.height)) / 2
            let rect = NSRect(x: x, y: y, width: CGFloat(d.width), height: CGFloat(d.height))
            Avatar.draw(img, in: rect)
            if let c = ph.crop, v.showCrop.state == .on {
                let s = CGFloat(d.width) / CGFloat(img.width)
                let r = PhotoMath.cropRect(img.width, img.height, c)
                let crop = NSRect(x: x + CGFloat(r.x) * s, y: y + CGFloat(r.y) * s, width: CGFloat(r.width) * s, height: CGFloat(r.height) * s)
                let dim = NSBezierPath(rect: rect)
                dim.append(NSBezierPath(rect: crop))
                dim.windingRule = .evenOdd
                NSColor.black.withAlphaComponent(120 / 255).setFill()
                dim.fill()
                NSColor.white.setStroke()
                let outline = NSBezierPath(rect: crop)
                outline.lineWidth = 2
                outline.stroke()
            }
        }
    }
}
