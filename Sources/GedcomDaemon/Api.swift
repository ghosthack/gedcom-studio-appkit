import Foundation
import GedcomCore
import GedcomJSON
import GedcomShell

/// Java's `NoSuchElementException`, from an `Optional.orElseThrow()` that
/// should not fail.
struct NoSuchElementException: MessageError {
    let message: String
    init(_ message: String) { self.message = message }
}

/// The daemon's HTTP API, version 1 (`/api/v1/...`; see `docs/api.md`).
/// [Server] handles the transport and the token; this class turns a request
/// into a [Reply].
final class Api: @unchecked Sendable {
    static let VERSION = 1

    /// A request, already authenticated.
    struct Request {
        let method: String
        let path: [String]
        let query: LinkedMap<String, String>
        let body: JsonObject

        init(_ method: String, _ path: [String], _ query: LinkedMap<String, String>, _ body: JsonObject) {
            self.method = method
            self.path = path
            self.query = query
            self.body = body
        }

        func param(_ name: String, _ fallback: String) -> String { query[name] ?? fallback }

        /// `Integer.parseInt`, clamped to `min...max`.
        func intParam(_ name: String, _ fallback: Int, _ min: Int, _ max: Int) throws -> Int {
            guard let n = Int32(query[name] ?? String(fallback)) else { throw Failure(400, name + " must be a number") }
            return Swift.min(Swift.max(Int(n), min), max)
        }

        /// A body value; JSON `null` counts as absent, as Java's `Map.get` gives null for both.
        func value(_ key: String) -> JsonValue? {
            guard let v = body[key], !v.isNull else { return nil }
            return v
        }

        func string(_ key: String) throws -> String? {
            guard let v = value(key) else { return nil }
            if case .string(let s) = v { return s }
            throw Failure(400, key + " must be a string")
        }

        func required(_ key: String) throws -> String {
            guard let v = try string(key), !v.jIsBlank else { throw Failure(400, key + " is required") }
            return v
        }

        func flag(_ key: String) -> Bool { body[key] == .bool(true) }

        /// A list of edits (`events`, `notes`, `names`, `lines`): each
        /// `{"ref", "seen", "set"}`, `{"ref", "seen", "remove": true}` or
        /// `{"add": TAG, "set"}`.
        func ops(_ key: String) throws -> [RecordEdits.Op] {
            guard let v = value(key) else { return [] }
            guard case .array(let list) = v else { throw Failure(400, key + " must be a list") }
            var out: [RecordEdits.Op] = []
            for (i, x) in list.enumerated() {
                guard case .object(let m) = x else { throw Failure(400, key + "[\(i)] must be an object") }
                let item = Request(method, path, query, m)
                let where_ = key + "[\(i)]"
                let set = try item.strings("set")
                let seen = try item.strings("seen")
                if m["add"] != nil {
                    let tag: String
                    if case .string(let t) = m["add"]! { tag = t } else { tag = "" }
                    out.append(.add(tag: tag, set: set))
                } else {
                    let ref = try item.string("ref")
                    guard let ref, !ref.jIsBlank else { throw Failure(400, where_ + ": ref is required (or add)") }
                    out.append(item.flag("remove") ? .remove(ref: ref, seen: seen) : .edit(ref: ref, seen: seen, set: set))
                }
            }
            return out
        }

        /// `{"seen": [..], "set": [..]}` lists of strings; nil when absent.
        func list(_ key: String) throws -> [String]? {
            guard let v = value(key) else { return nil }
            guard case .array(let l) = v else { throw Failure(400, key + " must be a list of strings") }
            var out: [String] = []
            for x in l {
                guard case .string(let s) = x else { throw Failure(400, key + " must be a list of strings") }
                out.append(s)
            }
            return out
        }

        func strings(_ key: String) throws -> LinkedMap<String, String> {
            guard let v = value(key) else { return LinkedMap() }
            guard case .object(let m) = v else { throw Failure(400, key + " must be an object") }
            var out = LinkedMap<String, String>()
            for (k, x) in m {
                guard case .string(let s) = x else { throw Failure(400, key + "." + k + " must be a string") }
                _ = out.put(k, s)
            }
            return out
        }
    }

    enum Reply {
        case json(Int, JsonObject)
        case file(String)
    }

