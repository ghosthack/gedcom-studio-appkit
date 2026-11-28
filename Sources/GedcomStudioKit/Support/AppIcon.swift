import AppKit

/// The app's mark, drawn with Core Graphics: a family tree (one person, two
/// parents, four grandparents) in warm colours on a green rounded square, sized
/// like a macOS icon (the square fills about 80 % of the canvas, with a soft
/// shadow). Port of `AppIcon.java`; also renders the bundle's `.icns`.
public enum AppIcon {
    static let sizes = [16, 20, 24, 32, 48, 64, 128, 256, 512]

    static let greenTop = Ui.rgb(0x3A9A74), greenBottom = Ui.rgb(0x1B5A45)
    static let cream = Ui.rgb(0xF7EEDC), gold = Ui.rgb(0xF5C04E), coral = Ui.rgb(0xEE8466), sky = Ui.rgb(0x86C3E3)

    nonisolated(unsafe) private static var cache: [Int: CGImage] = [:]
    private static let lock = NSLock()

    /// The icon at `size`×`size` pixels.
    public static func render(_ size: Int) -> CGImage {
        lock.lock()
        defer { lock.unlock() }
        if let c = cache[size] { return c }
        let img = draw(size)
        cache[size] = img
        return img
    }

    /// An image for views, sharp on Retina: drawn at twice its point size.
    public static func image(_ points: CGFloat) -> NSImage {
        NSImage(cgImage: render(Int(points * 2)), size: NSSize(width: points, height: points))
    }

    /// Writes the PNGs of an `.iconset` (for `iconutil`) into `dir`.
    public static func writeIconset(_ dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for s in [16, 32, 128, 256, 512] {
            try png(render(s)).write(to: dir.appendingPathComponent("icon_\(s)x\(s).png"))
            try png(render(s * 2)).write(to: dir.appendingPathComponent("icon_\(s)x\(s)@2x.png"))
        }
    }

    static func png(_ img: CGImage) -> Data {
        NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!
    }

    private static func cg(_ c: NSColor, _ alpha: CGFloat? = nil) -> CGColor {
        let x = c.usingColorSpace(.sRGB)!
        return CGColor(srgbRed: x.redComponent, green: x.greenComponent, blue: x.blueComponent, alpha: alpha ?? x.alphaComponent)
    }

    private static func draw(_ size: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Java2D's y runs down: flip so the drawing below reads like the original
        ctx.translateBy(x: 0, y: CGFloat(size))
        ctx.scaleBy(x: 1, y: -1)
        let f = CGFloat(size) / 1024
        ctx.scaleBy(x: f, y: f)
        // small sizes use more of the canvas: there is no room for a shadow
        let small = size <= 32
        let inset: CGFloat = small ? 40 : 100
        let side = 1024 - 2 * inset
        let arc = side * 0.45
        if !small { paintShadow(ctx, inset, side, arc) }
        let square = CGPath(roundedRect: CGRect(x: inset, y: inset, width: side, height: side),
                            cornerWidth: arc / 2, cornerHeight: arc / 2, transform: nil)
        ctx.saveGState()
        ctx.addPath(square)
        ctx.clip()
        let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [cg(greenTop), cg(greenBottom)] as CFArray,
                              locations: [0, 1])!
        ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: inset), end: CGPoint(x: 0, y: inset + side), options: [])
        // a soft light from the top
        let light = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                               colors: [CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 46 / 255), CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0)] as CFArray,
                               locations: [0, 1])!
        ctx.drawRadialGradient(light, startCenter: CGPoint(x: 512, y: inset), startRadius: 0,
                               endCenter: CGPoint(x: 512, y: inset), endRadius: side * 0.8, options: [])
        ctx.restoreGState()

        let k = side / 824  // the tree is laid out for the 824 square
        let ox = inset, oy = inset
        let nodes: [(CGFloat, CGFloat, CGFloat)] = [
            (412, 640, 70),                                          // the person
            (222, 418, 60), (602, 418, 60),                          // parents
            (122, 196, 50), (322, 196, 50), (502, 196, 50), (702, 196, 50), // grandparents
        ]
        let fills = [gold, sky, coral, sky, coral, sky, coral]
        ctx.setLineWidth((small ? 44 : 30) * k)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setStrokeColor(cg(cream))
        for (a, b) in [(0, 1), (0, 2), (1, 3), (1, 4), (2, 5), (2, 6)] {
            let ax = ox + nodes[a].0 * k, ay = oy + nodes[a].1 * k, bx = ox + nodes[b].0 * k, by = oy + nodes[b].1 * k
            let my = (ay + by) / 2
            ctx.move(to: CGPoint(x: ax, y: ay))
            ctx.addCurve(to: CGPoint(x: bx, y: by), control1: CGPoint(x: ax, y: my), control2: CGPoint(x: bx, y: my))
            ctx.strokePath()
        }
        // the trunk, from the person down to the ground
        ctx.move(to: CGPoint(x: ox + nodes[0].0 * k, y: oy + nodes[0].1 * k))
        ctx.addLine(to: CGPoint(x: ox + nodes[0].0 * k, y: oy + 760 * k))
        ctx.strokePath()
        for (i, n) in nodes.enumerated() {
            let r = n.2 * k * (small ? 1.25 : 1)
            let cx = ox + n.0 * k, cy = oy + n.1 * k
            ctx.setFillColor(cg(cream))
            let ring = r + (small ? 22 : 16) * k
            ctx.fillEllipse(in: CGRect(x: cx - ring, y: cy - ring, width: 2 * ring, height: 2 * ring))
            ctx.setFillColor(cg(fills[i]))
            ctx.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
            if !small {
                // a little head-and-shoulders in each disc
                ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 120 / 255))
                let hr = r * 0.32
                ctx.fillEllipse(in: CGRect(x: cx - hr, y: cy - r * 0.55, width: 2 * hr, height: 2 * hr))
                // the shoulders: the top half of an ellipse, closed by its chord
                let er = CGRect(x: cx - r * 0.62, y: cy + r * 0.12, width: r * 1.24, height: r * 1.1)
                let t = CGAffineTransform(translationX: er.midX, y: er.midY).scaledBy(x: er.width / 2, y: er.height / 2)
                let p = CGMutablePath()
                p.addArc(center: .zero, radius: 1, startAngle: 0, endAngle: .pi, clockwise: true, transform: t)
                p.closeSubpath()
                ctx.addPath(p)
                ctx.fillPath()
            }
        }
        return ctx.makeImage()!
    }

    private static func paintShadow(_ ctx: CGContext, _ inset: CGFloat, _ side: CGFloat, _ arc: CGFloat) {
        for i in 0..<18 {
            let a = 0.018 * (1 - CGFloat(i) / 18)
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: (a * 255).rounded() / 255))
            let grow = CGFloat(i) * 2.2
            let r = (arc + grow) / 2
            ctx.addPath(CGPath(roundedRect: CGRect(x: inset - grow, y: inset - grow + 14, width: side + 2 * grow, height: side + 2 * grow),
                               cornerWidth: min(r, (side + 2 * grow) / 2), cornerHeight: min(r, (side + 2 * grow) / 2), transform: nil))
            ctx.fillPath()
        }
    }
}
