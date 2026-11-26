import Foundation

/// Works out how a GEDCOM file is really encoded. The header's `CHAR` tag is
/// treated as a hint only: files labelled `ANSEL` are frequently UTF-8 or
/// Latin-1 in practice.
public enum Charsets {

    /// Result of decoding: the text, what the header claimed, what we used,
    /// and whether a byte-order mark preceded the text.
    public struct Decoded: Equatable, Sendable {
        public let text: String
        public let declared: String
        public let detected: String
        public let bom: Bool

        public init(_ text: String, _ declared: String, _ detected: String, _ bom: Bool = false) {
            self.text = text
            self.declared = declared
            self.detected = detected
            self.bom = bom
        }

        public func mismatch() -> Bool {
            !declared.isEmpty && !Decoded.normalise(declared).jEquals(Decoded.normalise(detected))
        }

        private static func normalise(_ name: String) -> String {
            switch name.jUpper().jReplace("-", "") {
            case "UNICODE", "UTF8", "UTF16", "UTF16LE", "UTF16BE": return "UNICODE"
            case "ASCII", "USASCII", "ANSI", "WINDOWS1252", "CP1252": return "ANSI"
            case "LATIN1", "ISO88591": return "LATIN1"
            default: return name.jUpper()
            }
        }
    }

    private static let CHAR_TAG = JRegex("(?m)^\\s*1\\s+CHAR\\s+(\\S+)")

    public static func decode(_ bytes: [UInt8]) -> Decoded {
        if startsWith(bytes, [0xEF, 0xBB, 0xBF]) {
            return Decoded(UnicodeBytes.utf8(bytes[3...]), declared(bytes, 3), "UTF-8", true)
        }
        if startsWith(bytes, [0xFF, 0xFE]) {
            return Decoded(UnicodeBytes.utf16(bytes[2...], littleEndian: true), "", "UTF-16LE", true)
        }
        if startsWith(bytes, [0xFE, 0xFF]) {
            return Decoded(UnicodeBytes.utf16(bytes[2...], littleEndian: false), "", "UTF-16BE", true)
        }
        if bytes.count > 1 && bytes[0] == 0x30 && bytes[1] == 0 {
            return Decoded(UnicodeBytes.utf16(bytes[...], littleEndian: true), "", "UTF-16LE")
        }
        if bytes.count > 1 && bytes[0] == 0 && bytes[1] == 0x30 {
            return Decoded(UnicodeBytes.utf16(bytes[...], littleEndian: false), "", "UTF-16BE")
        }

        let declared = declared(bytes, 0)
        if isAscii(bytes) {
            return Decoded(SingleByte.latin1.decode(bytes), declared, declared.isEmpty ? "ASCII" : declared)
        }
        // Valid multi-byte UTF-8 is overwhelmingly unlikely to be an accident.
        if let utf8 = UnicodeBytes.strictUtf8(bytes) { return Decoded(utf8, declared, "UTF-8") }

        switch declared.jUpper() {
        case "ANSEL":
            return looksLikeAnsel(bytes)
                ? Decoded(Ansel.decode(bytes), declared, "ANSEL")
                : Decoded(cp1252(bytes), declared, "windows-1252")
        case "IBMPC": return Decoded(SingleByte.ibm437.decode(bytes), declared, "IBMPC")
        case "MACINTOSH": return Decoded(SingleByte.macRoman.decode(bytes), declared, "MACINTOSH")
        case "LATIN1", "ISO-8859-1", "ISO8859-1": return Decoded(SingleByte.latin1.decode(bytes), declared, "ISO-8859-1")
        default: return Decoded(cp1252(bytes), declared, "windows-1252")
        }
    }

    private enum Target { case utf8, utf16le, utf16be, single(SingleByte), ascii }

    /// Encodes `text` the way the file was read: same charset, same BOM.
    /// Pure-ASCII files are written in the charset their header declares.
    /// Throws [UnmappableException] naming the first character that the
    /// file's charset cannot hold.
    public static func encode(_ text: String, _ how: Decoded) throws -> [UInt8] {
        let name = how.detected == "ASCII" || how.detected.jEquals(how.declared) ? how.declared : how.detected
        let upper = name.jUpper()
        if upper == "ANSEL" { return try Ansel.encode(text) }
        let cs: Target
        let csName: String
        switch upper {
        case "UTF-8", "UTF8", "UNICODE", "TEXT", "": cs = .utf8; csName = "UTF-8"
        case "UTF-16LE": cs = .utf16le; csName = "UTF-16LE"
        case "UTF-16BE": cs = .utf16be; csName = "UTF-16BE"
        case "IBMPC": cs = .single(.ibm437); csName = "IBM437"
        case "MACINTOSH": cs = .single(.macRoman); csName = "x-MacRoman"
        case "LATIN1", "ISO-8859-1", "ISO8859-1": cs = .single(.latin1); csName = "ISO-8859-1"
        case "ASCII", "US-ASCII": cs = .ascii; csName = "US-ASCII"
        default: cs = .single(.cp1252); csName = "windows-1252"
        }
        let isCp1252 = csName == "windows-1252"
        for cp in text.unicodeScalars.map({ $0.value }) where cp >= 0x80 {
            if isCp1252 && isCp1252Gap(cp) { continue }
            let ok: Bool
            switch cs {
            case .utf8, .utf16le, .utf16be: ok = true
            case .ascii: ok = false
            case .single(let t): ok = t.canEncode(cp)
            }
            if !ok { throw UnmappableException(codePoint: cp, charset: csName) }
        }
        let body: [UInt8]
        switch cs {
        case .utf8: body = Array(text.utf8)
        case .utf16le: body = UnicodeBytes.utf16Bytes(text, littleEndian: true)
        case .utf16be: body = UnicodeBytes.utf16Bytes(text, littleEndian: false)
        case .ascii: body = text.utf16.map { $0 < 0x80 ? UInt8($0) : 0x3F }
        case .single(let t):
            if isCp1252 {
                body = cp1252(text)
            } else {
                body = t.encode(text)
            }
        }
        if !how.bom { return body }
        let bom: [UInt8]
        switch upper {
        case "UTF-16LE": bom = [0xFF, 0xFE]
        case "UTF-16BE": bom = [0xFE, 0xFF]
        default: bom = [0xEF, 0xBB, 0xBF]
        }
        return bom + body
    }