    /// A refusal with its HTTP status; `extra` joins the error object.
    struct Failure: Error, CustomStringConvertible {
        let status: Int
        let message: String
        let extra: JsonObject

        init(_ status: Int, _ message: String, _ extra: JsonObject = JsonObject()) {
            self.status = status
            self.message = message
            self.extra = extra
        }

        var description: String { message }
    }

    private let workspace: Workspace
    private let sessions: ShellSessions
    private let sign: (String) -> String
    private let stop: () -> Void
    private let about: JsonObject

    init(_ workspace: Workspace, _ sessions: ShellSessions, _ sign: @escaping (String) -> String,
         _ stop: @escaping () -> Void, _ about: JsonObject) {
        self.workspace = workspace
        self.sessions = sessions
        self.sign = sign
        self.stop = stop
        self.about = about
    }

    static func ok(_ body: JsonObject) -> Reply { .json(200, body) }

    func handle(_ r: Request) throws -> Reply {
        let p = r.path
        let m = r.method
        guard let first = p.first else { throw Failure(404, "no such endpoint") }
        switch first {
        case "daemon": return daemon(r)
        case "fields": return Api.ok(Api.fields())
        case "files":
            if p.count == 1 { return m == "POST" ? try openFile(r) : Api.ok(files()) }
            guard let doc = try workspace.get(p[1]) else { throw Failure(404, "no open file " + p[1]) }
            return try file(r, doc, Array(p[2...]))
        case "shell": return try shell(r)
        default: throw Failure(404, "no such endpoint")
        }
    }

    // ---- the daemon --------------------------------------------------------

    private func daemon(_ r: Request) -> Reply {
        if r.path.count == 2 && r.path[1] == "stop" && r.method == "POST" {
            let dirty = workspace.documents().filter { $0.store.read { $0.isDirty() } }.map(\.name)
            if !dirty.isEmpty && !r.flag("force") {
                return .json(409, Json.obj("error", "unsaved edits in " + dirty.joined(separator: ", ")
                    + "; save them first, or stop with force (copies go to the recovery folder)", "dirty", dirty))
            }
            let stop = self.stop
            Thread.detachNewThread {
                Thread.sleep(forTimeInterval: 0.1) // let this reply go out first
                stop()
            }
            return Api.ok(Json.obj("stopping", true))
        }
        var out = about
        out.put("files", workspace.documents().count)
        return Api.ok(out)
    }

    // ---- files -------------------------------------------------------------

    private func files() -> JsonObject {
        Json.obj("files", workspace.documents().map(fileSummary), "recent", workspace.recent())
    }

    private func openFile(_ r: Request) throws -> Reply {
        let path = Workspace.normalize(Api.expandHome(try r.required("path")))
        if !path.hasPrefix("/") { throw Failure(400, "path must be absolute") }
        if Workspace.isDirectory(path) { throw Failure(422, path + " is a folder, not a GEDCOM file") }
        do {
            return Api.ok(fileSummary(try workspace.open(path)))
        } catch {
            throw Failure(422, "can't open " + path + ": " + errorMessage(error))
        }
    }

    static func expandHome(_ path: String) -> String {
        path == "~" || path.hasPrefix("~/") ? NSHomeDirectory() + path.dropFirst() : path
    }

    private func fileSummary(_ doc: Workspace.Document) -> JsonObject {
        doc.store.read { g in
            var counts = JsonObject()
            for k in RecordKind.allCases { counts[k.dirName] = .int(Int64(g.records(k).count)) }
            return Json.obj(
                "id", doc.id,
                "name", doc.name,
                "path", doc.path,
                "gedcom", g.gedcomVersion(),
                "encoding", g.encoding().detected,
                "people", g.people().count,
                "families", g.families().count,
                "records", counts,
                "dirty", g.isDirty(),
                "dirtyCount", g.dirtyCount(),
                "changedOnDisk", g.changedOnDisk(),
                "revision", g.revision(),
                "instance", about["instance"],
                "home", g.people().first?.key(),
                "warnings", g.warnings())
        }
    }

    private func views(_ g: Genealogy, _ doc: Workspace.Document) -> Views {
        Views(g, "/api/v1/files/" + doc.id, sign)
    }

