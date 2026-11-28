import AppKit

/// A person's face: their photo (cropped as GEDCOM says) in a circle, or
/// their initials on a colour of their own while there is none.
final class Avatar: NSView {
    let images: Images?
    var person: Model.PersonSummary? { didSet { needsDisplay = true } }
    let size: CGFloat

    init(_ images: Images?, _ person: Model.PersonSummary?, _ size: CGFloat) {
        self.images = images
        self.person = person
        self.size = size
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size).isActive = true
        heightAnchor.constraint(equalToConstant: size).isActive = true
        setContentHuggingPriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        Avatar.paint(in: bounds, images: images, person: person, view: self)
    }

    /// Paints the avatar of `person` in `rect` (a circle).
    static func paint(in rect: CGRect, images: Images?, person: Model.PersonSummary?, view: NSView?) {
        let circle = NSBezierPath(ovalIn: rect)
        let s = Int(rect.width)
        if let p = person, let url = p.photo, let images,
           let photo = images.cover(url, p.photoCrop, p.cropKnown, s, s, view) {
            NSGraphicsContext.saveGraphicsState()
            circle.addClip()
            draw(photo, in: rect)
            NSGraphicsContext.restoreGraphicsState()
            NSColor.black.withAlphaComponent(30 / 255).setStroke()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).stroke()
        } else {
            paintInitials(circle, rect, person)
        }
    }

    /// Draws a CGImage upright in a flipped or unflipped view.
    static func draw(_ img: CGImage, in rect: CGRect) {
        NSImage(cgImage: img, size: rect.size).draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1,
                                                    respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
    }

    static func paintInitials(_ shape: NSBezierPath, _ bounds: CGRect, _ p: Model.PersonSummary?) {
        let seed = p.map { $0.key + $0.name } ?? "?"
        let base = Ui.avatarColor(seed)
        let flipped = NSGraphicsContext.current?.isFlipped ?? false
        let top = Ui.mix(base, .white, 0.12), bottom = Ui.mix(base, .black, 0.08)
        NSGradient(starting: top, ending: bottom)?.draw(in: shape, angle: flipped ? 90 : -90)
        let text = p.map { PhotoMath.initials($0.given, $0.surname, $0.name) } ?? "?"
        let font = NSFont.boldSystemFont(ofSize: max(9, min(bounds.width, bounds.height) * 0.38))
        let str = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
        let sz = str.size()
        str.draw(at: NSPoint(x: bounds.midX - sz.width / 2, y: bounds.midY - sz.height / 2))
    }
}

/// A rounded-rectangle portrait for page headers and the photo strip.
final class Portrait: HoverView {
    let images: Images
    let person: Model.PersonSummary?
    let url: String?
    let crop: Model.Crop?
    let w: CGFloat, h: CGFloat

    /// `url` and `crop` from the person's photo list (crop known), or nil `url`
    /// for the initials.
    init(_ images: Images, _ person: Model.PersonSummary?, _ url: String?, _ crop: Model.Crop?, _ w: CGFloat, _ h: CGFloat) {
        self.images = images
        self.person = person
        self.url = url
        self.crop = crop
        self.w = w
        self.h = h
        super.init(frame: NSRect(x: 0, y: 0, width: w, height: h))
        Ui.fixedSize(self, w, h)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let arc = min(w, h) * 0.22 / 2
        let shape = NSBezierPath(roundedRect: bounds, xRadius: arc, yRadius: arc)
        if let url, let img = images.cover(url, crop, true, Int(w), Int(h), self) {
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            Avatar.draw(img, in: bounds)
            NSGraphicsContext.restoreGraphicsState()
            NSColor.black.withAlphaComponent(36 / 255).setStroke()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: arc, yRadius: arc).stroke()
        } else {
            Avatar.paintInitials(shape, bounds, person)
        }
    }
}
