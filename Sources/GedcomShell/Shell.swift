import Foundation
import GedcomCore

/// Read–eval–print loop and command dispatch.
public final class Shell: @unchecked Sendable {
    private let ctx: Context
    private let err: PrintStream
    private var commands = LinkedMap<String, Command>()
    private let aliases: [String: String] = ["ll": "ls -l", "cat": "show", "search": "find", "?": "help", "quit": "exit",
                                             "vi": "edit", "w": "save"]
    private var exitRequested = false
    private var exitWarned = false
    /// The revision the navigator last saw; another front end's edit moves
    /// the store past it.
    private var seen: Int64
    /// True when the edits live in a daemon that outlasts this shell, so
    /// leaving loses nothing.
    private var isAttached = false
    /// True when commands come from `-c` or a pipe: nobody is there to
    /// answer a warning, so `exit` exits.
    private var isScripted = false

    // ---- plugin commands ------------------------------------------------------
    // Java loads commands other jars add with ServiceLoader (each names its
    // classes in META-INF/services/ged.shell.Command). Swift has no class
    // path to scan, so they are registered here instead, before a shell is
    // made; every shell made afterwards has them. A built-in keeps its name.

    nonisolated(unsafe) private static var registered: [() -> Command] = []
    private static let registryLock = NSLock()

    /// Adds a command to every shell made from now on (Java: a
    /// `META-INF/services/ged.shell.Command` entry). `make` is called once
    /// per shell, so each has its own instance.
    public static func register(_ make: @escaping () -> Command) {
        registryLock.lock()
        registered.append(make)
        registryLock.unlock()
    }

    /// Removes every registered command (for tests).
    public static func unregisterAll() {
        registryLock.lock()
        registered.removeAll()
        registryLock.unlock()
    }

    public func attached(_ attached: Bool) { isAttached = attached }

    /// True once `exit` has been accepted.
    public func exited() -> Bool { exitRequested }

    public func scripted(_ scripted: Bool) { isScripted = scripted }

    /// A shell on a [Store] that other front ends may share. `nav` must be
    /// on the store's genealogy. Without `editor`, forms open in `$EDITOR`;
    /// without `store`, the shell has one of its own.
    public init(_ nav: Navigator, _ out: PrintStream, _ err: PrintStream, _ style: Style,
                _ editor: Editor = Editor.external(), _ store: Store? = nil) {
        let store = store ?? Store(nav.fs().genealogy())
        precondition(nav.fs().genealogy() === store.genealogy(), "navigator and store differ")
        self.ctx = Context(nav, out, style, editor, store)
        self.seen = store.revision()
        self.err = err
        let builtIns: [Command] = [LsCommand(), CdCommand(), PwdCommand(), ShowCommand(), TreeCommand(), FindCommand(),
                                   EditCommand(), AddCommand(), LinkCommand(), UnlinkCommand(), SaveCommand()]
        for c in builtIns { commands.put(c.name(), c) }
        Shell.registryLock.lock()
        let extra = Shell.registered
        Shell.registryLock.unlock()
        for make in extra {
            let c = make()
            commands.putIfAbsent(c.name(), c)
        }
    }

    /// Tab completion for interactive input.
    public func completer() -> Completer {
        let completer = ShellCompleter(commands, aliases, ctx)
        return Completer { line, cursor in
            self.ctx.store.write { _ in
                self.catchUp()
                return completer.complete(line, cursor)
            }
        }
    }

    /// Runs one input line (possibly several `;`-separated commands).
    /// Returns false if any command failed.
    @discardableResult
    public func execute(_ line: String) -> Bool {
        let parsed: [[String]]
        do {
            parsed = try Tokenizer.split(line)
        } catch {
            err.println(ctx.style.red("ged: " + errorMessage(error)))
            return false
        }
        var ok = true
        for words in parsed {
            if exitRequested { break }
            ok = run(words) && ok
        }
        return ok
    }

