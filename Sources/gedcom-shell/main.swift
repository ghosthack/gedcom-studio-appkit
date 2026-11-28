import Foundation
import GedcomClient
import GedcomCore
import GedcomDaemon
import GedcomJSON
import GedcomShell

// Port of ged.Main: the command-line shell, and the daemon (`gedcom-shell daemon …`).
// The Swift port's defaults differ from Java's: home ~/.gedcom-shell-swift, port 7390.

let USAGE = """
    usage: gedcom-shell [OPTIONS] FILE.ged
           gedcom-shell daemon [run|start|stop|status|pair|token] [OPTIONS]
           gedcom-shell web [FILE.ged]

    Browse a GEDCOM file like a filesystem. Commands: ls, cd, pwd, show, tree, find,
    edit, add, link, unlink, save.

      -c, --command CMDS   run CMDS (';'-separated) and exit
      -H, --home ID        home person for `cd` and `~` (default: first person)
          --no-color       disable ANSI colours (also honours NO_COLOR)
      -S, --standalone     work on the file in this process only, without the daemon
      -h, --help           show this help

    The shell runs in the gedcom-shell daemon, which it starts when needed, so
    the web app and the desktop app see your edits as you make them (and you
    theirs). Scripted runs (-c, or piped input) use the daemon only if it is
    already running. See `gedcom-shell daemon --help`.

    Without -c, reads commands interactively, or from stdin when piped:
      echo 'find -b 1500..1550; tree -a /found/1' | gedcom-shell royals.ged

    """

let DAEMON_USAGE = """
    usage: gedcom-shell daemon COMMAND [OPTIONS]

    The daemon holds open GEDCOM files for the shell, the web app and the
    desktop app, so they all see one set of edits. It keeps them until they
    are saved; stopped with unsaved edits, it writes copies to its recovery
    folder first.

      start                 start it in the background (if it isn't running)
      run                   run it in this terminal (for launchd, systemd, ...)
          --port N          listen on port N (default \(Server.DEFAULT_PORT), or `port` in
                            ~/\(Home.defaultDirName)/daemon.properties)
          --bind ADDRESS    listen on ADDRESS (default 127.0.0.1, this computer
                            only; 0.0.0.0 for the local network)
          --tls KEYSTORE    serve HTTPS with this PKCS#12 keystore (password in
                            GEDCOM_SHELL_TLS_PASSWORD; JKS is not supported)
          --web-dir DIR     serve the web app from DIR (for working on it)
      stop [--force]        stop it; --force even with unsaved edits
      status                where it listens and which files it has open
      pair [FILE.ged]       print the address that pairs a browser or phone
      token --rotate        replace the token (paired devices must pair again)

    From another device: `tailscale serve --bg \(Server.DEFAULT_PORT)` puts the daemon on your
    tailnet over HTTPS; open the `pair` address there with the tailnet name.

    """

let out = PrintStream.standardOutput
let err = PrintStream.standardError

func usage(_ problem: String) -> Int32 {
    err.println("gedcom-shell: " + problem)
    err.print(USAGE)
    return 2
}

/// `Path.of(file).toAbsolutePath().toString()`.
func absolute(_ file: String) -> String {
    let p = file.hasPrefix("/") ? file : FileManager.default.currentDirectoryPath + "/" + file
    // Path.toString drops doubled and trailing slashes
    let parts = p.split(separator: "/", omittingEmptySubsequences: true)
    return "/" + parts.joined(separator: "/")
}

/// `String.valueOf` of a JSON value.
func text(_ v: JsonValue?) -> String { v.map { $0.string ?? Json.write($0) } ?? "null" }

