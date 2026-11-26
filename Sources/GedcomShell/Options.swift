import Foundation
import GedcomCore

/// getopt-style option spec and parser. Supports `-l`, bundled `-lr`,
/// `-n 5`, `-n5`, `--depth 5`, `--depth=5`, and `--` to end options.
/// Options and positionals may be interleaved.
public final class Options {
    private struct Spec {
        let shortName: String?
        let longName: String
        let arg: String?
        let help: String
        let choices: [String]
    }

    private var specs: [Spec] = []

    public init() {}

    @discardableResult
    public func flag(_ shortName: String?, _ longName: String, _ help: String) -> Options {
        specs.append(Spec(shortName: shortName, longName: longName, arg: nil, help: help, choices: []))
        return self
    }

    /// An option taking a value. An `arg` like `en|es` also lists the
    /// accepted values for tab completion.
    @discardableResult
    public func value(_ shortName: String?, _ longName: String, _ arg: String, _ help: String) -> Options {
        value(shortName, longName, arg, help, arg.jContains("|") ? arg.jSplit("\\|") : [])
    }

    /// An option taking one of `choices` (offered by tab completion).
    @discardableResult
    public func value(_ shortName: String?, _ longName: String, _ arg: String, _ help: String, _ choices: [String]) -> Options {
        specs.append(Spec(shortName: shortName, longName: longName, arg: arg, help: help, choices: choices))
        return self
    }

    /// An option as tab completion sees it: `--long` or `-s`, what it does,
    /// and, if it takes a value, the value's name (`N`, `PATH`) and choices.
    public struct Flag {
        public let name: String
        public let help: String
        public let arg: String?
        public let choices: [String]
        public func takesValue() -> Bool { arg != nil }
    }

    /// Long options, then the short ones.
    public func flags() -> [Flag] {
        var list = specs.map { Flag(name: "--" + $0.longName, help: $0.help, arg: $0.arg, choices: $0.choices) }
        for s in specs { if let sn = s.shortName { list.append(Flag(name: "-" + sn, help: s.help, arg: s.arg, choices: s.choices)) } }
        return list
    }

    public struct Parsed {
        public let values: LinkedMap<String, String>
        public let positionals: [String]
        public func has(_ longName: String) -> Bool { values.containsKey(longName) }
        public func get(_ longName: String) -> String? { values[longName] }
    }

    private static let NEGATIVE_NUMBER = JRegex("-\\d.*")

    public func parse(_ args: [String]) throws -> Parsed {
        var values = LinkedMap<String, String>()
        var positionals: [String] = []
        var byShort: [String: Spec] = [:]
        var byLong: [String: Spec] = [:]
        for s in specs {
            if let sn = s.shortName { byShort[sn] = s }
            byLong[s.longName] = s
        }
        var i = 0
        while i < args.count {
            let a = args[i]
            if a == "--" {
                positionals.append(contentsOf: args[(i + 1)...])
                break
            }
            if a.jStartsWith("--") && a.jLength > 2 {
                let eq = a.jIndexOf("=")
                let name = eq < 0 ? a.jSubstring(2) : a.jSubstring(2, eq)
                guard let spec = byLong[name] else { throw CommandException("unknown option --" + name) }
                if spec.arg == nil {
                    if eq >= 0 { throw CommandException("--" + name + " takes no value") }
                    values.put(spec.longName, "")
                } else if eq >= 0 {
                    values.put(spec.longName, a.jSubstring(eq + 1))
                } else if i + 1 < args.count {
                    i += 1
                    values.put(spec.longName, args[i])
                } else {
                    throw CommandException("--" + name + " needs a value")
                }
            } else if a.jStartsWith("-") && a.jLength > 1 && !Options.NEGATIVE_NUMBER.isMatch(a) {
                let u = Array(a.utf16)
                var j = 1
                while j < u.count {
                    let name = String(utf16CodeUnits: [u[j]], count: 1)
                    guard let spec = byShort[name] else { throw CommandException("unknown option -" + name) }
                    if spec.arg == nil {
                        values.put(spec.longName, "")
                    } else if j + 1 < u.count {
                        values.put(spec.longName, a.jSubstring(j + 1))
                        break
                    } else if i + 1 < args.count {
                        i += 1
                        values.put(spec.longName, args[i])
                    } else {
                        throw CommandException("-" + name + " needs a value")
                    }
                    j += 1
                }
            } else {
                positionals.append(a)
            }
            i += 1
        }
        return Parsed(values: values, positionals: positionals)
    }

    /// Option table for `help`.
    public func describe() -> String {
        var sb = ""
        for s in specs {
            let flag = (s.shortName == nil ? "    " : "-" + s.shortName! + ", ") + "--" + s.longName + (s.arg == nil ? "" : " " + s.arg!)
            sb += "  " + flag.jPadRight(26) + " " + s.help + "\n"
        }
        return sb
    }

    /// A file name with a leading `~/` (or `~` alone) taken as the home
    /// directory, as a shell would before the program saw it.
    public static func home(_ file: String) -> String {
        let home = NSHomeDirectory()
        if !(file == "~" || file.jStartsWith("~/")) { return file }
        return home + file.jSubstring(1)
    }
}