    private func file(_ r: Request, _ doc: Workspace.Document, _ p: [String]) throws -> Reply {
        guard let first = p.first else { return Api.ok(fileSummary(doc)) }
        let store = doc.store
        switch first {
        case "close":
            try Api.post(r)
            do {
                _ = try workspace.close(doc.id, r.flag("force"))
            } catch let e as IllegalStateException {
                throw Failure(409, e.message)
            }
            sessions.endFor(doc.id)
            return Api.ok(Json.obj("closed", true))
        case "forget":
            try Api.post(r)
            workspace.forget(doc.id)
            return Api.ok(Json.obj("forgotten", true))
        case "changes":
            guard let after = Int64(r.param("after", "-1")) else { throw Failure(400, "after must be a revision number") }
            let wait = try r.intParam("wait", 25, 0, 60)
            return Api.ok(Json.obj("revision", store.awaitChange(after, TimeInterval(wait)), "instance", about["instance"]))
        case "people": return try people(r, doc, Array(p[1...]))
        case "families": return try families(r, doc, Array(p[1...]))
        case "records": return try records(r, doc, Array(p[1...]))
        case "media":
            if p.count != 3 || p[2] != "file" { throw Failure(404, "no such endpoint") }
            return try store.read { g in
                guard let rec = g.record(p[1]), rec.tag == "OBJE" else { throw Failure(404, "no media " + p[1]) }
                guard let file = rec.all("FILE").first(where: { !$0.value.jIsBlank }) else { throw Failure(404, "no file") }
                guard let path = g.mediaPath(file.value.jStrip()) else { throw Failure(404, "the file is not on this computer") }
                return .file(path)
            }
        case "save":
            try Api.post(r)
            return try save(r, doc)
        case "shell":
            try Api.post(r)
            let s = sessions.create(doc, r.flag("color"), try r.string("home"))
            return Api.ok(Json.obj("session", s.id, "prompt", s.prompt()))
        default:
            throw Failure(404, "no such endpoint")
        }
    }

    private static func post(_ r: Request) throws {
        if r.method != "POST" { throw Failure(405, "use POST") }
    }

    private func save(_ r: Request, _ doc: Workspace.Document) throws -> Reply {
        let as_ = try r.string("as")
        let force = r.flag("force")
        return try doc.store.write { g in
            let target = as_ == nil || as_!.jIsBlank ? doc.path : Workspace.normalize(Api.expandHome(as_!))
            if !target.hasPrefix("/") { throw Failure(400, "as must be an absolute path") }
            let records = g.dirtyCount()
            if !g.isDirty() && as_ == nil { return Api.ok(Json.obj("saved", false, "records", 0, "path", target)) }
            if !force && !g.isSource(target) && Workspace.exists(target) {
                throw Failure(409, target + " already exists; save with force to replace it", Json.obj("exists", true))
            }
            if !force && g.isSource(target) && g.changedOnDisk() {
                throw Failure(409, doc.name + " was changed by another program since it was opened; "
                    + "save a copy to compare, or save with force to overwrite it", Json.obj("changedOnDisk", true))
            }
            do {
                try g.save(target)
            } catch let e as Charsets.UnmappableException {
                throw Failure(422, e.message + "; nothing was written")
            } catch {
                throw Failure(500, "can't write " + target + ": " + errorMessage(error))
            }
            return Api.ok(Json.obj("saved", true, "records", records, "path", target, "revision", g.revision()))
        }
    }

    // ---- people --------------------------------------------------------------

    private static let RELATIONS = ["child", "spouse", "partner", "husband", "wife", "father", "mother", "sibling"]

