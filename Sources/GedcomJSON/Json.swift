import Foundation

/// Just enough JSON for the daemon's API, without a library.
///
/// Port of `ged.json.Json`. [write] takes `JsonValue`s, `JsonObject`s (keys in
/// their own order), arrays, strings, numbers, booleans, `nil` and optionals.
/// [parse] gives back a `JsonValue`: objects keep their key order, whole numbers
/// are `.int` (Java's `Long`), others `.double`, and it refuses anything that isn't
/// JSON. The text written is byte for byte what Java writes, including Java's
/// `Double.toString` number format (`1.0E19`, `2.5`, `1.0E-5`).
public enum Json {
    /// A JSON object in the order its keys are given: `obj("a", 1, "b", 2)`.
    public static func obj(_ keysAndValues: Any?...) -> JsonObject {
        precondition(keysAndValues.count % 2 == 0, "odd number of arguments")
        var m = JsonObject()
        var i = 0
        while i < keysAndValues.count {
            m[keysAndValues[i] as! String] = JsonValue(any: keysAndValues[i + 1])
            i += 2
        }
        return m
    }

    public static func write(_ value: Any?) -> String {
        var sb = ""
        write(&sb, JsonValue(any: value))
        return sb
    }

    public static func write(_ value: JsonValue) -> String {
        var sb = ""
        write(&sb, value)
        return sb
    }

    static func write(_ sb: inout String, _ v: JsonValue) {
        switch v {
        case .null: sb += "null"
        case .bool(let b): sb += b ? "true" : "false"
        case .int(let n): sb += String(n)
        case .double(let d): sb += d.isNaN || d.isInfinite ? "null" : javaDouble(d)
        case .string(let s): string(&sb, s)
        case .array(let a):
            sb += "["
            var first = true
            for x in a {
                if !first { sb += "," }
                first = false
                write(&sb, x)
            }
            sb += "]"
        case .object(let m):
            sb += "{"
            var first = true
            for (k, x) in m {
                if !first { sb += "," }
                first = false
                string(&sb, k)
                sb += ":"
                write(&sb, x)
            }
            sb += "}"
        }
    }

    private static let hex = Array("0123456789abcdef")

    static func string(_ sb: inout String, _ s: String) {
        sb += "\""
        var plain = String.UnicodeScalarView()
        for u in s.unicodeScalars {
            switch u {
            case "\"": plain.append(contentsOf: "\\\"".unicodeScalars)
            case "\\": plain.append(contentsOf: "\\\\".unicodeScalars)
            case "\n": plain.append(contentsOf: "\\n".unicodeScalars)
            case "\r": plain.append(contentsOf: "\\r".unicodeScalars)
            case "\t": plain.append(contentsOf: "\\t".unicodeScalars)
            case "\u{8}": plain.append(contentsOf: "\\b".unicodeScalars)
            case "\u{c}": plain.append(contentsOf: "\\f".unicodeScalars)
            default:
                // < and > too, so JSON dropped into a page can't close a <script>
                let c = u.value
                if c < 0x20 || c == 0x3C || c == 0x3E || c == 0x2028 || c == 0x2029 {
                    plain.append(contentsOf: "\\u".unicodeScalars)
                    for shift in stride(from: 12, through: 0, by: -4) {
                        plain.append(hex[Int((c >> UInt32(shift)) & 0xF)].unicodeScalars.first!)
                    }
                } else {
                    plain.append(u)
                }
            }
        }
        sb += String(plain)
        sb += "\""
    }

