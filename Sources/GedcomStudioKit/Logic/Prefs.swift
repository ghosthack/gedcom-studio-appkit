import Foundation

/// What the app remembers between runs (`UserDefaults`, Java's `java.util.prefs`):
/// the last file, the people list's sort, the window's place, the sidebar's
/// width, and the theme if the user chose one (otherwise the app follows the
/// system's).
public enum Prefs {
    nonisolated(unsafe) static let defaults = UserDefaults.standard

    /// Off for screenshots and tests, so they leave the user's settings alone
    /// (`GEDCOM_DESKTOP_NO_PREFS=1`, Java's `-Dgedcom.desktop.noPrefs`).
    nonisolated(unsafe) public static var enabled = ProcessInfo.processInfo.environment["GEDCOM_DESKTOP_NO_PREFS"] == nil

    public static var lastFile: String? {
        get { enabled ? defaults.string(forKey: "lastFile") : nil }
        set {
            guard enabled else { return }
            if let newValue { defaults.set(newValue, forKey: "lastFile") } else { defaults.removeObject(forKey: "lastFile") }
        }
    }

    public static var sort: String {
        get { enabled ? defaults.string(forKey: "sort") ?? "name" : "name" }
        set { if enabled { defaults.set(newValue, forKey: "sort") } }
    }

    public static var sidebarWidth: Int {
        get { enabled ? (defaults.object(forKey: "sidebarWidth") as? Int ?? 290) : 290 }
        set { if enabled { defaults.set(newValue, forKey: "sidebarWidth") } }
    }

    /// The window's frame, as `NSStringFromRect` writes it.
    public static var bounds: String? {
        get { enabled ? defaults.string(forKey: "bounds") : nil }
        set { if enabled { defaults.set(newValue, forKey: "bounds") } }
    }

    /// The theme the user chose, or nil to follow the system.
    public static var theme: Theme? {
        get { enabled ? defaults.string(forKey: "theme").flatMap(Theme.init(rawValue:)) : nil }
        set {
            guard enabled else { return }
            if let newValue { defaults.set(newValue.rawValue, forKey: "theme") } else { defaults.removeObject(forKey: "theme") }
        }
    }

    /// View ▸ Hide Divorced Families: person pages leave divorced families out
    /// behind a "Show" link. A view setting of this app only; the file is untouched.
    public static var hideDivorced: Bool {
        get { enabled && defaults.bool(forKey: "hideDivorced") }
        set { if enabled { defaults.set(newValue, forKey: "hideDivorced") } }
    }

    public static var lastDirectory: String {
        get { enabled ? defaults.string(forKey: "lastDirectory") ?? NSHomeDirectory() : NSHomeDirectory() }
        set { if enabled { defaults.set(newValue, forKey: "lastDirectory") } }
    }
}
