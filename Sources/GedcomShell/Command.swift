import GedcomCore

/// A user-facing failure: printed as `cmd: message`, never as a stack trace.
public struct CommandException: MessageError {
    public let message: String
    public init(_ message: String) { self.message = message }
}

/// What a command can see: the navigator (and through it the data), the
/// output stream, the active styling, and how to launch a text editor.
///
/// A command runs holding the [Store]'s write lock, so it may read and change
/// [g()] freely. Other front ends (the web and desktop apps) wait meanwhile;
/// a command that waits on a person should do so in [Store.outside].
public struct Context {
    public let nav: Navigator
    public let out: PrintStream
    public let style: Style
    public let editor: Editor
    public let store: Store

    public init(_ nav: Navigator, _ out: PrintStream, _ style: Style, _ editor: Editor, _ store: Store) {
        self.nav = nav
        self.out = out
        self.style = style
        self.editor = editor
        self.store = store
    }

    public func fs() -> FileSystem { nav.fs() }
    public func g() -> Genealogy { nav.fs().genealogy() }
}

/// A shell command. Implementations print to [Context.out] and signal
/// user errors by throwing [CommandException].
public protocol Command: AnyObject {
    func name() -> String

    /// One line for the `help` index.
    func summary() -> String

    /// Full usage text for `help <name>`.
    func usage() -> String

    func run(_ args: [String], _ ctx: Context) throws

    /// The command's options, for tab completion.
    func options() -> Options

    /// Whether positional arguments are tree paths (tab-completed as such).
    func takesPaths() -> Bool

    /// Words besides paths that the first argument can be, for completion.
    func firstWords() -> [String]
}

extension Command {
    public func options() -> Options { Options() }
    public func takesPaths() -> Bool { false }
    public func firstWords() -> [String] { [] }
}
