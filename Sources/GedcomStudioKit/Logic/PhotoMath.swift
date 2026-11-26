import Foundation

/// An integer rectangle (Java's `java.awt.Rectangle`), so the photo maths keep
/// Java's rounding.
public struct IntRect: Equatable, Hashable {
    public var x, y, width, height: Int
    public init(_ x: Int, _ y: Int, _ width: Int, _ height: Int) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    public var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

public struct IntSize: Equatable {
    public var width, height: Int
    public init(_ width: Int, _ height: Int) { self.width = width; self.height = height }
}

/// The geometry of showing a person's photo: the GEDCOM crop (the part of a
/// picture that shows this person) and fitting the result into a frame.
public enum PhotoMath {

    /// The part of an `imageWidth`×`imageHeight` picture a crop names, kept
    /// inside the picture. A width or height of 0 runs to the picture's edge
    /// (GEDCOM 7 leaves them out); no crop, or one that misses the picture,
    /// is the whole picture.
    public static func cropRect(_ imageWidth: Int, _ imageHeight: Int, _ crop: Model.Crop?) -> IntRect {
        let whole = IntRect(0, 0, imageWidth, imageHeight)
        guard let crop, imageWidth > 0, imageHeight > 0 else { return whole }
        let left = max(0, crop.left)
        let top = max(0, crop.top)
        if left >= imageWidth || top >= imageHeight { return whole }
        let width = crop.width <= 0 ? imageWidth - left : min(crop.width, imageWidth - left)
        let height = crop.height <= 0 ? imageHeight - top : min(crop.height, imageHeight - top)
        if width <= 0 || height <= 0 { return whole }
        return IntRect(left, top, width, height)
    }

    /// Java's `Math.round`: halves go up.
    static func jround(_ d: Double) -> Int { Int((d + 0.5).rounded(.down)) }

    /// The largest part of `source` with the aspect ratio of a `width`×`height`
    /// frame, so the frame is filled without distortion. Centred across;
    /// on a portrait picture it sits higher, where faces are.
    public static func cover(_ source: IntRect, _ width: Int, _ height: Int) -> IntRect {
        if width <= 0 || height <= 0 || source.width <= 0 || source.height <= 0 { return source }
        let want = Double(width) / Double(height)
        let have = Double(source.width) / Double(source.height)
        if abs(want - have) < 1e-9 { return source }
        if have > want {
            let w = max(1, jround(Double(source.height) * want))
            return IntRect(source.x + (source.width - w) / 2, source.y, w, source.height)
        }
        let h = max(1, jround(Double(source.width) / want))
        let spare = source.height - h
        return IntRect(source.x, source.y + jround(Double(spare) * 0.25), source.width, h)
    }

    /// The size of a `width`×`height` picture shrunk to fit in `maxWidth`×`maxHeight`
    /// (never enlarged).
    public static func fit(_ width: Int, _ height: Int, _ maxWidth: Int, _ maxHeight: Int) -> IntSize {
        if width <= 0 || height <= 0 { return IntSize(0, 0) }
        let scale = min(1.0, min(Double(maxWidth) / Double(width), Double(maxHeight) / Double(height)))
        return IntSize(max(1, jround(Double(width) * scale)), max(1, jround(Double(height) * scale)))
    }

    /// Initials for a person without a photo: given name and surname, or the
    /// first two words of the name.
    public static func initials(_ given: String?, _ surname: String?, _ name: String?) -> String {
        let a = firstLetter(given)
        let b = firstLetter(surname)
        if !a.isEmpty || !b.isEmpty { return (a + b).uppercased() }
        let words = (name ?? "").stripped.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var sb = ""
        for w in words where sb.count < 2 { sb += firstLetter(w) }
        return sb.isEmpty ? "?" : sb.uppercased()
    }

    private static func firstLetter(_ s: String?) -> String {
        guard let s else { return "" }
        for ch in s.stripped where ch.isLetter { return String(ch) }
        return ""
    }
}