    private func people(_ r: Request, _ doc: Workspace.Document, _ p: [String]) throws -> Reply {
        let store = doc.store
        guard let key = p.first else {
            if r.method == "POST" { return try added(doc, "/", "person", r) }
            let q = r.param("q", "").jStrip()
            let offset = try r.intParam("offset", 0, 0, Int(Int32.max))
            let limit = try r.intParam("limit", 200, 1, 5000)
            let sort = r.param("sort", "name")
            if !["name", "born", "file"].contains(sort) { throw Failure(400, "sort is name, born or file") }
            return store.read { g in
                let views = self.views(g, doc)
                var list = q.isEmpty ? g.people() : g.people().filter { g.nameMatches($0, q) }
                func byName(_ a: Person, _ b: Person) -> Int {
                    let s = Genealogy.fold(a.name.surname).jCompare(Genealogy.fold(b.name.surname))
                    return s != 0 ? s : Genealogy.fold(a.name.given).jCompare(Genealogy.fold(b.name.given))
                }
                switch sort {
                case "name": list = Api.stableSorted(list, byName)
                // the undated go last, as in the shell's `ls -s birth`
                case "born":
                    list = Api.stableSorted(list) { a, b in
                        let ua = !a.birth().hasYear(), ub = !b.birth().hasYear()
                        if ua != ub { return ua ? 1 : -1 }
                        let c = GedDate.chronological(a.birth(), b.birth())
                        return c != 0 ? c : byName(a, b)
                    }
                default: break
                }
                let page = list.dropFirst(min(offset, list.count)).prefix(limit).map { x -> JsonObject in
                    var s = views.summary(x)
                    if !q.isEmpty { s.put("matched", g.matchedAs(x, q)) }
                    return s
                }
                return Api.ok(Json.obj("total", list.count, "offset", offset, "people", Array(page), "revision", g.revision()))
            }
        }
        if p.count == 1 {
            return try store.read { g in Api.ok(try views(g, doc).person(try Api.person(g, key))) }
        }
        switch p[1] {
        case "edit":
            try Api.post(r)
            return try editPerson(r, doc, key)
        case "add":
            try Api.post(r)
            var relation = try r.required("relation").jLower()
            if !Api.RELATIONS.contains(relation) {
                throw Failure(400, "relation is child, spouse, husband, wife, father, mother or sibling")
            }
            // with several families, say which one a child joins; a partner can fill a family's empty place
            if let family = try r.string("family"), !family.jIsBlank {
                if !family.jMatches("[A-Za-z0-9_-]+") { throw Failure(400, "family is a family key, such as F2") }
                switch relation {
                case "child": relation = "families/" + family + "/children"
                case "husband", "wife": relation = "/families/" + family + "/" + relation
                case "spouse", "partner":
                    let sex = try r.string("sex").map { $0.jStrip().jUpper() } ?? ""
                    if sex.hasPrefix("M") { relation = "/families/" + family + "/husband" }
                    else if sex.hasPrefix("F") { relation = "/families/" + family + "/wife" }
                    else { throw Failure(422, "say whether the new partner is the husband or the wife (relation husband or wife)") }
                default: throw Failure(400, "family goes with relation child, spouse, husband or wife")
                }
            }
            return try added(doc, "/people/" + (try self.key(doc, key)), relation, r)
        case "link":
            try Api.post(r)
            let other = try self.key(doc, try r.required("person"))
            let as_ = try r.required("as")
            if as_.contains("..") { throw Failure(400, "as names a relationship, such as children or father") }
            return try relinked(doc, key, "link", [other, as_])
        case "unlink":
            try Api.post(r)
            let path = try r.required("path")
            if path.hasPrefix("/") || path.contains("..") { throw Failure(400, "path is relative to the person, such as father or children/I3") }
            return try relinked(doc, key, "unlink", [path])
        case "pedigree":
            let depth = try r.intParam("depth", 4, 1, 12)
            return try store.read { g in Api.ok(views(g, doc).pedigree(try Api.person(g, key), depth)) }
        case "descendants":
            let depth = try r.intParam("depth", 3, 1, 10)
            return try store.read { g in
                var seen = Set<String>()
                return Api.ok(views(g, doc).descendants(try Api.person(g, key), depth, &seen))
            }
        case "photos":
            if p.count != 3 { throw Failure(404, "no such endpoint") }
            return try store.read { g in
                let photos = g.photos(try Api.person(g, key))
                guard let n = Int32(p[2]).map(Int.init) else { throw Failure(404, "no such photo") }
                if n < 0 || n >= photos.count { throw Failure(404, "no such photo") }
                guard let path = g.mediaPath(photos[n].file) else { throw Failure(404, "the picture is not on this computer") }
                return .file(path)
            }
        default:
            throw Failure(404, "no such endpoint")
        }
    }

    /// Java's `List.sort` with a comparator: stable.
    static func stableSorted<T>(_ list: [T], _ compare: (T, T) -> Int) -> [T] {
        list.enumerated().sorted { a, b in
            let c = compare(a.element, b.element)
            return c != 0 ? c < 0 : a.offset < b.offset
        }.map(\.element)
    }

    private static func person(_ g: Genealogy, _ key: String) throws -> Person {
        guard let p = g.person(key) else { throw Failure(404, "no person " + key) }
        return p
    }