func run(_ argv: [String]) -> Int32 {
    if argv.first == "daemon" { return daemon(Array(argv.dropFirst())) }
    if argv.first == "web" { return web(Array(argv.dropFirst())) }
    var file: String?, command: String?, homeId: String?
    var color = true
    var standalone = ProcessInfo.processInfo.environment["GEDCOM_SHELL_STANDALONE"] == "1"
    var i = 0
    while i < argv.count {
        switch argv[i] {
        case "-h", "--help":
            out.print(USAGE)
            return 0
        case "-c", "--command":
            i += 1
            if i < argv.count { command = argv[i] } else { return usage("-c needs a value") }
        case "-H", "--home":
            i += 1
            if i < argv.count { homeId = argv[i] } else { return usage("--home needs a value") }
        case "--no-color": color = false
        case "-S", "--standalone": standalone = true
        default:
            if argv[i].hasPrefix("-") || file != nil { return usage("unexpected argument: " + argv[i]) }
            file = argv[i]
        }
        i += 1
    }
    guard let file else { return usage("no GEDCOM file given") }
    if access(file, R_OK) != 0 {
        err.println("gedcom-shell: cannot read " + file)
        return 2
    }
    var isDir: ObjCBool = false
    if FileManager.default.fileExists(atPath: file, isDirectory: &isDir), isDir.boolValue {
        err.println("gedcom-shell: " + file + " is a directory, not a GEDCOM file")
        return 2
    }

    let interactive = command == nil && isatty(STDIN_FILENO) != 0 && isatty(STDOUT_FILENO) != 0
    let style = color ? Style.auto() : Style.PLAIN

    if !standalone {
        let home = Home.fromEnvironment()
        var daemon: DaemonClient?
        if interactive {
            do {
                daemon = try DaemonClient.ensure(home, timeout: 15)
            } catch {
                err.println(style.yellow("gedcom-shell: the daemon could not start, so this shell works on its own: " + errorMessage(error)))
            }
        } else {
            daemon = DaemonClient.running(home)
        }
        if let daemon { return attached(daemon, file, command, homeId, interactive, style) }
    }
    return standaloneShell(file, command, homeId, interactive, style)
}

/// The shell in the daemon, on the daemon's copy of the file.
func attached(_ daemon: DaemonClient, _ path: String, _ command: String?, _ homeIdIn: String?, _ interactive: Bool,
              _ style: Style) -> Int32 {
    var homeId = homeIdIn
    let summary: JsonObject
    do {
        summary = try daemon.post("files", Json.obj("path", absolute(path)))
    } catch {
        err.println("gedcom-shell: " + errorMessage(error))
        return 2
    }
    let id = summary.string("id") ?? ""
    if let ping = try? daemon.get("ping") {
        let version = text(ping["version"])
        if interactive && Server.VERSION != version {
            err.println(style.yellow("note: the daemon runs gedcom-shell " + version + ", this is " + Server.VERSION
                + "; save, then `gedcom-shell daemon stop` to run the new one"))
        }
    } // else carry on; the next call says what's wrong
    if let h = homeId {
        do {
            let p = try daemon.get(DaemonClient.path("files", id, "people", h))
            homeId = p.string("key")
        } catch is DaemonClient.ApiException {
            err.println("gedcom-shell: --home: no person " + h)
            return 2
        } catch {
            err.println(style.red("gedcom-shell: lost the daemon: " + errorMessage(error)))
            return 2
        }
    }
    let shell: RemoteShell
    do {
        shell = try RemoteShell.open(daemon, id, homeId, style.enabled, out, Editor.external())
    } catch {
        err.println("gedcom-shell: " + errorMessage(error))
        return 2
    }
    defer { shell.close() }
    do {
        if let command {
            let ok = try shell.execute(command)
            return ok == nil || ok! ? 0 : 1
        }
        if interactive {
            out.println(style.bold("gedcom-shell") + " · " + (path as NSString).lastPathComponent + " · "
                + text(summary["people"]) + " people, " + text(summary["families"]) + " families · " + text(summary["encoding"])
                + style.dim(" · daemon " + daemon.baseString))
            var notes: [String] = []
            if summary.bool("dirty") == true { notes.append(text(summary["dirtyCount"]) + " unsaved record(s) held by the daemon") }
            if let w = summary.array("warnings"), !w.isEmpty { notes.append("\(w.count) warnings (show /)") }
            if !notes.isEmpty { out.println(style.yellow(notes.joined(separator: "; "))) }
            out.println(style.dim("Type 'help' for commands. Edits are shared with the web and desktop apps until you save."))
        }
        let input = interactive ? LineInput.terminal(RemoteShell.history(), out, shell.completer()) : LineInput.standardInput()
        let code = try shell.repl(input, interactive)
        remindUnsaved(daemon, id, style)
        return Int32(code)
    } catch {
        err.println(style.red("gedcom-shell: lost the daemon: " + errorMessage(error)))
        return 2
    }
}

