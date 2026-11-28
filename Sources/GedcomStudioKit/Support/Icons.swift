import AppKit

/// Line icons in the Lucide style (SVG path data on a 24×24 grid, stroked 2
/// wide with round ends), drawn rather than shipped. They are template images,
/// so buttons and image views tint them with their own colour and they follow
/// the theme; [tinted] fixes a colour instead.
public enum Icons {
    public static let catalog: [String: String] = [
        "back": "M19 12H5M12 19l-7-7 7-7",
        "forward": "M5 12h14M12 5l7 7-7 7",
        "home": "M3 10.5 12 3l9 7.5M5 9v11a1 1 0 0 0 1 1h4v-6h4v6h4a1 1 0 0 0 1-1V9",
        "edit": "M17 3a2.85 2.85 0 1 1 4 4L7.5 20.5 2 22l1.5-5.5ZM15 5l4 4",
        "userPlus": "M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2M13 7a4 4 0 1 1-8 0 4 4 0 0 1 8 0zM19 8v6M22 11h-6",
        "user": "M19 21v-2a4 4 0 0 0-4-4H9a4 4 0 0 0-4 4v2M16 7a4 4 0 1 1-8 0 4 4 0 0 1 8 0z",
        "users": "M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2M13 7a4 4 0 1 1-8 0 4 4 0 0 1 8 0zM22 21v-2a4 4 0 0 0-3-3.87M16 3.13a4 4 0 0 1 0 7.75",
        "save": "M19 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h11l5 5v11a2 2 0 0 1-2 2zM17 21v-8H7v8M7 3v5h8",
        "sun": "M12 17a5 5 0 1 0 0-10 5 5 0 0 0 0 10zM12 1v2M12 21v2M4.22 4.22l1.42 1.42M18.36 18.36l1.42 1.42"
            + "M1 12h2M21 12h2M4.22 19.78l1.42-1.42M18.36 5.64l1.42-1.42",
        "moon": "M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z",
        "search": "M11 19a8 8 0 1 0 0-16 8 8 0 0 0 0 16zM21 21l-4.35-4.35",
        "sort": "M3 16l4 4 4-4M7 20V4M21 8l-4-4-4 4M17 4v16",
        "folderOpen": "M6 14l1.5-2.9A2 2 0 0 1 9.24 10H20a2 2 0 0 1 1.94 2.5l-1.54 6a2 2 0 0 1-1.95 1.5H4a2 2 0 0 1-2-2V5"
            + "a2 2 0 0 1 2-2h3.9a2 2 0 0 1 1.69.9l.81 1.2a2 2 0 0 0 1.67.9H18a2 2 0 0 1 2 2v2",
        // ancestors: a person on the left branching to two on the right
        "ancestors": "M2 9.5h5v5H2zM17 3h5v5h-5zM17 16h5v5h-5zM7 12h5M12 5.5v13M12 5.5h5M12 18.5h5",
        // descendants: one at the top branching down
        "descendants": "M9.5 2h5v5h-5zM3 17h5v5H3zM16 17h5v5h-5zM12 7v5M5.5 12h13M5.5 12v5M18.5 12v5",
        "note": "M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8zM14 2v6h6M16 13H8M16 17H8M10 9H8",
        "source": "M4 19.5A2.5 2.5 0 0 1 6.5 17H20M6.5 2H20v20H6.5A2.5 2.5 0 0 1 4 19.5v-15A2.5 2.5 0 0 1 6.5 2z",
        "media": "M5 3h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2zM10.5 8.5a2 2 0 1 1-4 0 2 2 0 0 1 4 0zM21 15l-5-5L5 21",
        "family": "M9 13a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM15 13a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM3 21v-1a5 5 0 0 1 5-5h8a5 5 0 0 1 5 5v1",
        "warning": "M10.29 3.86 1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0zM12 9v4M12 17h.01",
        "link": "M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71",
        "unlink": "M18.84 12.25l1.72-1.71a5 5 0 0 0-7.07-7.07l-1.72 1.71M5.17 11.75l-1.71 1.71a5 5 0 0 0 7.07 7.07l1.71-1.71"
            + "M8 2v3M2 8h3M16 22v-3M22 16h-3",
        "chevronDown": "M6 9l6 6 6-6",
        "chevronRight": "M9 6l6 6-6 6",
        "chevronLeft": "M15 6l-6 6 6 6",
        "plus": "M12 5v14M5 12h14",
        "close": "M18 6 6 18M6 6l12 12",
        "external": "M15 3h6v6M10 14 21 3M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6",
        "calendar": "M5 4h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2zM16 2v4M8 2v4M3 10h18",
        "pin": "M20 10c0 6-8 12-8 12s-8-6-8-12a8 8 0 0 1 16 0zM15 10a3 3 0 1 1-6 0 3 3 0 0 1 6 0z",
        "file": "M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8zM14 2v6h6",
        "refresh": "M20 11a8.1 8.1 0 0 0-15.5-2M4 4v5h5M4 13a8.1 8.1 0 0 0 15.5 2M20 20v-5h-5",
        "check": "M20 6 9 17l-5-5",
        "info": "M12 22a10 10 0 1 0 0-20 10 10 0 0 0 0 20zM12 16v-4M12 8h.01",
    ]

