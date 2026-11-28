/// The records besides people and families that the shell can show: shared
/// notes, sources and multimedia objects. Each has its own directory
/// (`/notes`, `/sources`, `/media`).
public enum RecordKind: CaseIterable, Hashable, Sendable {
    case NOTES, SOURCES, MEDIA

    /// The directory name, e.g. `sources`.
    public var dirName: String {
        switch self { case .NOTES: "notes"; case .SOURCES: "sources"; case .MEDIA: "media" }
    }

    /// One of them, e.g. `source`.
    public var member: String {
        switch self { case .NOTES: "note"; case .SOURCES: "source"; case .MEDIA: "media" }
    }

    /// The id prefix new ids of this kind get when the file uses none.
    var prefix: String {
        switch self { case .NOTES: "N"; case .SOURCES: "S"; case .MEDIA: "M" }
    }

    /// The level-0 tags that make a record of this kind.
    var tags: [String] {
        switch self { case .NOTES: ["NOTE", "SNOTE"]; case .SOURCES: ["SOUR"]; case .MEDIA: ["OBJE"] }
    }

    /// Java's `name()`.
    public var name: String {
        switch self { case .NOTES: "NOTES"; case .SOURCES: "SOURCES"; case .MEDIA: "MEDIA" }
    }

    /// The kind of a level-0 record with `tag`, if it is one of these.
    public static func of(_ tag: String) -> RecordKind? {
        allCases.first { $0.tags.contains(tag) }
    }
}
