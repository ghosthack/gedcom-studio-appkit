import Foundation

/// ANSI styling that degrades to plain text. Disabled when output is not a
/// terminal, when `NO_COLOR` is set, or with `--no-color`.
public struct Style: Equatable, Sendable {
    public let enabled: Bool

    public init(_ enabled: Bool) { self.enabled = enabled }

    public static let PLAIN = Style(false)

    /// On when standard output is a terminal and `NO_COLOR` is not set.
    public static func auto() -> Style {
        Style(isatty(STDOUT_FILENO) != 0 && isatty(STDIN_FILENO) != 0 && ProcessInfo.processInfo.environment["NO_COLOR"] == nil)
    }

    private func wrap(_ code: String, _ s: String) -> String {
        enabled && !s.isEmpty ? "\u{1B}[" + code + "m" + s + "\u{1B}[0m" : s
    }

    public func bold(_ s: String) -> String { wrap("1", s) }
    public func dim(_ s: String) -> String { wrap("2", s) }
    public func red(_ s: String) -> String { wrap("31", s) }
    public func green(_ s: String) -> String { wrap("32", s) }
    public func yellow(_ s: String) -> String { wrap("33", s) }
    public func blue(_ s: String) -> String { wrap("34", s) }
    public func cyan(_ s: String) -> String { wrap("36", s) }
    public func heading(_ s: String) -> String { wrap("1;36", s) }

    /// Visible width of `s`: ignores ANSI escapes and combining marks,
    /// counts East Asian wide characters as two columns.
    public static func width(_ s: String) -> Int {
        var w = 0
        let cps = s.jCodePoints
        var i = 0
        while i < cps.count {
            let cp = cps[i]
            if cp == 0x1B {
                // skip to the `m`
                var j = i
                while j < cps.count && cps[j] != 0x6D { j += 1 }
                i = j < cps.count ? j + 1 : cps.count
                continue
            }
            if let u = Unicode.Scalar(cp) {
                switch u.properties.generalCategory {
                case .nonspacingMark, .enclosingMark, .format: break
                default: w += isWide(cp) ? 2 : 1
                }
            } else {
                w += 1
            }
            i += 1
        }
        return w
    }

    private static func isWide(_ cp: UInt32) -> Bool {
        cp >= 0x1100 && (cp <= 0x115F || cp >= 0x2E80 && cp <= 0xA4CF || cp >= 0xAC00 && cp <= 0xD7A3
            || cp >= 0xF900 && cp <= 0xFAFF || cp >= 0xFF00 && cp <= 0xFF60 || cp >= 0x1F300 && cp <= 0x1FAFF
            || cp >= 0x20000 && cp <= 0x3FFFD)
    }

    public static func pad(_ s: String, _ width: Int) -> String {
        let w = Style.width(s)
        return w >= width ? s : s + " ".jRepeat(width - w)
    }

    public static func padLeft(_ s: String, _ width: Int) -> String {
        let w = Style.width(s)
        return w >= width ? s : " ".jRepeat(width - w) + s
    }

    /// Joins `words` with `", "` into lines of at most `width` columns,
    /// each starting with `indent` (plain text only).
    public static func wrap(_ words: [String], _ indent: String, _ width: Int) -> String {
        var out = ""
        var line = indent
        for i in 0..<words.count {
            let word = words[i] + (i < words.count - 1 ? "," : "")
            if line.jLength > indent.jLength && Style.width(line + " " + word) > width {
                out += line + "\n"
                line = indent
            }
            line += (line.jLength > indent.jLength ? " " : "") + word
        }
        return out + line
    }

    /// Cuts `s` to at most `max` visible columns, ending with `…`.
    /// Only for plain (unstyled) text.
    public static func truncate(_ s: String, _ max: Int) -> String {
        if width(s) <= max { return s }
        var sb = String.UnicodeScalarView()
        var w = 0
        for u in s.unicodeScalars {
            let cw = width(String(u))
            if w + cw > max - 1 { break }
            sb.append(u)
            w += cw
        }
        return String(sb) + "…"
    }
}