func remindUnsaved(_ daemon: DaemonClient, _ id: String, _ style: Style) {
    guard let s = try? daemon.get(DaemonClient.path("files", id)) else { return } // nothing to add
    if s.bool("dirty") == true {
        err.println(style.yellow(text(s["dirtyCount"]) + " unsaved record(s) stay in the daemon; `save` from any front end writes them"))
    }
}

/// The shell on its own, as before the daemon: the file is read here.
func standaloneShell(_ file: String, _ command: String?, _ homeId: String?, _ interactive: Bool, _ style: Style) -> Int32 {
    let g: Genealogy
    do {
        g = try Genealogy.load(file)
    } catch {
        err.println("gedcom-shell: cannot read " + file + ": " + errorMessage(error))
        return 2
    }
    let home: Person?
    if let homeId {
        home = g.person(homeId)
        if home == nil {
            err.println("gedcom-shell: --home: no person " + homeId)
            return 2
        }
    } else {
        home = g.people().first
    }

    let nav = Navigator(FileSystem(g), home)
    let shell = Shell(nav, out, err, style)

    if let command {
        shell.scripted(true)
        let ok = shell.execute(command)
        shell.warnIfDirty()
        return ok ? 0 : 1
    }

    if interactive {
        let enc = g.encoding()
        out.println(style.bold("gedcom-shell") + " · " + (file as NSString).lastPathComponent + " · "
            + "\(g.people().count) people, \(g.families().count) families · " + enc.detected)
        var notes: [String] = []
        if enc.mismatch() { notes.append("header says " + enc.declared + ", decoded as " + enc.detected) }
        if !g.warnings().isEmpty { notes.append("\(g.warnings().count) warnings (show /)") }
        if !notes.isEmpty { out.println(style.yellow(notes.joined(separator: "; "))) }
        out.println(style.dim("Type 'help' for commands. Home: ") + (home?.label() ?? "(no people)"))
    }
    let input = interactive ? LineInput.terminal(RemoteShell.history(), out, shell.completer()) : LineInput.standardInput()
    do {
        return Int32(try shell.repl(input, interactive))
    } catch {
        err.println("gedcom-shell: " + errorMessage(error))
        return 2
    }
}

// ---- gedcom-shell daemon ... ---------------------------------------------

func daemon(_ args: [String]) -> Int32 {
    let home = Home.fromEnvironment()
    if args.isEmpty || args.contains("-h") || args.contains("--help") {
        out.print(DAEMON_USAGE)
        return args.isEmpty ? 2 : 0
    }
    let rest = Array(args.dropFirst())
    switch args[0] {
    case "run":
        return daemonRun(home, rest)
    case "start":
        do {
            let d = try DaemonClient.ensure(home, timeout: 15)
            out.println("gedcom-shell daemon running at " + d.baseString + " (pid \(d.pid))")
            return 0
        } catch {
            err.println("gedcom-shell: " + errorMessage(error))
            return 1
        }
    case "stop":
        guard let d = DaemonClient.running(home) else {
            out.println("gedcom-shell daemon is not running")
            return 0
        }
        do {
            _ = try d.post("daemon/stop", Json.obj("force", rest.contains("--force") || rest.contains("-f")))
        } catch {
            err.println("gedcom-shell: " + errorMessage(error))
            return 1
        }
        var i = 0
        while i < 50 && DaemonClient.running(home) != nil {
            usleep(100_000)
            i += 1
        }
        out.println("gedcom-shell daemon stopped")
        return 0
    case "status":
        guard let d = DaemonClient.running(home) else {
            out.println("gedcom-shell daemon is not running (`gedcom-shell daemon start` starts it)")
            return 3
        }
        do {
            let about = try d.get("daemon")
            out.println("gedcom-shell daemon " + text(about["version"]) + " at " + d.baseString + " (pid " + text(about["pid"])
                + ", listening on " + text(about["bind"]) + ", since " + text(about["started"]) + ")")
            let files = try d.get("files")
            if let list = files.array("files"), !list.isEmpty {
                for o in list {
                    let f = o.object ?? JsonObject()
                    out.println("  " + text(f["id"]) + "  " + text(f["path"])
                        + (f.bool("dirty") == true ? "  (" + text(f["dirtyCount"]) + " unsaved)" : ""))
                }
            } else {
                out.println("  no files open")
            }
            out.println("log: " + home.logFile.path)
            return 0
        } catch {
            err.println("gedcom-shell: " + errorMessage(error))
            return 1
        }
    case "pair":
        let d: DaemonClient
        do {
            d = try DaemonClient.ensure(home, timeout: 15)
        } catch {
            err.println("gedcom-shell: " + errorMessage(error))
            return 1
        }
        var fileId: String?
        if let first = rest.first {
            do {
                fileId = try d.post("files", Json.obj("path", absolute(first))).string("id")
            } catch {
                err.println("gedcom-shell: " + errorMessage(error))
                return 1
            }
        }
        out.println("On this computer, open:")
        out.println("  " + d.pairingUrl(fileId))
        out.println()
        out.println("From your phone or another computer over Tailscale, run once:")
        out.println("  tailscale serve --bg " + String(d.base.port ?? Server.DEFAULT_PORT))
        out.println("then open the same address with https://YOUR-MACHINE.YOUR-TAILNET.ts.net/ in place of")
        out.println("  " + d.baseString)
        out.println("The address carries the token: treat it like a password.")
        return 0
    case "token":
        if !rest.contains("--rotate") {
            err.println("usage: gedcom-shell daemon token --rotate")
            return 2
        }
        do {
            try home.rotateToken()
        } catch {
            err.println("gedcom-shell: " + errorMessage(error))
            return 1
        }
        out.println("new token written to " + home.tokenFile.path + "; restart the daemon and pair your devices again")
        return 0
    default:
        err.println("gedcom-shell: unknown daemon command " + args[0])
        err.print(DAEMON_USAGE)
        return 2
    }
}