    /// `Double.toString` as Java 19+ writes it: the shortest digits that read back
    /// as the same double, plain between 10^-3 and 10^7, otherwise `d.dddE±n`.
    public static func javaDouble(_ d: Double) -> String {
        if d == 0 { return d.sign == .minus ? "-0.0" : "0.0" }
        if d.isNaN { return "NaN" }
        if d.isInfinite { return d < 0 ? "-Infinity" : "Infinity" }
        // Swift's description is also the shortest round-tripping digits; take the
        // digits and the decimal exponent out of it and lay them out Java's way.
        var text = "\(d.magnitude)"
        var exp = 0
        if let e = text.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            exp = Int(text[text.index(after: e)...])!
            text = String(text[..<e])
        }
        var intPart = text
        var fracPart = ""
        if let dot = text.firstIndex(of: ".") {
            intPart = String(text[..<dot])
            fracPart = String(text[text.index(after: dot)...])
        }
        var digits = Array(intPart + fracPart)
        // value = 0.d1d2d3... × 10^point
        var point = intPart.count + exp
        while digits.count > 1 && digits.first == "0" { digits.removeFirst(); point -= 1 }
        while digits.count > 1 && digits.last == "0" { digits.removeLast() }
        if digits.count == 1 {
            // Java never settles for one digit: it takes the two-digit decimal
            // closest to the double (4.9E-324, not 5.0E-324), which printf rounds to.
            let two = String(format: "%.1e", d.magnitude)  // "4.9e-324"
            let e = two.firstIndex(of: "e")!
            digits = [two.first!, two[two.index(two.startIndex, offsetBy: 2)]]
            point = Int(two[two.index(after: e)...])! + 1
            if digits.last == "0" { digits.removeLast() }
        }
        let sign = d < 0 ? "-" : ""
        let mag = d.magnitude
        if mag >= 1e-3 && mag < 1e7 {
            if point <= 0 {
                return sign + "0." + String(repeating: "0", count: -point) + String(digits)
            }
            if point >= digits.count {
                return sign + String(digits) + String(repeating: "0", count: point - digits.count) + ".0"
            }
            return sign + String(digits[..<point]) + "." + String(digits[point...])
        }
        let rest = digits.count > 1 ? String(digits[1...]) : "0"
        return sign + String(digits[0]) + "." + rest + "E" + String(point - 1)
    }

    /// What went wrong reading JSON, and where.
    public struct ParseException: Error, CustomStringConvertible, LocalizedError {
        public let message: String
        init(_ message: String, _ at: Int) { self.message = message + " at character " + String(at + 1) }
        public var description: String { message }
        public var errorDescription: String? { message }
    }

    public static func parse(_ text: String) throws -> JsonValue {
        var p = Parser(text)
        p.space()
        let v = try p.value(0)
        p.space()
        if p.i != p.s.count { throw ParseException("unexpected text after the value", p.i) }
        return v
    }

    /// Parses a JSON object (the body of an API request).
    public static func parseObject(_ text: String) throws -> JsonObject {
        if text.allSatisfy({ $0.isWhitespace }) { return JsonObject() }
        if case .object(let m) = try parse(text) { return m }
        throw ParseException("expected a JSON object", 0)
    }

    /// Works on UTF-16 code units, as Java's `String` does, so error positions match.
    private struct Parser {
        static let maxDepth = 64
        let s: [UInt16]
        var i = 0

        init(_ text: String) { s = Array(text.utf16) }

        mutating func space() {
            while i < s.count && (s[i] == 0x20 || s[i] == 0x09 || s[i] == 0x0D || s[i] == 0x0A) { i += 1 }
        }

        func ch(_ at: Int) -> String { String(decoding: [s[at]], as: UTF16.self) }

        mutating func value(_ depth: Int) throws -> JsonValue {
            if depth > Parser.maxDepth { throw ParseException("nested too deeply", i) }
            if i >= s.count { throw ParseException("unexpected end", i) }
            let c = s[i]
            switch c {
            case 0x7B: return try object(depth)
            case 0x5B: return try array(depth)
            case 0x22: return .string(try string())
            case 0x74: return try literal("true", .bool(true))
            case 0x66: return try literal("false", .bool(false))
            case 0x6E: return try literal("null", .null)
            default:
                if c == 0x2D || (c >= 0x30 && c <= 0x39) { return try number() }
                throw ParseException("unexpected '" + ch(i) + "'", i)
            }
        }

        mutating func literal(_ word: String, _ v: JsonValue) throws -> JsonValue {
            let w = Array(word.utf16)
            if i + w.count > s.count || Array(s[i..<i + w.count]) != w {
                throw ParseException("unexpected '" + ch(i) + "'", i)
            }
            i += w.count
            return v
        }

        mutating func object(_ depth: Int) throws -> JsonValue {
            var m = JsonObject()
            i += 1
            space()
            if peek(0x7D) { i += 1; return .object(m) }
            while true {
                space()
                if !peek(0x22) { throw ParseException("expected a key", i) }
                let k = try string()
                space()
                try expect(0x3A)
                space()
                m[k] = try value(depth + 1)
                space()
                if peek(0x2C) { i += 1; continue }
                try expect(0x7D)
                return .object(m)
            }
        }

        mutating func array(_ depth: Int) throws -> JsonValue {
            var a: [JsonValue] = []
            i += 1
            space()
            if peek(0x5D) { i += 1; return .array(a) }
            while true {
                space()
                a.append(try value(depth + 1))
                space()
                if peek(0x2C) { i += 1; continue }
                try expect(0x5D)
                return .array(a)
            }
        }

        mutating func string() throws -> String {
            try expect(0x22)
            var sb: [UInt16] = []
            while true {
                if i >= s.count { throw ParseException("unterminated string", i) }
                let c = s[i]; i += 1
                if c == 0x22 { return String(decoding: sb, as: UTF16.self) }
                if c < 0x20 { throw ParseException("control character in string", i - 1) }
                if c != 0x5C { sb.append(c); continue }
                if i >= s.count { throw ParseException("unterminated string", i) }
                let e = s[i]; i += 1
                switch e {
                case 0x22, 0x5C, 0x2F: sb.append(e)
                case 0x6E: sb.append(0x0A)
                case 0x72: sb.append(0x0D)
                case 0x74: sb.append(0x09)
                case 0x62: sb.append(0x08)
                case 0x66: sb.append(0x0C)
                case 0x75:
                    if i + 4 > s.count { throw ParseException("bad \\u escape", i) }
                    let hex = String(decoding: s[i..<i + 4], as: UTF16.self)
                    guard hex.allSatisfy({ $0.isHexDigit }), let v = UInt16(hex, radix: 16) else { throw ParseException("bad \\u escape", i) }
                    sb.append(v)
                    i += 4
                default:
                    throw ParseException("bad escape \\" + ch(i - 1), i - 1)
                }
            }
        }

        mutating func number() throws -> JsonValue {
            let start = i
            if peek(0x2D) { i += 1 }
            try digits()
            var whole = true
            if peek(0x2E) { whole = false; i += 1; try digits() }
            if peek(0x65) || peek(0x45) {
                whole = false
                i += 1
                if peek(0x2B) || peek(0x2D) { i += 1 }
                try digits()
            }
            let t = String(decoding: s[start..<i], as: UTF16.self)
            if whole, let n = Int64(t) { return .int(n) }
            return .double(Double(t)!)
        }

        mutating func digits() throws {
            let start = i
            while i < s.count && s[i] >= 0x30 && s[i] <= 0x39 { i += 1 }
            if i == start { throw ParseException("expected a digit", i) }
        }

        func peek(_ c: UInt16) -> Bool { i < s.count && s[i] == c }

        mutating func expect(_ c: UInt16) throws {
            if !peek(c) {
                throw ParseException("expected '" + String(decoding: [c], as: UTF16.self) + "'", i)
            }
            i += 1
        }
    }
}
