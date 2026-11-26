import Foundation

/// A `java.util.regex.Pattern` on NSRegularExpression (both ICU-like).
///
/// Java's `\s`, `\d` and `\w` are ASCII-only by default where ICU's are
/// Unicode-wide (ICU's `\s` takes a no-break space, Java's doesn't), so the
/// pattern is rewritten to Java's classes before it is compiled. Offsets
/// are UTF-16, as in Java.
public final class JRegex: @unchecked Sendable {
    public let pattern: String
    private let re: NSRegularExpression
    private let whole: NSRegularExpression
    private let prefix: NSRegularExpression

    public init(_ pattern: String, caseInsensitive: Bool = false) {
        self.pattern = pattern
        let p = JRegex.javaClasses(pattern)
        let opts: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
        do {
            re = try NSRegularExpression(pattern: p, options: opts)
            whole = try NSRegularExpression(pattern: "\\A(?:" + p + ")\\z", options: opts)
            prefix = try NSRegularExpression(pattern: "\\A(?:" + p + ")", options: opts)
        } catch {
            fatalError("bad regex \(pattern): \(error)")
        }
    }

    /// One match: groups by number, UTF-16 offsets.
    public struct Match {
        let result: NSTextCheckingResult
        let text: NSString

        /// Group `i`'s text, or nil if it took no part.
        public func group(_ i: Int = 0) -> String? {
            let r = result.range(at: i)
            return r.location == NSNotFound ? nil : text.substring(with: r)
        }

        public func start(_ i: Int = 0) -> Int { result.range(at: i).location }
        public func end(_ i: Int = 0) -> Int {
            let r = result.range(at: i)
            return r.location == NSNotFound ? -1 : r.location + r.length
        }
    }

    /// `matcher(s).matches()`: the whole text.
    public func matches(_ s: String) -> Match? {
        let ns = s as NSString
        return whole.firstMatch(in: s, options: [], range: NSRange(location: 0, length: ns.length)).map { Match(result: $0, text: ns) }
    }

    public func isMatch(_ s: String) -> Bool { matches(s) != nil }

    /// `matcher(s).lookingAt()`: a prefix of the text.
    public func lookingAt(_ s: String) -> Match? {
        let ns = s as NSString
        return prefix.firstMatch(in: s, options: [], range: NSRange(location: 0, length: ns.length)).map { Match(result: $0, text: ns) }
    }

    /// `matcher(s).find(from)`.
    public func find(_ s: String, from: Int = 0) -> Match? {
        let ns = s as NSString
        if from > ns.length { return nil }
        return re.firstMatch(in: s, options: [], range: NSRange(location: from, length: ns.length - from)).map { Match(result: $0, text: ns) }
    }

    public func findAll(_ s: String) -> [Match] {
        let ns = s as NSString
        return re.matches(in: s, options: [], range: NSRange(location: 0, length: ns.length)).map { Match(result: $0, text: ns) }
    }

    /// `replaceAll` with a function of each match.
    public func replaceAll(_ s: String, _ f: (Match) -> String) -> String {
        let ns = s as NSString
        let all = findAll(s)
        if all.isEmpty { return s }
        var out = ""
        var at = 0
        for m in all {
            let r = m.result.range
            out += ns.substring(with: NSRange(location: at, length: r.location - at))
            out += f(m)
            at = r.location + r.length
        }
        out += ns.substring(from: at)
        return out
    }

    /// `replaceAll(s, literal)`.
    public func replaceAll(_ s: String, literal: String) -> String { replaceAll(s) { _ in literal } }

    /// `replaceAll(s, template)` with Java's `$1` group references.
    public func replaceAll(_ s: String, template: String) -> String { replaceAll(s) { JRegex.expand(template, $0) } }

    /// `replaceFirst`.
    public func replaceFirst(_ s: String, _ f: (Match) -> String) -> String {
        guard let m = find(s) else { return s }
        let ns = s as NSString
        return ns.substring(to: m.start()) + f(m) + ns.substring(from: m.end())
    }

    public func replaceFirst(_ s: String, literal: String) -> String { replaceFirst(s) { _ in literal } }
    public func replaceFirst(_ s: String, template: String) -> String { replaceFirst(s) { JRegex.expand(template, $0) } }