    private func key(_ doc: Workspace.Document, _ key: String) throws -> String {
        try doc.store.read { g in try Api.person(g, key).key() }
    }

    private func editPerson(_ r: Request, _ doc: Workspace.Document, _ key: String) throws -> Reply {
        let set = try Api.parse(try r.strings("set"), PersonForm.Field.parse)
        let seen = try Api.parse(try r.strings("seen"), PersonForm.Field.parse)
        let events = try r.ops("events")
        let notes = try r.ops("notes")
        let names = try r.ops("names")
        var nick: Request?
        if let v = r.value("nicknames"), case .object(let m) = v { nick = Request(r.method, r.path, r.query, m) }
        if r.body["nicknames"] != nil && nick == nil { throw Failure(400, "nicknames must be {\"seen\": [...], \"set\": [...]}") }
        return try doc.store.write { g in
            var p = try Api.person(g, key)
            do {
                // check everything before writing anything
                let changes = try PersonForm.diff(p, seen, set, g.isGedcom7())
                var plans = [try RecordEdits.personEvents(g, p, events), try RecordEdits.notes(g, p.node, notes),
                             try RecordEdits.names(g, p, names)]
                if let nick {
                    guard let to = try nick.list("set") else { throw Failure(400, "nicknames.set is required") }
                    plans.append(try RecordEdits.nicknames(p, try nick.list("seen"), to))
                }
                if !changes.isEmpty { p = PersonForm.apply(g, p, changes) }
                if plans.contains(where: { !$0.isEmpty() }) { p = RecordEdits.apply(g, p, plans) }
                var all: [JsonObject] = []
                for c in changes { all.append(Json.obj("field", c.field.key, "before", c.before, "after", c.after)) }
                for x in plans {
                    for c in x.changes { all.append(Json.obj("field", c.field, "before", c.before, "after", c.after)) }
                }
                return Api.ok(Json.obj("changes", all, "person", try views(g, doc).person(p), "revision", g.revision()))
            } catch let e as Conflict {
                throw Failure(409, e.message, Json.obj("conflict", true, "person", try views(g, doc).person(p)))
            } catch let e as IllegalArgumentException {
                throw Failure(422, e.message)
            }
        }
    }

    private static func parse<F>(_ byKey: LinkedMap<String, String>, _ parse: (String) -> F?) throws -> LinkedMap<F, String> {
        var out = LinkedMap<F, String>()
        for (k, v) in byKey {
            guard let f = parse(k) else { throw Failure(422, "unknown field '" + k + "'") }
            if out.put(f, v) != nil { throw Failure(422, k + " given twice") }
        }
        return out
    }

    private func added(_ doc: Workspace.Document, _ cwd: String, _ relation: String, _ r: Request) throws -> Reply {
        let name = try r.required("name")
        var args = [relation, name]
        var fields = try r.strings("fields")
        if let sex = try r.string("sex"), !sex.jIsBlank { _ = fields.put("sex", sex) }
        for (k, v) in fields {
            if k.contains("=") || k.jIsBlank { throw Failure(422, "unknown field '" + k + "'") }
            args.append(k + "=" + v)
        }
        do {
            let outcome = try Headless.run(doc.store, cwd, "add", args)
            // the shell's first line says who was added; the next ones list fields the form shows anyway
            let lines = outcome.message.jLines()
            let said = lines.isEmpty ? "" : lines[0].jReplaceFirst("\\s{2,}given: .*$", "")
                + (lines.count > 1 ? " · " + lines[1...].joined(separator: " · ") : "")
            return try doc.store.read { g in
                Api.ok(Json.obj("message", said,
                                "person", try outcome.added.flatMap { g.person($0) }.map { try views(g, doc).person($0) },
                                "revision", g.revision()))
            }
        } catch let e as IllegalArgumentException {
            throw Failure(422, e.message)
        }
    }

    private func relinked(_ doc: Workspace.Document, _ key: String, _ command: String, _ args: [String]) throws -> Reply {
        let cwd = "/people/" + (try self.key(doc, key))
        do {
            let outcome = try Headless.run(doc.store, cwd, command, args)
            return try doc.store.read { g in
                Api.ok(Json.obj("message", outcome.message,
                                "person", try g.person(key).map { try views(g, doc).person($0) },
                                "revision", g.revision()))
            }
        } catch let e as IllegalArgumentException {
            throw Failure(422, e.message)
        }
    }

