import Foundation

// Java `String` semantics on Swift strings.
//
// Swift compares and slices strings by grapheme cluster (`"\r\n"` is one
// Character, `é` precomposed equals `e` + combining acute), Java by UTF-16
// unit. Saving must reproduce Java's bytes and listings Java's columns, so
// the ported code goes through these helpers wherever the difference could
// show: indexes and lengths are UTF-16 offsets, comparisons are exact.

extension String {
    /// `length()`: UTF-16 units.
    @inlinable public var jLength: Int { utf16.count }

    /// `isEmpty()` (Swift's is the same, kept for symmetry).
    @inlinable public var jIsEmpty: Bool { utf16.isEmpty }

    /// `equals()`: exact UTF-16 equality, no canonical equivalence.
    public func jEquals(_ other: String) -> Bool { utf16.elementsEqual(other.utf16) }

    /// `equalsIgnoreCase()`.
    public func jEqualsIgnoreCase(_ other: String) -> Bool {
        let a = Array(utf16), b = Array(other.utf16)
        if a.count != b.count { return false }
        for i in 0..<a.count where a[i] != b[i] {
            if !JChar.equalsIgnoreCase(a[i], b[i]) { return false }
        }
        return true
    }

    /// `compareTo()`: lexicographic by UTF-16 unit.
    public func jCompare(_ other: String) -> Int {
        var i = utf16.makeIterator(), j = other.utf16.makeIterator()
        while true {
            switch (i.next(), j.next()) {
            case (nil, nil): return 0
            case (nil, _): return -1
            case (_, nil): return 1
            case let (a?, b?): if a != b { return Int(a) - Int(b) }
            }
        }
    }

    /// `charAt(i)`.
    public func jCharAt(_ i: Int) -> UInt16 { utf16[utf16.index(utf16.startIndex, offsetBy: i)] }

    /// `substring(from, to)` by UTF-16 offsets.
    public func jSubstring(_ from: Int, _ to: Int? = nil) -> String {
        let ns = self as NSString
        let end = to ?? ns.length
        return ns.substring(with: NSRange(location: from, length: end - from))
    }

    /// `indexOf(s, from)`: exact UTF-16 search; -1 if absent.
    public func jIndexOf(_ s: String, from: Int = 0) -> Int {
        let ns = self as NSString
        if from > ns.length { return -1 }
        let start = max(0, from)
        if s.isEmpty { return start }
        let r = ns.range(of: s, options: .literal, range: NSRange(location: start, length: ns.length - start))
        return r.location == NSNotFound ? -1 : r.location
    }

    /// `lastIndexOf(s)`.
    public func jLastIndexOf(_ s: String) -> Int {
        let ns = self as NSString
        if s.isEmpty { return ns.length }
        let r = ns.range(of: s, options: [.literal, .backwards])
        return r.location == NSNotFound ? -1 : r.location
    }

    public func jContains(_ s: String) -> Bool { jIndexOf(s) >= 0 }

    public func jStartsWith(_ s: String) -> Bool {
        let a = utf16, b = s.utf16
        return a.count >= b.count && a.prefix(b.count).elementsEqual(b)
    }

    public func jEndsWith(_ s: String) -> Bool {
        let a = utf16, b = s.utf16
        return a.count >= b.count && a.suffix(b.count).elementsEqual(b)
    }

    /// `regionMatches(true, 0, prefix, 0, prefix.length())`.
    public func jStartsWithIgnoreCase(_ prefix: String) -> Bool {
        let a = Array(utf16), b = Array(prefix.utf16)
        if b.count > a.count { return false }
        for i in 0..<b.count where a[i] != b[i] && !JChar.equalsIgnoreCase(a[i], b[i]) { return false }
        return true
    }

    /// `replace(CharSequence, CharSequence)`: every exact occurrence.
    public func jReplace(_ target: String, _ replacement: String) -> String {
        if target.isEmpty { return self }
        return (self as NSString).replacingOccurrences(of: target, with: replacement, options: .literal,
                                                       range: NSRange(location: 0, length: (self as NSString).length))
    }

    /// `strip()`: removes leading and trailing `Character.isWhitespace`.
    public func jStrip() -> String {
        let s = Array(unicodeScalars)
        var a = 0, b = s.count
        while a < b && JChar.isWhitespace(s[a].value) { a += 1 }
        while b > a && JChar.isWhitespace(s[b - 1].value) { b -= 1 }
        if a == 0 && b == s.count { return self }
        var out = String.UnicodeScalarView()
        out.append(contentsOf: s[a..<b])
        return String(out)
    }

    public func jStripLeading() -> String {
        let s = Array(unicodeScalars)
        var a = 0
        while a < s.count && JChar.isWhitespace(s[a].value) { a += 1 }
        var out = String.UnicodeScalarView()
        out.append(contentsOf: s[a...])
        return String(out)
    }

    public func jStripTrailing() -> String {
        let s = Array(unicodeScalars)
        var b = s.count
        while b > 0 && JChar.isWhitespace(s[b - 1].value) { b -= 1 }
        if b == s.count { return self }
        var out = String.UnicodeScalarView()
        out.append(contentsOf: s[..<b])
        return String(out)
    }

