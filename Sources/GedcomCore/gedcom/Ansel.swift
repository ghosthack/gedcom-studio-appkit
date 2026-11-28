import Foundation

/// Decoder for ANSEL (ANSI Z39.47), the GEDCOM 5.x legacy character set.
///
/// ANSEL writes combining diacritics *before* their base letter; Unicode
/// writes them after. We reorder and then NFC-normalise, so `0xE2 'a'`
/// becomes the precomposed `á`.
public enum Ansel {
    /// Spacing characters, indexed by byte - 0xA0. `0` = unassigned.
    private static let SPACING: [UInt16] = [
        0x0000, 0x0141, 0x00D8, 0x0110, 0x00DE, 0x00C6, 0x0152, 0x02B9, // A0-A7
        0x00B7, 0x266D, 0x00AE, 0x00B1, 0x01A0, 0x01AF, 0x02BC, 0x0000, // A8-AF
        0x02BB, 0x0142, 0x00F8, 0x0111, 0x00FE, 0x00E6, 0x0153, 0x02BA, // B0-B7
        0x0131, 0x00A3, 0x00F0, 0x0000, 0x01A1, 0x01B0, 0x0000, 0x0000, // B8-BF
        0x00B0, 0x2113, 0x2117, 0x00A9, 0x266F, 0x00BF, 0x00A1, 0x00DF, // C0-C7
        0x20AC, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, // C8-CF
    ]

    /// Combining marks, indexed by byte - 0xE0. `0` = unassigned.
    private static let COMBINING: [UInt16] = [
        0x0309, 0x0300, 0x0301, 0x0302, 0x0303, 0x0304, 0x0306, 0x0307, // E0-E7
        0x0308, 0x030C, 0x030A, 0xFE20, 0xFE21, 0x0315, 0x030B, 0x0310, // E8-EF
        0x0327, 0x0328, 0x0323, 0x0324, 0x0325, 0x0333, 0x0332, 0x0326, // F0-F7
        0x031C, 0x032E, 0xFE22, 0xFE23, 0x0000, 0x0000, 0x0313,         // F8-FE
    ]

    /// Inverse of [decode]: each base letter's combining marks are written
    /// before it. Throws [Charsets.UnmappableException] for characters
    /// ANSEL has no code for.
    public static func encode(_ text: String) throws -> [UInt8] {
        // ANSEL has Ơ and Ư as letters of their own, not as a letter and a horn
        let nfd = text.decomposedStringWithCanonicalMapping
            .jReplace("O\u{031B}", "\u{01A0}").jReplace("o\u{031B}", "\u{01A1}")
            .jReplace("U\u{031B}", "\u{01AF}").jReplace("u\u{031B}", "\u{01B0}")
        let cps = nfd.jCodePoints
        var out = [UInt8]()
        out.reserveCapacity(cps.count)
        var marks = [UInt8]()
        var base: Int64 = -1
        var i = 0
        while i <= cps.count {
            let cp: Int64 = i < cps.count ? Int64(cps[i]) : -1
            let mark = cp < 0 ? -1 : indexOf(COMBINING, cp)
            if mark >= 0 && base >= 0 {
                marks.append(UInt8(0xE0 + mark))
            } else {
                if base >= 0 {
                    out.append(contentsOf: marks)
                    out.append(try byteFor(base))
                    marks.removeAll()
                }
                if cp >= 0 && mark >= 0 { throw Charsets.UnmappableException(codePoint: UInt32(cp), charset: "ANSEL") }
                base = cp
            }
            i += 1
        }
        return out
    }

    private static func byteFor(_ cp: Int64) throws -> UInt8 {
        if cp < 0x80 { return UInt8(cp) }
        let spacing = indexOf(SPACING, cp)
        if spacing > 0 { return UInt8(0xA0 + spacing) }
        throw Charsets.UnmappableException(codePoint: UInt32(cp), charset: "ANSEL")
    }

    private static func indexOf(_ table: [UInt16], _ cp: Int64) -> Int {
        for i in 0..<table.count where table[i] != 0 && Int64(table[i]) == cp { return i }
        return -1
    }

    public static func isCombining(_ b: Int) -> Bool {
        b >= 0xE0 && b <= 0xFE && COMBINING[b - 0xE0] != 0
    }

    public static func decode(_ bytes: [UInt8]) -> String {
        var out = [UInt16]()
        out.reserveCapacity(bytes.count)
        var pending = [UInt16]()
        for raw in bytes {
            let b = Int(raw)
            if isCombining(b) {
                pending.append(COMBINING[b - 0xE0])
                continue
            }
            if b < 0x80 {
                out.append(UInt16(b))
            } else if b >= 0xA1 && b <= 0xCF && SPACING[b - 0xA0] != 0 {
                out.append(SPACING[b - 0xA0])
            } else {
                out.append(0xFFFD)
            }
            if !pending.isEmpty {
                out.append(contentsOf: pending)
                pending.removeAll()
            }
        }
        out.append(contentsOf: pending)
        return String(utf16CodeUnits: out, count: out.count).precomposedStringWithCanonicalMapping
    }
}
