import AppKit
import GedcomClient

/// Entry point of the desktop app, a client of the gedcom-shell daemon. Port
/// of `DesktopApp.java`: finds the running daemon, or starts one (the
/// `gedcom-shell` beside the app, or `GEDCOM_SHELL_DAEMON_CMD`), showing a small
/// progress window if that takes a moment and a friendly error (with Try Again)
/// if it fails; then opens the file named on the command line (or the last one).
@MainActor
public final class DesktopApp: NSObject, NSApplicationDelegate {
    private let home = Home.fromEnvironment()
    private var fileArg: String?
    private var window: MainWindow?
    private var splash: NSWindow?
    private var pendingOpen: [String] = []

    /// Runs the app (never returns).
    public static func main(_ args: [String]) -> Never {
        // `--render-iconset DIR`: the PNGs for the bundle's .icns (scripts/build-app.sh)
        if args.count >= 3, args[1] == "--render-iconset" {
            do {
                try AppIcon.writeIconset(URL(fileURLWithPath: args[2]))
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("gedcom-studio: \(error)\n".utf8))
                exit(1)
            }
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        // `--screenshots OUT FILE.ged`: the development tool that renders every view
        if args.count >= 4, args[1] == "--screenshots" {
            let out = URL(fileURLWithPath: args[2]), ged = URL(fileURLWithPath: args[3]).standardizedFileURL.path
            app.finishLaunching()
            Task { @MainActor in
                do {
                    try await Screenshots.run(out, ged)
                    exit(0)
                } catch {
                    FileHandle.standardError.write(Data("screenshots: \(Api.message(error))\n".utf8))
                    exit(1)
                }
            }
            app.run()
            exit(0)
        }
        let delegate = DesktopApp()
        // the first argument that isn't one of AppKit's own (-NSFoo value)
        var i = 1
        while i < args.count {
            if args[i].hasPrefix("-") { i += 2; continue }
            if !args[i].isBlank { delegate.fileArg = args[i] }
            break
        }
        app.delegate = delegate
        app.run()
        exit(0)
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        if let t = Prefs.theme { Theme.apply(t) }
        connect()
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Finder opens: a .ged dropped on the app or double-clicked.
    public func application(_ sender: NSApplication, openFiles filenames: [String]) {
        if let w = window, let f = filenames.first { w.openFile(f) } else { pendingOpen += filenames }
        sender.reply(toOpenOrPrint: .success)
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let w = window else { return .terminateNow }
        w.requestQuit({
            w.saveState()
            NSApp.reply(toApplicationShouldTerminate: true)
        }, { NSApp.reply(toApplicationShouldTerminate: false) })
        return .terminateLater
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    public func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    private func connect() {
        var shown = false
        let timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                shown = true
                self?.showSplash()
            }
        }
        let home = self.home
        Bg.run({ try DaemonClient.ensure(home, timeout: 25) }, { [weak self] client in
            guard let self else { return }
            timer.invalidate()
            _ = shown
            self.splash?.orderOut(nil)
            self.splash = nil
            let w = MainWindow(connection: Connection(home: home, client: client))
            self.window = w
            w.showWindow(nil)
            w.start(self.pendingOpen.first ?? self.fileArg)
            self.pendingOpen = []
        }, { [weak self] e in
            guard let self else { return }
            timer.invalidate()
            self.splash?.orderOut(nil)
            self.splash = nil
            let a = NSAlert()
            a.messageText = "Couldn't start the daemon"
            a.informativeText = "The gedcom-shell daemon keeps your GEDCOM files open and your edits safe; the app needs it running.\n\n"
                + Api.message(e) + "\n\nDaemon folder: " + home.dir.path + "\nLog: " + home.logFile.path
                + "\n\nThe daemon is started as: " + DaemonClient.daemonCommand().joined(separator: " ")
            a.alertStyle = .critical
            a.icon = AppIcon.image(64)
            a.addButton(withTitle: "Try Again")
            a.addButton(withTitle: "Quit")
            if a.runModal() == .alertFirstButtonReturn { self.connect() } else { NSApp.terminate(nil) }
        })
    }

    private func showSplash() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 112), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.backgroundColor = .windowBackgroundColor
        w.hasShadow = true
        let icon = NSImageView(image: AppIcon.image(56))
        Ui.fixedSize(icon, 56, 56)
        let title = Ui.label(MainWindow.appName)
        title.font = Ui.font(4, bold: true)
        let bar = NSProgressIndicator()
        bar.isIndeterminate = true
        bar.style = .bar
        bar.startAnimation(nil)
        let text = Ui.stack(6, [title, Ui.small("Connecting to the daemon…"), bar])
        let row = Ui.row(16, [icon, text])
        let content = NSView()
        Ui.pin(row, in: content, NSEdgeInsets(top: 20, left: 22, bottom: 20, right: 26))
        w.contentView = content
        w.center()
        w.makeKeyAndOrderFront(nil)
        splash = w
    }
}