    /// windows-1252 leaves 0x81, 0x8D, 0x8F, 0x90 and 0x9D undefined, and
    /// Java decodes them to U+FFFD, which can't be written back. Like web
    /// browsers, read them as the C1 controls with the same number (U+0081…)
    /// instead, so a file containing them still saves byte for byte.
    private static func isCp1252Gap(_ cp: UInt32) -> Bool {
        cp == 0x81 || cp == 0x8D || cp == 0x8F || cp == 0x90 || cp == 0x9D
    }

    private static func cp1252(_ bytes: [UInt8]) -> String {
        var units = [UInt16]()
        units.reserveCapacity(bytes.count)
        for b in bytes {
            if b < 0x80 { units.append(UInt16(b)); continue }
            let c = SingleByte.cp1252.high[Int(b) - 0x80]
            units.append(c == 0xFFFD && isCp1252Gap(UInt32(b)) ? UInt16(b) : c)
        }
        return String(utf16CodeUnits: units, count: units.count)
    }

    private static func cp1252(_ text: String) -> [UInt8] {
        var bytes = SingleByte.cp1252.encode(text)
        var i = 0
        for u in text.utf16 {
            if isCp1252Gap(UInt32(u)) { bytes[i] = UInt8(u) }
            i += 1
        }
        return bytes
    }

    public struct UnmappableException: MessageError, LocalizedError {
        public let codePoint: UInt32
        public let charset: String
        public let message: String

        public init(codePoint: UInt32, charset: String) {
            self.codePoint = codePoint
            self.charset = charset
            let ch = Unicode.Scalar(codePoint).map { String(Character($0)) } ?? "?"
            message = "the file is " + charset + ", which cannot store '" + ch + "' (U+" + JFormat.hex4(codePoint) + ")"
        }

        public var errorDescription: String? { message }
    }

    /// ANSEL puts a combining mark *before* the letter it decorates, so each
    /// mark byte is followed by a plausible base letter (acute + vowel,
    /// tilde + n/a/o, ...). In Latin-1 the same bytes are accented letters
    /// followed by arbitrary text ("José ", "Gómez"). We vote per high byte.
    static func looksLikeAnsel(_ bytes: [UInt8]) -> Bool {
        var ansel = 0, latin = 0
        for i in 0..<bytes.count {
            let b = Int(bytes[i])
            if b < 0x80 { continue }
            if b >= 0xA1 && b <= 0xC8 { continue } // ANSEL spacing chars; ambiguous
            let next = i + 1 < bytes.count ? Int(bytes[i + 1]) : 0x20
            if Ansel.isCombining(b) && Ansel.isCombining(next) { continue } // stacked marks
            let bases: String?
            switch b {
            case 0xE1, 0xE2, 0xE3, 0xE8: bases = "aeiouyAEIOUYnwNWcszCSZ"
            case 0xE4: bases = "anoeiuANOEIU"
            case 0xE9: bases = "cdenrstzCDENRSTZ"
            case 0xEA: bases = "auAU"
            case 0xF0: bases = "csCSgkltGKLT"
            default: bases = nil
            }
            if let bases, bases.utf16.contains(UInt16(next)) { ansel += 1 } else { latin += 1 }
        }
        return ansel > 0 && latin * 10 <= ansel
    }

    private static func declared(_ bytes: [UInt8], _ offset: Int) -> String {
        let end = offset + min(bytes.count - offset, 4096)
        let head = SingleByte.latin1.decode(Array(bytes[offset..<end]))
        return CHAR_TAG.find(head)?.group(1) ?? ""
    }

    private static func isAscii(_ bytes: [UInt8]) -> Bool { !bytes.contains { $0 >= 0x80 } }

    private static func startsWith(_ bytes: [UInt8], _ prefix: [UInt8]) -> Bool {
        bytes.count >= prefix.count && Array(bytes.prefix(prefix.count)) == prefix
    }
}