    private func run(_ words: [String]) -> Bool {
        var name = words[0]
        var args = Array(words.dropFirst())
        if let a = aliases[name] {
            var expanded = a.jSplit(" ")
            name = expanded.removeFirst()
            expanded.append(contentsOf: args)
            args = expanded
        }
        if name == "exit" {
            if isAttached {
                exitRequested = true
                return true
            }
            if ctx.store.read({ $0.isDirty() }) && !exitWarned && !isScripted {
                exitWarned = true
                err.println(ctx.style.yellow(String(ctx.g().dirtyCount()) + " unsaved record(s); `save` first, or exit again to discard"))
                return true
            }
            exitRequested = true
            return true
        }
        exitWarned = false
        let cmd = commands[name]
        if cmd == nil && name != "help" {
            err.println(ctx.style.red("ged: " + name + ": command not found") + ctx.style.dim("  (try: help)"))
            return false
        }
        defer { ctx.out.flush() }
        do {
            try ctx.store.write { g in
                catchUp()
                if let cmd { try cmd.run(args, ctx) } else { try help(args) }
                seen = g.revision()
            }
            return true
        } catch let e as CommandException {
            err.println(ctx.style.red(name + ": " + e.message))
            return false
        } catch let e as Navigator.NotFound {
            err.println(ctx.style.red(name + ": " + e.message))
            return false
        } catch {
            // a bug in one command must not end the session and take unsaved edits with it
            let type = String(describing: Swift.type(of: error))
            let what = errorMessage(error)
            err.println(ctx.style.red(name + ": internal error (" + (what.isEmpty ? type : type + ": " + what) + ")")
                + ctx.style.dim("  nothing was lost; your edits are still in memory"))
            return false
        }
    }

    private func help(_ args: [String]) throws {
        let s = ctx.style
        if let first = args.first {
            let name = (aliases[first] ?? first).jSplit(" ")[0]
            guard let cmd = commands[name] else { throw CommandException("no help for " + first) }
            ctx.out.print(cmd.usage())
            return
        }
        ctx.out.println(s.bold("The tree is a filesystem:") + " people and families are directories;")
        ctx.out.println("their relatives are the entries inside. Try: ls · cd father · tree -a · find maria")
        ctx.out.println()
        for c in commands.values {
            ctx.out.println("  " + s.green(Style.pad(c.name(), 6)) + "  " + c.summary())
        }
        ctx.out.println("  " + s.green(Style.pad("help", 6)) + "  help [COMMAND]")
        ctx.out.println("  " + s.green(Style.pad("exit", 6)) + "  leave (also Ctrl-D)")
        ctx.out.println()
        ctx.out.println(s.dim("Paths: /  /people  /families  /found  ~ (home)  ..  -   e.g. ~/children/2/spouses"))
        ctx.out.println(s.dim("Separate commands with ';'. Aliases: ll = ls -l, cat = show, search = find, vi = edit, w = save."))
    }

    /// Re-points the navigator at current records if another front end
    /// changed them since the last command. Call holding the store's lock.
    private func catchUp() {
        if ctx.g().revision() != seen { ctx.nav.refresh() }
        seen = ctx.g().revision()
    }

    /// For non-interactive runs (-c, piped input) that end with edits unsaved.
    public func warnIfDirty() {
        if isAttached { return }
        if ctx.store.read({ $0.isDirty() }) && (isScripted || !exitRequested) {
            err.println(ctx.style.yellow("warning: " + String(ctx.g().dirtyCount()) + " edited record(s) not saved (add `save`)"))
        }
    }

    public func prompt() -> String {
        ctx.store.write { _ in
            catchUp()
            return promptText()
        }
    }

    private func promptText() -> String {
        let loc = ctx.nav.cwd().location
        let s = ctx.style
        let where_: String
        switch loc {
        case .personDir(let p): where_ = s.bold(p.name.display()) + " " + s.dim(p.key())
        case .familyDir(let f): where_ = s.bold(ctx.fs().familyTitle(f)) + " " + s.dim(f.key())
        default: where_ = s.blue(loc.canonicalPath())
        }
        return where_ + (ctx.g().isDirty() ? s.yellow(" *") : "") + s.cyan(" › ")
    }

    /// Reads and runs lines until `exit` or end of input. With
    /// `interactive`, shows a prompt and, at Ctrl-D with unsaved edits,
    /// warns once before quitting.
    public func repl(_ input: LineInput, _ interactive: Bool) throws -> Int {
        var allOk = true
        isScripted = !interactive
        while !exitRequested {
            guard let line = try input.readLine(interactive ? prompt() : "") else {
                if interactive && !isAttached && ctx.store.read({ $0.isDirty() }) && !exitWarned {
                    ctx.out.println()
                    execute("exit")
                    continue
                }
                break
            }
            if line.jIsBlank { continue }
            allOk = execute(line) && allOk
        }
        if interactive { ctx.out.println() }
        warnIfDirty()
        return allOk ? 0 : 1
    }
}
