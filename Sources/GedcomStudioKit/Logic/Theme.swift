import AppKit

/// Light or dark: AppKit's own aqua look in either, following the system unless
/// the user picked one (the toolbar's sun/moon, View ▸ Appearance).
///
/// Java needs FlatLaf, a launch-time system property and an Objective-C call
/// through the FFM API to theme the window chrome; here `NSApp.appearance` does
/// all of it, and `nil` follows the system live without polling.
public enum Theme: String {
    case light = "LIGHT", dark = "DARK"

    public var other: Theme { self == .light ? .dark : .light }
    public var isDark: Bool { self == .dark }

    /// The system's current choice, or light when it can't be told.
    @MainActor public static func fromSystem() -> Theme {
        let name = NSApp?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
        if let name { return name == .darkAqua ? .dark : .light }
        return detect("Mac OS X") ?? .light
    }

    /// The appearance a running app now shows.
    @MainActor public static func current() -> Theme {
        NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
    }

    /// Switches the running app to this theme, or (nil) back to the system's.
    @MainActor public static func apply(_ theme: Theme?) {
        switch theme {
        case .light?: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark?: NSApp.appearance = NSAppearance(named: .darkAqua)
        case nil: NSApp.appearance = nil
        }
    }

    // ---- detecting the system's choice (Java's detectors, kept for tests and parity) -----

    static func detect(_ osName: String) -> Theme? {
        let os = osName.lowercased()
        if os.contains("mac") {
            guard let r = run(["/usr/bin/defaults", "read", "-g", "AppleInterfaceStyle"]) else { return nil }
            return parseMac(r.exit, r.output)
        }
        return nil
    }

    /// `defaults read -g AppleInterfaceStyle`: the key exists only in dark mode.
    public static func parseMac(_ exit: Int32, _ output: String) -> Theme {
        exit == 0 && output.stripped.caseInsensitiveCompare("dark") == .orderedSame ? .dark : .light
    }

    public static func parseWindows(_ output: String) -> Theme? {
        for line in output.components(separatedBy: .newlines) {
            let f = line.stripped.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            if f.count >= 3 && f[0].caseInsensitiveCompare("AppsUseLightTheme") == .orderedSame {
                if f.last!.caseInsensitiveCompare("0x0") == .orderedSame { return .dark }
                if f.last!.caseInsensitiveCompare("0x1") == .orderedSame { return .light }
            }
        }
        return nil
    }

    public static func parseGnome(_ output: String) -> Theme? {
        let v = output.stripped.replacingOccurrences(of: "'", with: "")
        if v == "prefer-dark" { return .dark }
        if v == "prefer-light" { return .light }
        return nil
    }

    private static func run(_ command: [String]) -> (exit: Int32, output: String)? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: command[0])
        p.arguments = Array(command.dropFirst())
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