    // ---- families ------------------------------------------------------------

    private func families(_ r: Request, _ doc: Workspace.Document, _ p: [String]) throws -> Reply {
        let store = doc.store
        guard let key = p.first else {
            let offset = try r.intParam("offset", 0, 0, Int(Int32.max))
            let limit = try r.intParam("limit", 200, 1, 5000)
            let q = Genealogy.fold(r.param("q", "").jStrip())
            return store.read { g in
                let v = views(g, doc)
                let words = q.jSplit("\\s+")
                let all = g.families().filter { x in
                    q.isEmpty || words.allSatisfy { Genealogy.fold(v.familyTitle(x) + " " + x.key()).jContains($0) }
                }
                return Api.ok(Json.obj("total", all.count, "offset", offset,
                                       "families", all.dropFirst(min(offset, all.count)).prefix(limit).map(v.familySummary)))
            }
        }
        if p.count == 1 {
            return try store.read { g in
                guard let f = g.family(key) else { throw Failure(404, "no family " + key) }
                return Api.ok(try views(g, doc).family(f))
            }
        }
        if p.count == 2 && p[1] == "edit" {
            try Api.post(r)
            let set = try Api.parse(try r.strings("set"), FamilyForm.Field.parse)
            let seen = try Api.parse(try r.strings("seen"), FamilyForm.Field.parse)
            let events = try r.ops("events")
            let notes = try r.ops("notes")
            return try store.write { g in
                guard var f = g.family(key) else { throw Failure(404, "no family " + key) }
                do {
                    let changes = try FamilyForm.diff(f, seen, set, g.isGedcom7())
                    let plans = [try RecordEdits.familyEvents(g, f, events), try RecordEdits.notes(g, f.node, notes)]
                    if !changes.isEmpty { f = FamilyForm.apply(g, f, changes) }
                    if plans.contains(where: { !$0.isEmpty() }) { f = RecordEdits.apply(g, f, plans) }
                    var all: [JsonObject] = []
                    for c in changes { all.append(Json.obj("field", c.field.key, "before", c.before, "after", c.after)) }
                    for x in plans {
                        for c in x.changes { all.append(Json.obj("field", c.field, "before", c.before, "after", c.after)) }
                    }
                    return Api.ok(Json.obj("changes", all, "family", try views(g, doc).family(f), "revision", g.revision()))
                } catch let e as Conflict {
                    throw Failure(409, e.message, Json.obj("conflict", true, "family", try views(g, doc).family(f)))
                } catch let e as IllegalArgumentException {
                    throw Failure(422, e.message)
                }
            }
        }
        throw Failure(404, "no such endpoint")
    }

    // ---- notes, sources, media ----------------------------------------------

    private func records(_ r: Request, _ doc: Workspace.Document, _ p: [String]) throws -> Reply {
        let store = doc.store
        guard let first = p.first else {
            let kindName = r.param("kind", "")
            guard let kind = RecordKind.allCases.first(where: { $0.dirName == kindName }) else {
                throw Failure(400, "kind is notes, sources or media")
            }
            let q = Genealogy.fold(r.param("q", "").jStrip())
            return store.read { g in
                let v = views(g, doc)
                let list = g.records(kind)
                    .filter { x in q.isEmpty || Genealogy.fold(Genealogy.recordTitle(x) + " " + Genealogy.key(x.xref ?? "")).jContains(q) }
                    .map { v.recordSummary(kind, $0) }
                return Api.ok(Json.obj("kind", kind.dirName, "records", list))
            }
        }
        if p.count == 2 && p[1] == "edit" {
            try Api.post(r)
            let lines = try r.ops("lines")
            let text = try r.string("text")
            let seenText = try r.string("seenText")
            return try store.write { g in
                guard let rec = g.record(first) else { throw Failure(404, "no note, source or media " + first) }
                guard let kind = RecordKind.of(rec.tag) else { throw NoSuchElementException("No value present") }
                do {
                    let plan = try RecordEdits.lines(g, rec, seenText, text, lines)
                    if !plan.isEmpty() { RecordEdits.apply(g, rec, plan) }
                    return Api.ok(Json.obj("changes", plan.changes.map { Json.obj("field", $0.field, "before", $0.before, "after", $0.after) },
                                           "record", try views(g, doc).record(kind, rec), "revision", g.revision()))
                } catch let e as Conflict {
                    throw Failure(409, e.message, Json.obj("conflict", true, "record", try views(g, doc).record(kind, rec)))
                } catch let e as IllegalArgumentException {
                    throw Failure(422, e.message)
                }
            }
        }
        if p.count != 1 { throw Failure(404, "no such endpoint") }
        return try store.read { g in
            guard let rec = g.record(first) else { throw Failure(404, "no note, source or media " + first) }
            guard let kind = RecordKind.of(rec.tag) else { throw NoSuchElementException("No value present") }
            return Api.ok(try views(g, doc).record(kind, rec))
        }
    }