func daemonRun(_ home: Home, _ args: [String]) -> Int32 {
    let c = Server.Config.of(home)
    var bind = c.bind
    var port = c.port
    var keystore = c.keystore
    var webDir: String?
    var background = false
    var i = 0
    while i < args.count {
        let a = args[i]
        switch a {
        case "--port":
            i += 1
            if i >= args.count { return usage("--port needs a value") }
            guard let n = Int32(args[i]) else { return usage("--port needs a number") }
            port = Int(n)
        case "--bind":
            i += 1
            if i < args.count { bind = args[i] } else { return usage("--bind needs a value") }
        case "--tls":
            i += 1
            if i < args.count { keystore = args[i] } else { return usage("--tls needs a value") }
        case "--web-dir":
            i += 1
            if i < args.count { webDir = absolute(args[i]) } else { return usage("--web-dir needs a value") }
        case "--background": background = true
        default: return usage("unexpected argument: " + a)
        }
        i += 1
    }
    // a daemon started from a terminal must outlive it: ignore the hang-up
    // and Ctrl-C sent to the terminal's processes
    if background {
        signal(SIGHUP, SIG_IGN)
        signal(SIGINT, SIG_IGN)
    }
    let server: Server
    do {
        server = try Server(home, Server.Config(bind, port, keystore, c.keystorePassword, webDir), out)
        if !(try server.start()) {
            out.println("gedcom-shell daemon: another one is already running (see `gedcom-shell daemon status`)")
            return 0
        }
    } catch {
        err.println("gedcom-shell daemon: can't listen on " + bind + ":" + String(port) + ": " + errorMessage(error))
        return 1
    }
    if !background { out.println("pair a browser: " + server.url() + "#pair=" + server.token) }
    server.await()
    return 0
}

// ---- gedcom-shell web ------------------------------------------------------

func web(_ args: [String]) -> Int32 {
    let home = Home.fromEnvironment()
    let d: DaemonClient
    do {
        d = try DaemonClient.ensure(home, timeout: 15)
    } catch {
        err.println("gedcom-shell: " + errorMessage(error))
        return 1
    }
    var fileId: String?
    if let first = args.first {
        do {
            fileId = try d.post("files", Json.obj("path", absolute(first))).string("id")
        } catch {
            err.println("gedcom-shell: " + errorMessage(error))
            return 1
        }
    }
    let url = d.pairingUrl(fileId)
    if !browse(url) { out.println("open " + url) }
    return 0
}

func browse(_ url: String) -> Bool {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = [url]
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    do {
        try p.run()
    } catch {
        return false
    }
    p.waitUntilExit()
    return p.terminationStatus == 0
}

exit(run(Array(CommandLine.arguments.dropFirst())))
