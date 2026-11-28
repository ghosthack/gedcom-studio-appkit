import Foundation
import GedcomClient
import GedcomCore
import GedcomJSON

/// The GEDCOM files the daemon has open, each with its [Store], and the
/// ones opened lately.
///
/// A file's id comes from its real path, so it is the same every time the
/// file is opened: a bookmarked address keeps working after a restart, and
/// asking for a recent file by its id opens it again.
final class Workspace: @unchecked Sendable {
    /// One open file.
    final class Document: @unchecked Sendable {
        let id: String
        let path: String
        let store: Store
        let opened: Date

        init(_ id: String, _ path: String, _ store: Store, _ opened: Date) {
            self.id = id
            self.path = path
            self.store = store
            self.opened = opened
        }

        var name: String { (path as NSString).lastPathComponent }
    }

    private static let RECENT = 20

    private let home: Home
    /// Java's `synchronized`: re-entrant, as [get] opens through [open].
    private let lock = NSRecursiveLock()
    private var openDocs = LinkedMap<String, Document>()
    /// Most recent first: id → real path.
    private var recentPaths = LinkedMap<String, String>()

    init(_ home: Home) {
        self.home = home
        readRecent()
    }

    static func idOf(_ real: String) -> String {
        Server.sha256(Array(real.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    static func isRegularFile(_ path: String) -> Bool {
        var st = stat()
        return stat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG
    }

    static func isDirectory(_ path: String) -> Bool {
        var st = stat()
        return stat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }

    static func exists(_ path: String) -> Bool {
        var st = stat()
        return stat(path, &st) == 0
    }

    /// `Path.toRealPath()`.
    static func realPath(_ path: String) throws -> String {
        guard let r = realpath(path, nil) else { throw IOException(path) }
        defer { free(r) }
        return String(cString: r)
    }

    /// Opens `file`, or returns it if it is open already.
    ///
    /// Throws if it can't be read.
    func open(_ file: String) throws -> Document {
        lock.lock()
        defer { lock.unlock() }
        if !Workspace.isRegularFile(file) { throw IOException("no such file: " + file) }
        let real = try Workspace.realPath(file)
        let id = Workspace.idOf(real)
        var doc = openDocs[id]
        if doc == nil {
            let d = Document(id, real, Store(try Genealogy.load(real)), Date())
            _ = openDocs.put(id, d)
            doc = d
        }
        remember(id, real)
        return doc!
    }

    /// The open file with this id, opening a recent one again if need be.
    func get(_ id: String) throws -> Document? {
        lock.lock()
        defer { lock.unlock() }
        if let doc = openDocs[id] { return doc }
        guard let path = recentPaths[id], Workspace.isRegularFile(path) else { return nil }
        return try open(path)
    }

    func documents() -> [Document] {
        lock.lock()
        defer { lock.unlock() }
        return openDocs.values
    }

    func recent() -> [JsonObject] {
        lock.lock()
        defer { lock.unlock() }
        return recentPaths.entries.map { id, path in
            Json.obj("id", id, "name", (path as NSString).lastPathComponent, "path", path,
                     "open", openDocs.containsKey(id), "exists", Workspace.isRegularFile(path))
        }
    }

    /// Closes a file. One with unsaved edits stays open unless `force`.
    ///
    /// Throws [IllegalStateException] if it has unsaved edits.
    func close(_ id: String, _ force: Bool) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let doc = openDocs[id] else { return false }
        if !force && doc.store.read({ $0.isDirty() }) {
            throw IllegalStateException(doc.name + " has unsaved edits; save them, or close with force to discard them")
        }
        _ = openDocs.removeValue(forKey: id)
        return true
    }

    func forget(_ id: String) {
        lock.lock()
        defer { lock.unlock() }
        _ = recentPaths.removeValue(forKey: id)
        writeRecent()
    }

    /// Writes a copy of every file with unsaved edits to `recovery/`, so
    /// stopping the daemon never loses them. Returns where they went.
    func recover() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        var saved: [String] = []
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = f.string(from: Date())
        for doc in openDocs.values {
            let target: String? = doc.store.write { g in
                if !g.isDirty() { return nil }
                do {
                    try home.create()
                    try FileManager.default.createDirectory(at: home.recoveryDir, withIntermediateDirectories: true)
                    let name = doc.name.jReplaceFirst("(?i)\\.ged$", "") + "." + stamp + ".ged"
                    let path = home.recoveryDir.appendingPathComponent(name).path
                    try g.save(path)
                    return path
                } catch {
                    Workspace.stderr("gedcom-shell daemon: could not write a recovery copy of " + doc.path + ": " + errorMessage(error))
                    return nil
                }
            }
            if let target { saved.append(target) }
        }
        return saved
    }

    private func remember(_ id: String, _ real: String) {
        _ = recentPaths.removeValue(forKey: id)
        var copy = LinkedMap<String, String>()
        _ = copy.put(id, real)
        copy.putAll(recentPaths)
        recentPaths = LinkedMap()
        for (k, v) in copy.entries.prefix(Workspace.RECENT) { _ = recentPaths.put(k, v) }
        writeRecent()
    }

    private func readRecent() {
        guard let data = FileManager.default.contents(atPath: home.recentFile.path),
              let list = (try? Json.parse(String(decoding: data, as: UTF8.self)))?.array else { return }
        // no list yet, or an unreadable one: start afresh
        for item in list {
            if case .string(let s) = item, !s.jIsBlank {
                let p = Workspace.normalize(s)
                _ = recentPaths.putIfAbsent(Workspace.idOf(p), p)
            }
        }
    }

    private func writeRecent() {
        do {
            try home.writePrivate(home.recentFile, Json.write(JsonValue.array(recentPaths.values.map { .string($0) })) + "\n")
        } catch {
            Workspace.stderr("gedcom-shell daemon: can't write " + home.recentFile.path + ": " + errorMessage(error))
        }
    }

    /// `Path.of(s).toString()`: no doubled or trailing slashes.
    static func normalize(_ s: String) -> String {
        if s.isEmpty { return s }
        let absolute = s.hasPrefix("/")
        let parts = s.split(separator: "/", omittingEmptySubsequences: true)
        let joined = parts.joined(separator: "/")
        return absolute ? "/" + joined : joined
    }

    static func stderr(_ line: String) {
        FileHandle.standardError.write(Data((line + "\n").utf8))
    }
}
