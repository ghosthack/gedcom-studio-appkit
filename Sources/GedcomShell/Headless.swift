import GedcomCore

/// The shell's relationship commands for other front ends: `add`, `link`
/// and `unlink` hold the rules about families (when one is created, when an
/// empty one goes, which refusals keep the file consistent), and the web and
/// desktop apps use them as they are rather than copies of them.
public enum Headless {
    private static func command(_ name: String) -> Command? {
        switch name {
        case "add": AddCommand()
        case "link": LinkCommand()
        case "unlink": UnlinkCommand()
        default: nil
        }
    }

    /// What a command said, and the person it added, if it added one.
    public struct Outcome: Equatable {
        public let message: String
        public let added: String?
    }

    private static let REMINDER = JRegex("\\n?unsaved: .*$")

    /// Runs `command` with `args` (already split; nothing is re-read as
    /// separators) as if typed at `cwd`, a shell path such as `/people/I3`.
    /// Returns what it printed, without colours.
    ///
    /// Throws [IllegalArgumentException] with the command's message if it refused.
    public static func run(_ store: Store, _ cwd: String, _ command: String, _ args: [String]) throws -> Outcome {
        guard let cmd = Headless.command(command) else { throw IllegalArgumentException("not a headless command: " + command) }
        return try store.write { g in
            let buffer = OutputBuffer()
            let out = PrintStream(buffer)
            let nav = Navigator(FileSystem(g), nil)
            let noEditor = Editor { _ in throw IllegalStateException("no editor here") }
            let ctx = Context(nav, out, Style.PLAIN, noEditor, store)
            let before = Set(g.people().map { $0.key() })
            do {
                nav.cd(try nav.resolve(cwd))
                try cmd.run(args, ctx)
            } catch let e as CommandException {
                throw IllegalArgumentException(e.message)
            } catch let e as Navigator.NotFound {
                throw IllegalArgumentException(e.message)
            }
            let said = REMINDER.replaceAll(buffer.string().jStrip(), literal: "") // the shell's reminder; apps show their own
            let added = g.people().map { $0.key() }.first { !before.contains($0) }
            return Outcome(message: said, added: added)
        }
    }
}
