/// The single-byte charsets GEDCOM files use, with Java's tables (bytes
/// 0x80–0xFF; below that they are ASCII), so text decodes and encodes
/// exactly as the Java version does it.
struct SingleByte {
    let name: String
    /// Characters for 0x80…0xFF; 0xFFFD where the charset has none.
    let high: [UInt16]
    private let reverse: [UInt16: UInt8]

    init(name: String, high: [UInt16]) {
        self.name = name
        self.high = high
        var r: [UInt16: UInt8] = [:]
        for (i, c) in high.enumerated() where c != 0xFFFD && r[c] == nil { r[c] = UInt8(0x80 + i) }
        reverse = r
    }

    func decode(_ bytes: [UInt8]) -> String {
        var units = [UInt16]()
        units.reserveCapacity(bytes.count)
        for b in bytes { units.append(b < 0x80 ? UInt16(b) : high[Int(b) - 0x80]) }
        return String(utf16CodeUnits: units, count: units.count)
    }

    func canEncode(_ cp: UInt32) -> Bool { cp < 0x80 || (cp <= 0xFFFF && reverse[UInt16(cp)] != nil) }

    /// Encodes; a character it has no byte for becomes `?`, as `getBytes` does.
    func encode(_ s: String) -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(s.utf16.count)
        for u in s.utf16 {
            if u < 0x80 { out.append(UInt8(u)) } else { out.append(reverse[u] ?? 0x3F) }
        }
        return out
    }

    static let latin1 = SingleByte(name: "ISO-8859-1", high: (0x80...0xFF).map { UInt16($0) })

    static let cp1252 = SingleByte(name: "windows-1252", high: [
        0x20AC, 0xFFFD, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021,
        0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0xFFFD, 0x017D, 0xFFFD,
        0xFFFD, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
        0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0xFFFD, 0x017E, 0x0178,
    ] + (0xA0...0xFF).map { UInt16($0) })

    static let ibm437 = SingleByte(name: "IBM437", high: [
        0x00C7, 0x00FC, 0x00E9, 0x00E2, 0x00E4, 0x00E0, 0x00E5, 0x00E7,
        0x00EA, 0x00EB, 0x00E8, 0x00EF, 0x00EE, 0x00EC, 0x00C4, 0x00C5,
        0x00C9, 0x00E6, 0x00C6, 0x00F4, 0x00F6, 0x00F2, 0x00FB, 0x00F9,
        0x00FF, 0x00D6, 0x00DC, 0x00A2, 0x00A3, 0x00A5, 0x20A7, 0x0192,
        0x00E1, 0x00ED, 0x00F3, 0x00FA, 0x00F1, 0x00D1, 0x00AA, 0x00BA,
        0x00BF, 0x2310, 0x00AC, 0x00BD, 0x00BC, 0x00A1, 0x00AB, 0x00BB,
        0x2591, 0x2592, 0x2593, 0x2502, 0x2524, 0x2561, 0x2562, 0x2556,
        0x2555, 0x2563, 0x2551, 0x2557, 0x255D, 0x255C, 0x255B, 0x2510,
        0x2514, 0x2534, 0x252C, 0x251C, 0x2500, 0x253C, 0x255E, 0x255F,
        0x255A, 0x2554, 0x2569, 0x2566, 0x2560, 0x2550, 0x256C, 0x2567,
        0x2568, 0x2564, 0x2565, 0x2559, 0x2558, 0x2552, 0x2553, 0x256B,
        0x256A, 0x2518, 0x250C, 0x2588, 0x2584, 0x258C, 0x2590, 0x2580,
        0x03B1, 0x00DF, 0x0393, 0x03C0, 0x03A3, 0x03C3, 0x00B5, 0x03C4,
        0x03A6, 0x0398, 0x03A9, 0x03B4, 0x221E, 0x03C6, 0x03B5, 0x2229,
        0x2261, 0x00B1, 0x2265, 0x2264, 0x2320, 0x2321, 0x00F7, 0x2248,
        0x00B0, 0x2219, 0x00B7, 0x221A, 0x207F, 0x00B2, 0x25A0, 0x00A0,
    ])

    static let macRoman = SingleByte(name: "x-MacRoman", high: [
        0x00C4, 0x00C5, 0x00C7, 0x00C9, 0x00D1, 0x00D6, 0x00DC, 0x00E1,
        0x00E0, 0x00E2, 0x00E4, 0x00E3, 0x00E5, 0x00E7, 0x00E9, 0x00E8,
        0x00EA, 0x00EB, 0x00ED, 0x00EC, 0x00EE, 0x00EF, 0x00F1, 0x00F3,
        0x00F2, 0x00F4, 0x00F6, 0x00F5, 0x00FA, 0x00F9, 0x00FB, 0x00FC,
        0x2020, 0x00B0, 0x00A2, 0x00A3, 0x00A7, 0x2022, 0x00B6, 0x00DF,
        0x00AE, 0x00A9, 0x2122, 0x00B4, 0x00A8, 0x2260, 0x00C6, 0x00D8,
        0x221E, 0x00B1, 0x2264, 0x2265, 0x00A5, 0x00B5, 0x2202, 0x2211,
        0x220F, 0x03C0, 0x222B, 0x00AA, 0x00BA, 0x03A9, 0x00E6, 0x00F8,
        0x00BF, 0x00A1, 0x00AC, 0x221A, 0x0192, 0x2248, 0x2206, 0x00AB,
        0x00BB, 0x2026, 0x00A0, 0x00C0, 0x00C3, 0x00D5, 0x0152, 0x0153,
        0x2013, 0x2014, 0x201C, 0x201D, 0x2018, 0x2019, 0x00F7, 0x25CA,
        0x00FF, 0x0178, 0x2044, 0x20AC, 0x2039, 0x203A, 0xFB01, 0xFB02,
        0x2021, 0x00B7, 0x201A, 0x201E, 0x2030, 0x00C2, 0x00CA, 0x00C1,
        0x00CB, 0x00C8, 0x00CD, 0x00CE, 0x00CF, 0x00CC, 0x00D3, 0x00D4,
        0xF8FF, 0x00D2, 0x00DA, 0x00DB, 0x00D9, 0x0131, 0x02C6, 0x02DC,
        0x00AF, 0x02D8, 0x02D9, 0x02DA, 0x00B8, 0x02DD, 0x02DB, 0x02C7,
    ])
}

