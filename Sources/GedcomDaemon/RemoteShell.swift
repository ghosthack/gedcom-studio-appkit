import Foundation
import GedcomClient
import GedcomCore
import GedcomJSON
import GedcomShell

/// The terminal side of a shell that runs in the daemon: reads lines, sends
/// them, prints what comes back, and when a command opens a form, edits it
/// here in `$EDITOR` and hands the text back. Port of `ged.client.RemoteShell`.
public final class RemoteShell: @unchecked Sendable {
    private let daemon: DaemonClient
    private let session: String
    private let out: PrintStream
    private let editor: Editor
    private var currentPrompt: String
    public private(set) var allOk = true

    private init(_ daemon: DaemonClient, _ session: String, _ prompt: String, _ out: PrintStream, _ editor: Editor) {
        self.daemon = daemon
        self.session = session
        self.currentPrompt = prompt
        self.out = out
        self.editor = editor
    }

    /// Opens a session on file `fileId`, starting at person `home` (nil:
    /// the first person).
    public static func open(_ daemon: DaemonClient, _ fileId: String, _ home: String?, _ color: Bool,
                            _ out: PrintStream, _ editor: Editor) throws -> RemoteShell {
        var body = Json.obj("color", color)
        if let home { body.put("home", home) }
        let s = try daemon.post(DaemonClient.path("files", fileId, "shell"), body)
        return RemoteShell(daemon, s.string("session") ?? "", s.string("prompt") ?? "", out, editor)
    }

    /// Runs one line (several `;`-separated commands); false if any failed.
    /// Returns nil once the shell has exited.
    public func execute(_ line: String) throws -> Bool? {
        var step = try daemon.post(DaemonClient.path("shell", session, "run"), Json.obj("line", line))
        while true {
            print(step["output"])
            if let edit = step.object("edit") {
                step = try self.edit(edit.string("name") ?? "", edit.string("text") ?? "")
                continue
            }
            currentPrompt = step.string("prompt") ?? currentPrompt
            let ok = step.bool("ok") == true
            allOk = allOk && ok
            return step.bool("exit") == true ? nil : ok
        }
    }

    private func edit(_ name: String, _ text: String) throws -> JsonObject {
        let suffix = name.contains(".") ? String(name[name.range(of: ".", options: .backwards)!.lowerBound...]) : ".txt"
        let stem = name.jReplaceFirst("\\.[^.]*$", "").jReplaceAll("[^A-Za-z0-9-]", "")
        var template = Array((NSTemporaryDirectory() + stem + "-XXXXXX" + suffix).utf8CString)
        let fd = mkstemps(&template, Int32(suffix.utf8.count))
        if fd < 0 { throw IOException("can't make a file to edit: " + String(cString: strerror(errno))) }
        Darwin.close(fd)
        let file = String(cString: template)
        var reply: String?
        defer { unlink(file) }
        try Data(text.utf8).write(to: URL(fileURLWithPath: file))
        var saved: Bool
        do {
            saved = try editor.edit(file)
        } catch {
            out.println("edit: " + errorMessage(error))
            saved = false
        }
        if saved, let data = FileManager.default.contents(atPath: file) { reply = String(decoding: data, as: UTF8.self) }
        var body = JsonObject()
        body["text"] = reply.map { .string($0) } ?? .null
        return try daemon.post(DaemonClient.path("shell", session, "edit"), body)
    }

    private func print(_ output: JsonValue?) {
        if case .string(let s)? = output, !s.isEmpty {
            out.print(s)
            out.flush()
        }
    }

    public func prompt() -> String { currentPrompt }

    /// Tab completion, asked of the daemon.
    public func completer() -> Completer {
        Completer { [daemon, session] line, cursor in
            do {
                let r = try daemon.post(DaemonClient.path("shell", session, "complete"), Json.obj("line", line, "cursor", cursor))
                var candidates: [Completer.Candidate] = []
                for o in r.array("candidates") ?? [] {
                    if let c = o.object {
                        candidates.append(Completer.Candidate(c.string("text") ?? "", c.string("suffix") ?? "",
                                                              c.string("display") ?? "", c.string("note") ?? ""))
                    }
                }
                return Completer.Result(r.int("start") ?? cursor, r.string("word") ?? "", candidates)
            } catch {
                return Completer.Result.none(cursor)
            }
        }
    }

    /// Reads lines until `exit` or the end of input; ends the session.
    public func repl(_ input: LineInput, _ interactive: Bool) throws -> Int {
        defer { close() }
        while true {
            guard let line = try input.readLine(interactive ? currentPrompt : "") else { break }
            if line.jIsBlank { continue }
            if try execute(line) == nil { break }
        }
        if interactive { out.println() }
        return allOk ? 0 : 1
    }

    public func close() {
        // the daemon ends idle sessions itself
        _ = try? daemon.delete(DaemonClient.path("shell", session))
    }

    /// Where the history of attached shells is kept. The Swift port keeps its
    /// own (Java: `~/.gedcom_shell_history`), so it never writes the Java
    /// install's files.
    public static func history() -> String {
        NSHomeDirectory() + "/.gedcom_shell_swift_history"
    }
}
