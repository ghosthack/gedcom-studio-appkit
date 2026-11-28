import Foundation
import GedcomCore
import GedcomJSON
import GedcomShell
import Security

/// Java's `BlockingQueue` as the sessions use it: `add`/`put`, `take`, and
/// `poll` with a time limit.
final class BlockingQueue<T>: @unchecked Sendable {
    private let cond = NSCondition()
    private var items: [T] = []

    func add(_ x: T) {
        cond.lock()
        items.append(x)
        cond.broadcast()
        cond.unlock()
    }

    func take() -> T {
        cond.lock()
        defer { cond.unlock() }
        while items.isEmpty { cond.wait() }
        return items.removeFirst()
    }

    func poll(_ seconds: TimeInterval) -> T? {
        let deadline = Date().addingTimeInterval(seconds)
        cond.lock()
        defer { cond.unlock() }
        while items.isEmpty {
            if !cond.wait(until: deadline) && items.isEmpty { return nil }
        }
        return items.removeFirst()
    }
}

/// Shells that terminals attach to: `gedcom-shell FILE` runs its commands
/// here, in the daemon, on the same records as the web and desktop apps.
///
/// Each session is a [Shell] with its own place in the tree. A command runs
/// on the session's own thread; when it opens a form for editing, the form
/// goes back to the terminal (its `$EDITOR`) and the command waits for the
/// edited text, holding no lock meanwhile.
final class ShellSessions: @unchecked Sendable {
    /// How long a session may sit unused before it is ended.
    private static let IDLE: TimeInterval = 12 * 3600
    /// How long a form may be out in an editor.
    private static let EDITING: TimeInterval = 6 * 3600

    private let lock = NSLock()
    private var sessions: [String: Session] = [:]

    /// What a step of a command produced: done (with whether the shell
    /// exited), or a form to edit.
    enum Step {
        case done(output: String, prompt: String, exit: Bool, ok: Bool)
        case edit(output: String, name: String, text: String)
    }

    final class Session: @unchecked Sendable {
        let id: String
        let doc: Workspace.Document
        private var shell: Shell!
        private let buffer = OutputBuffer()
        private let steps = BlockingQueue<Step>()
        fileprivate let replies = BlockingQueue<String?>()
        private let state = NSLock()
        private var isBusy = false
        private var lastUsed = Date()

        fileprivate var busy: Bool {
            state.lock()
            defer { state.unlock() }
            return isBusy
        }

        fileprivate var used: Date {
            state.lock()
            defer { state.unlock() }
            return lastUsed
        }

        private func touch() {
            state.lock()
            lastUsed = Date()
            state.unlock()
        }

        init(_ id: String, _ doc: Workspace.Document, _ color: Bool, _ homeKey: String?) {
            self.id = id
            self.doc = doc
            let out = PrintStream(buffer)
            let store = doc.store
            let steps = self.steps, replies = self.replies, buffer = self.buffer
            let editor = Editor { file in
                guard let data = FileManager.default.contents(atPath: file) else { throw IOException(file) }
                let text = String(decoding: data, as: UTF8.self)
                steps.add(.edit(output: buffer.drain(), name: (file as NSString).lastPathComponent, text: text))
                guard let reply = replies.poll(ShellSessions.EDITING), let edited = reply else { return false }
                try Data(edited.utf8).write(to: URL(fileURLWithPath: file))
                return true
            }
            shell = store.read { g in
                let home = homeKey.flatMap { g.person($0) } ?? g.people().first
                return Shell(Navigator(FileSystem(g), home), out, out, Style(color), editor, store)
            }
            shell.attached(true)
        }

        /// Runs a line; returns its first step.
        func run(_ line: String) throws -> Step {
            state.lock()
            lastUsed = Date()
            if isBusy {
                state.unlock()
                throw IllegalStateException("a command is still running in this session")
            }
            isBusy = true
            state.unlock()
            let t = Thread { [self] in
                let ok = shell.execute(line)
                let prompt = shell.prompt()
                state.lock()
                isBusy = false
                state.unlock()
                steps.add(.done(output: buffer.drain(), prompt: prompt, exit: shell.exited(), ok: ok))
            }
            t.stackSize = 8 << 20
            t.name = "shell-" + id
            t.start()
            return steps.take()
        }

        /// Hands back an edited form (nil: the edit was cancelled); returns
        /// the command's next step.
        func edited(_ text: String?) throws -> Step {
            touch()
            if !busy { throw IllegalStateException("no form is being edited") }
            replies.add(text)
            return steps.take()
        }

        func complete(_ line: String, _ cursor: Int) -> Completer.Result {
            touch()
            return shell.completer().complete(line, cursor)
        }

        func prompt() -> String { shell.prompt() }
    }

    func create(_ doc: Workspace.Document, _ color: Bool, _ home: String?) -> Session {
        sweep()
        var bytes = [UInt8](repeating: 0, count: 12)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let id = bytes.map { String(format: "%02x", $0) }.joined()
        let s = Session(id, doc, color, home)
        lock.lock()
        sessions[id] = s
        lock.unlock()
        return s
    }

    func get(_ id: String) -> Session? {
        lock.lock()
        defer { lock.unlock() }
        return sessions[id]
    }

    func end(_ id: String) {
        lock.lock()
        let s = sessions.removeValue(forKey: id)
        lock.unlock()
        if let s, s.busy { s.replies.add(nil) } // a form left in an editor: cancelled
    }

    /// Ends sessions on files that are no longer open.
    func endFor(_ documentId: String) {
        lock.lock()
        sessions = sessions.filter { $0.value.doc.id != documentId }
        lock.unlock()
    }

    private func sweep() {
        let cutoff = Date().addingTimeInterval(-ShellSessions.IDLE)
        lock.lock()
        sessions = sessions.filter { $0.value.busy || $0.value.used >= cutoff }
        lock.unlock()
    }

    static func json(_ step: Step) -> JsonObject {
        switch step {
        case .done(let output, let prompt, let exit, let ok):
            return Json.obj("output", output, "prompt", prompt, "exit", exit, "ok", ok)
        case .edit(let output, let name, let text):
            return Json.obj("output", output, "edit", Json.obj("name", name, "text", text))
        }
    }
}