/// Unicode transforms the way Java's charsets do them.
enum UnicodeBytes {
    /// Strict UTF-8, as a decoder that REPORTs malformed input: nil unless
    /// every sequence is well-formed (no overlongs, surrogates or > U+10FFFF).
    static func strictUtf8(_ b: [UInt8]) -> String? {
        var i = 0
        let n = b.count
        while i < n {
            let c = b[i]
            if c < 0x80 { i += 1; continue }
            var need = 0
            var lo: UInt8 = 0x80, hi: UInt8 = 0xBF
            switch c {
            case 0xC2...0xDF: need = 1
            case 0xE0: need = 2; lo = 0xA0
            case 0xE1...0xEC, 0xEE...0xEF: need = 2
            case 0xED: need = 2; hi = 0x9F
            case 0xF0: need = 3; lo = 0x90
            case 0xF1...0xF3: need = 3
            case 0xF4: need = 3; hi = 0x8F
            default: return nil
            }
            if i + need >= n { return nil } // cut short at the end
            let b1 = b[i + 1]
            if b1 < lo || b1 > hi { return nil }
            var k = 2
            while k <= need {
                if b[i + k] < 0x80 || b[i + k] > 0xBF { return nil }
                k += 1
            }
            i += need + 1
        }
        return String(decoding: b, as: UTF8.self)
    }

    /// Lenient UTF-8: malformed input becomes U+FFFD.
    static func utf8(_ b: ArraySlice<UInt8>) -> String { String(decoding: b, as: UTF8.self) }

    static func utf16(_ b: ArraySlice<UInt8>, littleEndian: Bool) -> String {
        var units = [UInt16]()
        units.reserveCapacity(b.count / 2)
        var i = b.startIndex
        while i + 1 < b.endIndex {
            let x = UInt16(b[i]), y = UInt16(b[i + 1])
            units.append(littleEndian ? x | y << 8 : x << 8 | y)
            i += 2
        }
        var s = String(decoding: units, as: UTF16.self)
        if i < b.endIndex { s += "\u{FFFD}" } // an odd byte left over
        return s
    }

    static func utf16Bytes(_ s: String, littleEndian: Bool) -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(s.utf16.count * 2)
        for u in s.utf16 {
            if littleEndian { out.append(UInt8(u & 0xFF)); out.append(UInt8(u >> 8)) } else { out.append(UInt8(u >> 8)); out.append(UInt8(u & 0xFF)) }
        }
        return out
    }
}
