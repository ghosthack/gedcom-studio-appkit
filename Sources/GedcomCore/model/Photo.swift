import Foundation

/// One picture linked from a person: the file it is in, its title, and the
/// part of it that shows this person (so one family photo can serve
/// everyone in it). See [Genealogy.photos(_:)].
///
/// `file` is as the GEDCOM wrote it: usually a path relative to the GEDCOM
/// file. [Genealogy.mediaPath(_:)] turns it into a path on disk.
///
/// `date` is when the picture was taken, or [GedDate.EMPTY]. GEDCOM has no
/// standard place for it, so it is read from `DATE` or `_DATE` on the
/// person's link, on the `FILE`, or on the multimedia record, in that order.
public struct Photo: Equatable, Sendable {
    public let file: String
    public let title: String
    public let crop: Crop?
    public let date: GedDate

    public init(_ file: String, _ title: String, _ crop: Crop?, _ date: GedDate = GedDate.EMPTY) {
        self.file = file
        self.title = title
        self.crop = crop
        self.date = date
    }

    private static let IMAGE_TYPES: Set<String> =
        ["jpg", "jpeg", "png", "gif", "bmp", "tif", "tiff", "webp", "heic", "heif", "pcx", "pict", "svg"]

    /// True if a `FILE` says it is an image: by its `FORM` (GEDCOM 7's
    /// `image/jpeg`, 5.5.1's `jpeg`), or, with no `FORM`, by its extension.
    static func isImage(_ file: Node) -> Bool {
        let form = file.text("FORM").jStrip().jLower()
        if !form.isEmpty { return form.jStartsWith("image/") || IMAGE_TYPES.contains(form) }
        let name = file.value.jStrip().jLower()
        let dot = name.jLastIndexOf(".")
        return dot >= 0 && IMAGE_TYPES.contains(name.jSubstring(dot + 1))
    }

    /// The date written on the first of these that has one.
    static func dateOf(_ places: Node...) -> GedDate {
        for n in places {
            for tag in ["DATE", "_DATE"] where !n.text(tag).jIsBlank {
                return GedDate.parse(n.text(tag).jStrip())
            }
        }
        return GedDate.EMPTY
    }

    /// A rectangle of the picture, in its pixels: GEDCOM 7's `CROP`
    /// (`TOP`, `LEFT`, `HEIGHT`, `WIDTH`). A height or width of 0 means
    /// "to the picture's edge", as when GEDCOM 7 leaves them out.
    public struct Crop: Hashable, Sendable {
        public let left: Int
        public let top: Int
        public let width: Int
        public let height: Int

        public init(_ left: Int, _ top: Int, _ width: Int, _ height: Int) {
            self.left = left
            self.top = top
            self.width = width
            self.height = height
        }

        /// Reads a `CROP` structure. Numbers that are missing or unreadable
        /// count as 0; a rectangle with a negative side is no crop at all.
        static func of(_ n: Node) -> Crop? {
            let c = Crop(number(n, "LEFT"), number(n, "TOP"), number(n, "WIDTH"), number(n, "HEIGHT"))
            return c.left < 0 || c.top < 0 || c.width < 0 || c.height < 0 ? nil : c
        }

        private static func number(_ n: Node, _ tag: String) -> Int {
            if let d = JNumber.parseDouble(n.text(tag).jStrip()), d.isFinite, abs(d) < 9.2e18 {
                return Int(clamping: Int64((d + 0.5).rounded(.down)))
            }
            return n.text(tag).jIsBlank ? 0 : -1
        }
    }

    /// The tags a crop is written under: `CROP` is GEDCOM 7's; `_CROP` is
    /// the same structure for 5.5.1 files, which have no standard one.
    static func cropOf(_ link: Node) -> Crop? {
        (link.first("CROP") ?? link.first("_CROP")).flatMap(Crop.of)
    }
}

/// `Double.parseDouble` / `Integer.parseInt`.
public enum JNumber {
    /// Java's decimal floating-point syntax (no hex); nil where it would throw.
    public static func parseDouble(_ s: String) -> Double? {
        let t = s.jStrip()
        if t.isEmpty { return nil }
        if JRegex.cached("[+-]?(NaN|Infinity|((\\d+\\.?\\d*|\\.\\d+)([eE][+-]?\\d+)?)[fFdD]?)").isMatch(t) {
            var x = t
            if let last = x.last, "fFdD".contains(last) { x.removeLast() }
            if x.hasSuffix("Infinity") { return x.hasPrefix("-") ? -.infinity : .infinity }
            if x.hasSuffix("NaN") { return .nan }
            return Double(x)
        }
        return nil
    }

    /// `Integer.parseInt` for decimal text; nil where it would throw.
    public static func parseInt(_ s: String) -> Int? {
        guard JRegex.cached("[+-]?\\d+").isMatch(s), let v = Int(s), v >= Int(Int32.min), v <= Int(Int32.max) else { return nil }
        return v
    }
}