    nonisolated(unsafe) private static var paths: [String: CGPath] = [:]
    private static let lock = NSLock()

    static func path(_ name: String) -> CGPath {
        lock.lock()
        defer { lock.unlock() }
        if let p = paths[name] { return p }
        let p = try! parse(catalog[name]!)
        paths[name] = p
        return p
    }

    /// The icon `name` at `size` points, as a template image.
    public static func image(_ name: String, _ size: CGFloat) -> NSImage {
        let img = draw(path(name), size, nil)
        img.isTemplate = true
        img.accessibilityDescription = name
        return img
    }

    /// The icon in a fixed colour (a dynamic colour follows the theme).
    public static func tinted(_ name: String, _ size: CGFloat, _ color: NSColor) -> NSImage {
        draw(path(name), size, color)
    }

    static func draw(_ path: CGPath, _ size: CGFloat, _ color: NSColor?) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            guard let g = NSGraphicsContext.current?.cgContext else { return false }
            g.scaleBy(x: size / 24, y: size / 24)
            g.addPath(path)
            // a little heavier when small, so 14 pt icons don't look faint
            g.setLineWidth(size <= 14 ? 2.2 : 2)
            g.setLineCap(.round)
            g.setLineJoin(.round)
            g.setStrokeColor((color ?? .black).cgColor)
            g.strokePath()
            return true
        }
    }

    /// A record kind's icon name (`notes`, `sources`, `media`, `families`, `person`, `family`).
    public static func forKind(_ kind: String) -> String {
        switch kind {
        case "notes": return "note"
        case "sources": return "source"
        case "media": return "media"
        case "families", "family": return "family"
        default: return "user"
        }
    }

    // ---- SVG path data: M L H V C S Q T A Z, absolute and relative --------------------

    public struct PathError: Error, CustomStringConvertible {
        public let description: String
    }

    public static func parse(_ data: String) throws -> CGPath {
        let path = CGMutablePath()
        var input = Cursor(Array(data))
        var cmd: Character = "\0"
        var x: CGFloat = 0, y: CGFloat = 0, sx: CGFloat = 0, sy: CGFloat = 0, cx: CGFloat = 0, cy: CGFloat = 0
        var prev: Character = "\0"
        while input.more() {
            let c = input.command()
            if c != "\0" { cmd = c }
            else if cmd == "M" { cmd = "L" }
            else if cmd == "m" { cmd = "l" }
            else if cmd == "\0" { throw PathError(description: "path data starts with a number: " + data) }
            let rel = cmd.isLowercase
            let ox = rel ? x : 0, oy = rel ? y : 0
            switch Character(cmd.uppercased()) {
            case "M":
                x = try input.num() + ox; y = try input.num() + oy
                path.move(to: CGPoint(x: x, y: y))
                sx = x; sy = y
            case "L":
                x = try input.num() + ox; y = try input.num() + oy
                path.addLine(to: CGPoint(x: x, y: y))
            case "H":
                x = try input.num() + ox
                path.addLine(to: CGPoint(x: x, y: y))
            case "V":
                y = try input.num() + oy
                path.addLine(to: CGPoint(x: x, y: y))
            case "C":
                let x1 = try input.num() + ox, y1 = try input.num() + oy, x2 = try input.num() + ox, y2 = try input.num() + oy
                x = try input.num() + ox; y = try input.num() + oy
                path.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
                cx = x2; cy = y2
            case "S":
                let smooth = "CcSs".contains(prev)
                let x1 = smooth ? 2 * x - cx : x, y1 = smooth ? 2 * y - cy : y
                let x2 = try input.num() + ox, y2 = try input.num() + oy
                x = try input.num() + ox; y = try input.num() + oy
                path.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
                cx = x2; cy = y2
            case "Q":
                let x1 = try input.num() + ox, y1 = try input.num() + oy
                x = try input.num() + ox; y = try input.num() + oy
                path.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: x1, y: y1))
                cx = x1; cy = y1
            case "T":
                let smooth = "QqTt".contains(prev)
                let x1 = smooth ? 2 * x - cx : x, y1 = smooth ? 2 * y - cy : y
                x = try input.num() + ox; y = try input.num() + oy
                path.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: x1, y: y1))
                cx = x1; cy = y1
            case "A":
                let rx = try input.num(), ry = try input.num()
                _ = try input.num()
                let large = try input.flag(), sweep = try input.flag()
                let ex = try input.num() + ox, ey = try input.num() + oy
                arc(path, x, y, rx, ry, large, sweep, ex, ey)
                x = ex; y = ey
            case "Z":
                path.closeSubpath()
                x = sx; y = sy
            default:
                throw PathError(description: "unsupported path command '\(cmd)'")
            }
            prev = cmd
        }
        return path
    }

    /// SVG's endpoint arc as centre parameters (unrotated ellipses; SVG appendix F.6.5).
    private static func arc(_ path: CGMutablePath, _ x0: CGFloat, _ y0: CGFloat, _ rx0: CGFloat, _ ry0: CGFloat,
                            _ large: Bool, _ sweep: Bool, _ x1: CGFloat, _ y1: CGFloat) {
        var rx = Double(rx0), ry = Double(ry0)
        if rx == 0 || ry == 0 {
            path.addLine(to: CGPoint(x: x1, y: y1))
            return
        }
        let dx2 = Double(x0 - x1) / 2, dy2 = Double(y0 - y1) / 2
        let lambda = dx2 * dx2 / (rx * rx) + dy2 * dy2 / (ry * ry)
        if lambda > 1 {
            rx *= lambda.squareRoot()
            ry *= lambda.squareRoot()
        }
        let rxs = rx * rx, rys = ry * ry
        let num = rxs * rys - rxs * dy2 * dy2 - rys * dx2 * dx2
        let den = rxs * dy2 * dy2 + rys * dx2 * dx2
        let co = (large == sweep ? -1.0 : 1.0) * max(0, num / den).squareRoot()
        let ccx = co * rx * dy2 / ry + Double(x0 + x1) / 2
        let ccy = -co * ry * dx2 / rx + Double(y0 + y1) / 2
        let t1 = atan2((Double(y0) - ccy) / ry, (Double(x0) - ccx) / rx)
        let t2 = atan2((Double(y1) - ccy) / ry, (Double(x1) - ccx) / rx)
        var d = t2 - t1
        if sweep && d < 0 { d += 2 * .pi } else if !sweep && d > 0 { d -= 2 * .pi }
        // an ellipse is a scaled circle: draw the arc on a unit circle through a transform
        let t = CGAffineTransform(translationX: ccx, y: ccy).scaledBy(x: rx, y: ry)
        path.addArc(center: .zero, radius: 1, startAngle: t1, endAngle: t1 + d, clockwise: d < 0, transform: t)
    }

    private struct Cursor {
        let s: [Character]
        var i = 0
        init(_ s: [Character]) { self.s = s }

        mutating func skip() { while i < s.count && (s[i] == " " || s[i] == ",") { i += 1 } }
        mutating func more() -> Bool { skip(); return i < s.count }

        mutating func command() -> Character {
            skip()
            let c = s[i]
            if c.isLetter && c != "e" && c != "E" { i += 1; return c }
            return "\0"
        }

        /// An arc flag: a single 0 or 1, which SVG lets run into the next number.
        mutating func flag() throws -> Bool {
            skip()
            let c = s[i]; i += 1
            if c != "0" && c != "1" { throw PathError(description: "bad arc flag at \(i - 1) in \(String(s))") }
            return c == "1"
        }

        mutating func num() throws -> CGFloat {
            skip()
            let start = i
            if i < s.count && (s[i] == "-" || s[i] == "+") { i += 1 }
            var dot = false
            while i < s.count {
                let c = s[i]
                if c.isASCII && c.isNumber { i += 1 } else if c == "." && !dot { dot = true; i += 1 } else { break }
            }
            guard i > start, let v = Double(String(s[start..<i])) else {
                throw PathError(description: "expected a number at \(start) in \(String(s))")
            }
            return CGFloat(v)
        }
    }
}
