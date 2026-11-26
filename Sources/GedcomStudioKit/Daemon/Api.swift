import Foundation
import GedcomClient
import GedcomJSON

/// The daemon API of `docs/api.md`, one method per call, returning `Model`
/// records. Refusals come back as `DaemonClient.ApiException` (status and
/// body), failures to reach the daemon as `DaemonClient.IOError`.
///
/// Blocking: call it off the main thread (`Bg`).
public final class Api: @unchecked Sendable {

    public let connection: Connection
    private let lock = NSLock()
    private var fieldDefs: Model.FieldDefs?

    public init(_ conn: Connection) { connection = conn }

    private static func enc(_ s: String) -> String { DaemonClient.encode(s) }
    private static func file(_ id: String) -> String { "files/" + enc(id) + "/" }

    // ---- files ------------------------------------------------------------------

    public func files() throws -> Model.Files { Model.Files.from(try connection.get("files")) }

    public func open(_ path: String) throws -> Model.FileInfo {
        Model.FileInfo.from(try connection.post("files", Json.obj("path", path)))
    }

    public func fileInfo(_ id: String) throws -> Model.FileInfo {
        Model.FileInfo.from(try connection.get("files/" + Api.enc(id)))
    }

    /// `save`; the reply, for `saved`, `path` and `revision`.
    public func save(_ id: String, force: Bool, as: String?) throws -> JsonObject {
        try connection.post(Api.file(id) + "save", Json.obj("force", force, "as", `as`))
    }

    public func close(_ id: String, force: Bool) throws {
        _ = try connection.post(Api.file(id) + "close", Json.obj("force", force))
    }

    public func forget(_ id: String) throws {
        _ = try connection.post(Api.file(id) + "forget", JsonObject())
    }

    /// Waits up to `waitSeconds` for the file's revision to pass `after`.
    public func changes(_ id: String, after: Int64, wait: Int, cancel: DaemonClient.Cancel? = nil) throws -> Int64 {
        Model.num(try connection.getLong(Api.file(id) + "changes?after=\(after)&wait=\(wait)", cancel: cancel), "revision")
    }

    // ---- people -----------------------------------------------------------------

    public func people(_ id: String, q: String?, sort: String, limit: Int) throws -> Model.People {
        let query = q.map { $0.isBlank ? "" : "&q=" + Api.enc($0.stripped) } ?? ""
        return Model.People.from(try connection.get(Api.file(id) + "people?sort=" + Api.enc(sort) + "&limit=\(limit)" + query))
    }

    public func person(_ id: String, _ key: String) throws -> Model.Person {
        Model.Person.from(try connection.get(Api.file(id) + "people/" + Api.enc(key)))
    }

    public func pedigree(_ id: String, _ key: String, depth: Int) throws -> Model.Pedigree {
        Model.Pedigree.from(try connection.get(Api.file(id) + "people/" + Api.enc(key) + "/pedigree?depth=\(depth)"))!
    }

    public func descendants(_ id: String, _ key: String, depth: Int) throws -> Model.Descendants {
        Model.Descendants.from(try connection.get(Api.file(id) + "people/" + Api.enc(key) + "/descendants?depth=\(depth)"))
    }

    /// `edit` on a person with a whole body: `set`/`seen` and the lists
    /// (`events`, `notes`, `names`, `nicknames`) of docs/api.md. The raw reply
    /// (`changes`, `person`, `revision`).
    public func editPerson(_ id: String, _ key: String, _ body: JsonObject) throws -> JsonObject {
        try connection.post(Api.file(id) + "people/" + Api.enc(key) + "/edit", body)
    }

    public func editPerson(_ id: String, _ key: String, set: OrderedStrings, seen: OrderedStrings) throws -> JsonObject {
        try editPerson(id, key, Json.obj("set", set.json, "seen", seen.json))
    }

    public func editFamily(_ id: String, _ key: String, _ body: JsonObject) throws -> JsonObject {
        try connection.post(Api.file(id) + "families/" + Api.enc(key) + "/edit", body)
    }