    // ---- field definitions ---------------------------------------------------

    private static func fields() -> JsonObject {
        var person: [JsonObject] = []
        for f in PersonForm.Field.allCases {
            let group: String
            switch f {
            case .GIVEN, .SURNAME, .SUFFIX, .SEX: group = "name"
            case .BIRTH_DATE, .BIRTH_PLACE, .BAPTISM_DATE, .BAPTISM_PLACE, .DEATH_DATE, .DEATH_PLACE,
                 .BURIAL_DATE, .BURIAL_PLACE, .DECEASED: group = "life"
            default: group = f.isAttribute() || f.key.hasPrefix("residence") ? "facts" : "events"
            }
            person.append(Json.obj("key", f.key, "label", label(f.key), "group", group, "kind", kind(f.key), "extra", f.isExtra()))
        }
        var family: [JsonObject] = []
        for f in FamilyForm.Field.allCases { family.append(Json.obj("key", f.key, "label", label(f.key), "kind", kind(f.key))) }
        return Json.obj("person", person, "family", family, "dates", GedDate.EXAMPLES)
    }

    private static func kind(_ key: String) -> String {
        if key.hasSuffix(".date") { return "date" }
        if key.hasSuffix(".place") { return "place" }
        switch key {
        case "sex": return "sex"
        case "deceased", "divorced", "hidden": return "yesno"
        default: return "text"
        }
    }

    /// `birth.date` → `Birth date`; `given` → `Given names`.
    static func label(_ key: String) -> String {
        switch key {
        case "given": return "Given names"
        case "surname": return "Surname"
        case "suffix": return "Suffix"
        case "sex": return "Sex"
        case "deceased": return "Deceased"
        case "divorced": return "Divorced"
        case "hidden": return "Hidden"
        default:
            let words = key.jReplace(".", " ")
            return words.prefix(1).uppercased() + words.dropFirst()
        }
    }

    // ---- shell sessions ------------------------------------------------------

    private func shell(_ r: Request) throws -> Reply {
        let p = r.path
        if p.count < 2 { throw Failure(404, "no such endpoint") }
        guard let s = sessions.get(p[1]) else { throw Failure(404, "no shell session " + p[1] + " (it may have timed out)") }
        if p.count == 2 {
            if r.method != "DELETE" { throw Failure(405, "use DELETE") }
            sessions.end(s.id)
            return Api.ok(Json.obj("ended", true))
        }
        try Api.post(r)
        do {
            switch p[2] {
            case "run":
                return Api.ok(ShellSessions.json(try s.run(r.body["line"]?.string ?? "")))
            case "edit":
                return Api.ok(ShellSessions.json(try s.edited(try r.string("text"))))
            case "complete":
                let line = r.body["line"]?.string ?? ""
                let length = line.utf16.count
                var cursor = length
                if let v = r.body["cursor"] {
                    switch v {
                    case .int(let n): cursor = Int(truncatingIfNeeded: Int32(truncatingIfNeeded: n))
                    case .double(let d): cursor = d.isNaN ? 0 : Int(Int32(clamping: Int64(max(min(d, 9e18), -9e18))))
                    default: break
                    }
                }
                let c = s.complete(line, min(max(cursor, 0), length))
                return Api.ok(Json.obj("start", c.start, "word", c.word, "candidates", c.candidates.map(Api.candidate)))
            default:
                throw Failure(404, "no such endpoint")
            }
        } catch let e as IllegalStateException {
            throw Failure(409, e.message)
        }
    }

    private static func candidate(_ c: Completer.Candidate) -> JsonObject {
        Json.obj("text", c.text, "suffix", c.suffix, "display", c.display, "note", c.note)
    }
}