    /// `isBlank()`.
    public var jIsBlank: Bool { unicodeScalars.allSatisfy { JChar.isWhitespace($0.value) } }

    /// `toUpperCase(Locale.ROOT)`.
    public func jUpper() -> String { uppercased(with: Locale(identifier: "en_US_POSIX")) }

    /// `toLowerCase(Locale.ROOT)`.
    public func jLower() -> String { lowercased(with: Locale(identifier: "en_US_POSIX")) }

    /// `lines()`: split at `\n`, `\r` or `\r\n`; no empty last line.
    public func jLines() -> [String] {
        var out: [String] = []
        var cur: [UInt16] = []
        let u = Array(utf16)
        var i = 0
        var pending = false
        while i < u.count {
            let c = u[i]
            if c == 10 || c == 13 {
                out.append(String(utf16CodeUnits: cur, count: cur.count))
                cur.removeAll()
                if c == 13 && i + 1 < u.count && u[i + 1] == 10 { i += 1 }
                pending = false
            } else {
                cur.append(c)
                pending = true
            }
            i += 1
        }
        if pending { out.append(String(utf16CodeUnits: cur, count: cur.count)) }
        return out
    }

    /// `repeat(n)`.
    public func jRepeat(_ n: Int) -> String { n <= 0 ? "" : String(repeating: self, count: n) }

    /// `String.format("%-Ns", s)`: pads to `n` UTF-16 units.
    public func jPadRight(_ n: Int) -> String {
        let len = jLength
        return len >= n ? self : self + " ".jRepeat(n - len)
    }

    /// `String.format("%Ns", s)`.
    public func jPadLeft(_ n: Int) -> String {
        let len = jLength
        return len >= n ? self : " ".jRepeat(n - len) + self
    }

    /// The code points, as `codePoints()` would give them.
    public var jCodePoints: [UInt32] { unicodeScalars.map { $0.value } }
}

/// `Character` statics.
public enum JChar {
    /// `Character.isWhitespace(cp)`.
    public static func isWhitespace(_ cp: UInt32) -> Bool {
        switch cp {
        case 0x09...0x0D, 0x1C...0x1F: return true
        case 0x00A0, 0x2007, 0x202F: return false
        default:
            guard let s = Unicode.Scalar(cp) else { return false }
            switch s.properties.generalCategory {
            case .spaceSeparator, .lineSeparator, .paragraphSeparator: return true
            default: return false
            }
        }
    }

    public static func isWhitespace(_ c: UInt16) -> Bool { isWhitespace(UInt32(c)) }

    /// `Character.toLowerCase(char) == Character.toLowerCase(char)` (and upper), as
    /// `regionMatches(true, …)` compares.
    public static func equalsIgnoreCase(_ a: UInt16, _ b: UInt16) -> Bool {
        if a == b { return true }
        let ua = toUpper(a), ub = toUpper(b)
        if ua == ub { return true }
        return toLower(ua) == toLower(ub)
    }

    public static func toLower(_ c: UInt16) -> UInt16 {
        if c >= 0x41 && c <= 0x5A { return c + 32 }
        if c < 0x80 { return c }
        guard let s = Unicode.Scalar(UInt32(c)), let m = s.properties.lowercaseMapping.unicodeScalars.first,
              s.properties.lowercaseMapping.unicodeScalars.count == 1, m.value <= 0xFFFF else { return c }
        return UInt16(m.value)
    }

    public static func toUpper(_ c: UInt16) -> UInt16 {
        if c >= 0x61 && c <= 0x7A { return c - 32 }
        if c < 0x80 { return c }
        guard let s = Unicode.Scalar(UInt32(c)), let m = s.properties.uppercaseMapping.unicodeScalars.first,
              s.properties.uppercaseMapping.unicodeScalars.count == 1, m.value <= 0xFFFF else { return c }
        return UInt16(m.value)
    }

    public static func isHighSurrogate(_ c: UInt16) -> Bool { c >= 0xD800 && c <= 0xDBFF }
    public static func isLowSurrogate(_ c: UInt16) -> Bool { c >= 0xDC00 && c <= 0xDFFF }

    /// `Character.getType(cp) == NON_SPACING_MARK`.
    public static func isNonSpacingMark(_ cp: UInt32) -> Bool {
        Unicode.Scalar(cp)?.properties.generalCategory == .nonspacingMark
    }

    public static func isDigit(_ c: UInt16) -> Bool { c >= 0x30 && c <= 0x39 }
}

/// Number formatting as `String.format` does it.
public enum JFormat {
    /// `"%0Nd"`.
    public static func zeroPad(_ n: Int, _ width: Int) -> String {
        let s = String(abs(n))
        let padded = s.count >= width - (n < 0 ? 1 : 0) ? s : String(repeating: "0", count: width - (n < 0 ? 1 : 0) - s.count) + s
        return n < 0 ? "-" + padded : padded
    }

    /// `"%04X"`.
    public static func hex4(_ n: UInt32) -> String {
        let s = String(n, radix: 16, uppercase: true)
        return s.count >= 4 ? s : String(repeating: "0", count: 4 - s.count) + s
    }
}