    public func editFamily(_ id: String, _ key: String, set: OrderedStrings, seen: OrderedStrings) throws -> JsonObject {
        try editFamily(id, key, Json.obj("set", set.json, "seen", seen.json))
    }

    /// `edit` on a note, source or media record (`text`, `seenText`, `lines`):
    /// the raw reply (`changes`, `record`, `revision`).
    public func editRecord(_ id: String, _ key: String, _ body: JsonObject) throws -> JsonObject {
        try connection.post(Api.file(id) + "records/" + Api.enc(key) + "/edit", body)
    }

    public func addPerson(_ id: String, name: String, sex: String, fields: OrderedStrings) throws -> Model.Outcome {
        Model.Outcome.from(try connection.post(Api.file(id) + "people", Json.obj("name", name, "sex", sex, "fields", fields.json)))
    }

    public func addRelative(_ id: String, _ key: String, relation: String, name: String, sex: String,
                            fields: OrderedStrings, family: String?) throws -> Model.Outcome {
        var body = Json.obj("relation", relation, "name", name, "sex", sex, "fields", fields.json)
        if let family { body["family"] = .string(family) }
        return Model.Outcome.from(try connection.post(Api.file(id) + "people/" + Api.enc(key) + "/add", body))
    }

    public func link(_ id: String, _ key: String, person: String, as: String) throws -> Model.Outcome {
        Model.Outcome.from(try connection.post(Api.file(id) + "people/" + Api.enc(key) + "/link", Json.obj("person", person, "as", `as`)))
    }

    public func unlink(_ id: String, _ key: String, path: String) throws -> Model.Outcome {
        Model.Outcome.from(try connection.post(Api.file(id) + "people/" + Api.enc(key) + "/unlink", Json.obj("path", path)))
    }

    // ---- families and records -----------------------------------------------------

    public func families(_ id: String) throws -> [Model.FamilySummary] {
        Model.list(try connection.get(Api.file(id) + "families?limit=5000"), "families", Model.FamilySummary.from)
    }

    public func family(_ id: String, _ key: String) throws -> Model.Family {
        Model.Family.from(try connection.get(Api.file(id) + "families/" + Api.enc(key)))
    }

    public func records(_ id: String, kind: String, q: String?) throws -> [Model.RecordSummary] {
        let query = q.map { $0.isBlank ? "" : "&q=" + Api.enc($0) } ?? ""
        return Model.list(try connection.get(Api.file(id) + "records?kind=" + Api.enc(kind) + query), "records", Model.RecordSummary.from)
    }

    public func record(_ id: String, _ key: String) throws -> Model.RecordDetail {
        Model.RecordDetail.from(try connection.get(Api.file(id) + "records/" + Api.enc(key)))
    }

    /// `GET fields`, asked once: the definitions don't change while the daemon runs.
    public func fields() throws -> Model.FieldDefs {
        lock.lock()
        if let f = fieldDefs { lock.unlock(); return f }
        lock.unlock()
        let f = Model.FieldDefs.from(try connection.get("fields"))
        lock.lock()
        fieldDefs = f
        lock.unlock()
        return f
    }

    /// The field definitions if they were asked for already.
    public var cachedFields: Model.FieldDefs? { lock.lock(); defer { lock.unlock() }; return fieldDefs }

    // ---- pictures ---------------------------------------------------------------

    /// The bytes behind an address the API gave (a photo or a media file).
    public func bytes(_ url: String) throws -> Data {
        guard let d = try connection.bytes(url) else { throw DaemonClient.IOError("the picture is not available") }
        return d
    }

    /// The daemon's message for a failed call, fit to show people.
    public static func message(_ e: Error) -> String {
        if let a = e as? DaemonClient.ApiException { return a.message }
        if let io = e as? DaemonClient.IOError { return io.message }
        let m = (e as? LocalizedError)?.errorDescription ?? (e as NSError).localizedDescription
        return m.isBlank ? String(describing: type(of: e)) : m
    }

    public static func status(_ e: Error) -> Int {
        (e as? DaemonClient.ApiException)?.status ?? 0
    }
}
