import AppKit

/// What a page can ask the main window to do: go somewhere, open an editor
/// or a dialog. Pages hold no state of their own beyond what they show.
@MainActor
protocol Actions: AnyObject {
    func go(_ place: Place)
    func editPerson(_ key: String)
    func editFamily(_ key: String)
    /// The edit form of a note, source or media record.
    func editRecord(_ key: String)
    /// The add-relative dialog for `key`, with `relation` chosen (or nil).
    func addRelative(_ key: String, _ relation: String?)
    func linkExisting(_ key: String)
    func unlink(_ person: Model.Person, _ relative: Model.Relative)
    func showPhotos(_ photos: [Model.Photo], _ index: Int, _ title: String)
    /// Opens a media record's file in the system's own viewer.
    func openExternally(_ url: String, _ name: String)
    /// A key named in text (a warning): the person, family or record it is.
    func resolve(_ key: String)
    /// The right-click menu for a person shown on a page.
    func personMenu(_ view: NSView, _ event: NSEvent, _ person: Model.PersonSummary, _ context: Model.Person?, _ relative: Model.Relative?)
    /// Opens (or switches to) a GEDCOM file by path.
    func openFile(_ path: String)
    /// The File ▸ Open… panel.
    func chooseFile()
    /// Drops a file from the recent list.
    func forget(_ id: String)
    var images: Images { get }
}

extension Actions {
    func openPerson(_ key: String) { go(.personPage(key)) }
}