    /// `split(s, limit)`: with limit 0 trailing empty strings go; no match
    /// gives `[s]`; a zero-width match at the start makes no leading "".
    public func split(_ s: String, limit: Int = 0) -> [String] {
        let ns = s as NSString
        var out: [String] = []
        var at = 0
        for m in findAll(s) {
            if limit > 0 && out.count == limit - 1 { break }
            let r = m.result.range
            if r.location == 0 && r.length == 0 { continue }
            if r.length == 0 && r.location == ns.length { continue }
            out.append(ns.substring(with: NSRange(location: at, length: r.location - at)))
            at = r.location + r.length
        }
        if out.isEmpty && at == 0 { return [s] }
        out.append(ns.substring(from: at))
        if limit == 0 {
            while let last = out.last, last.isEmpty { out.removeLast() }
        }
        return out
    }

    private static func expand(_ template: String, _ m: Match) -> String {
        var out = ""
        let t = Array(template.utf16)
        var i = 0
        var lit: [UInt16] = []
        func flush() { out += String(utf16CodeUnits: lit, count: lit.count); lit.removeAll() }
        while i < t.count {
            let c = t[i]
            if c == 0x5C, i + 1 < t.count { lit.append(t[i + 1]); i += 2; continue }
            if c == 0x24, i + 1 < t.count, JChar.isDigit(t[i + 1]) {
                flush()
                out += m.group(Int(t[i + 1] - 0x30)) ?? ""
                i += 2
                continue
            }
            lit.append(c)
            i += 1
        }
        flush()
        return out
    }

    /// Rewrites `\s \S \d \D \w \W` to Java's ASCII classes, and `.` to
    /// one UTF-16 unit as Java has it (ICU's `.` takes `\r\n` whole, so a
    /// match could not end between the two).
    static func javaClasses(_ p: String) -> String {
        let space = " \\t\\n\\x{0B}\\f\\r", digit = "0-9", word = "a-zA-Z0-9_"
        let dotAll = p.contains("(?s")
        let dot = dotAll ? "[\\x{0}-\\x{10FFFF}]" : "[^\\n\\r\\x{85}\\x{2028}\\x{2029}]"
        var out = ""
        let u = Array(p.unicodeScalars)
        var i = 0
        var inClass = 0
        while i < u.count {
            let c = u[i]
            if c == "\\", i + 1 < u.count {
                let n = u[i + 1]
                var body: String? = nil, negated = false
                switch n {
                case "s": body = space
                case "S": body = space; negated = true
                case "d": body = digit
                case "D": body = digit; negated = true
                case "w": body = word
                case "W": body = word; negated = true
                default: break
                }
                if let b = body {
                    if inClass > 0 && !negated { out += b } else { out += (negated ? "[^" : "[") + b + "]" }
                } else {
                    out.unicodeScalars.append(c)
                    out.unicodeScalars.append(n)
                }
                i += 2
                continue
            }
            if c == "." && inClass == 0 {
                out += dot
                i += 1
                continue
            }
            if c == "[" { inClass += 1 } else if c == "]" && inClass > 0 { inClass -= 1 }
            out.unicodeScalars.append(c)
            i += 1
        }
        return out
    }
}

extension String {
    /// `matches(regex)`.
    public func jMatches(_ regex: String) -> Bool { JRegex.cached(regex).isMatch(self) }

    /// `replaceAll(regex, replacement)` with Java's `$n` references.
    public func jReplaceAll(_ regex: String, _ replacement: String) -> String {
        JRegex.cached(regex).replaceAll(self, template: replacement)
    }

    public func jReplaceFirst(_ regex: String, _ replacement: String) -> String {
        JRegex.cached(regex).replaceFirst(self, template: replacement)
    }

    /// `split(regex)` / `split(regex, limit)`.
    public func jSplit(_ regex: String, limit: Int = 0) -> [String] {
        JRegex.cached(regex).split(self, limit: limit)
    }
}

extension JRegex {
    nonisolated(unsafe) private static var cache: [String: JRegex] = [:]
    private static let cacheLock = NSLock()

    /// A compiled pattern, kept for reuse.
    public static func cached(_ pattern: String) -> JRegex {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let r = cache[pattern] { return r }
        let r = JRegex(pattern)
        cache[pattern] = r
        return r
    }
}
