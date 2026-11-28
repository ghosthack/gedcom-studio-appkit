import Foundation

/// An indexed view of one GEDCOM file and the single source of truth for
/// relationships between people.
///
/// Edits change the underlying [Node]s; the edited record is then
/// re-indexed with [updated] and marked dirty. [save] writes untouched
/// records exactly as they were read, so a save changes only edited lines.
///
/// Paths are plain strings, as given (Java's `Path`): a relative one stays
/// relative, so messages show it as typed.
public final class Genealogy: @unchecked Sendable {
    private let sourcePath: String?
    private var records: [Node]
    /// Parallel to `records`: each record's text as it now stands in the
    /// file (refreshed on save), with any junk lines that trailed it.
    private var rawRecords: [String]
    private let layout: GedcomParser.Layout
    /// The source file's size and modification time when it was last read
    /// or written here, to notice another program changing it meanwhile.
    private var diskSize: Int64 = -1
    private var diskTime: Date?
    private var dirty = Set<Node>()
    /// Goes up by one with every change to the records and every save, so a
    /// front end can tell whether what it shows is still current.
    private var revisionCount: Int64 = 0
    /// Records that were in the file and have been deleted since the last save.
    private var deleted = 0
    private var headerNode: Node?
    private let decoded: Charsets.Decoded
    private var warningList: [String]
    private var peopleMap = LinkedMap<String, Person>()
    private var familyMap = LinkedMap<String, Family>()
    private var otherRecords = LinkedMap<String, Node>()
    private var searchText: [String: String] = [:]

    private init(_ source: String?, _ parsed: GedcomParser.Result) {
        self.sourcePath = source
        self.decoded = parsed.encoding
        self.records = parsed.records
        self.rawRecords = parsed.layout.rawRecords
        self.layout = parsed.layout
        self.warningList = parsed.warnings
        var head: Node? = nil
        var line = 1 + Genealogy.lineCount(layout.prefix) // of the record being read
        var lineOf: [Node: Int] = [:]
        // Where each id was first seen. People, families and the other records
        // are looked up separately (a FAMC pointer means a family), so an id
        // is repeated only within one of the three.
        var firstAt: [String: Int] = [:]
        var repeats: [Int] = [] // indexes of records whose id was taken
        for i in 0..<records.count {
            let r = records[i]
            lineOf[r] = line
            line += Genealogy.lineCount(rawRecords[i])
            if r.tag == "HEAD" {
                head = r
                continue
            }
            let indexed = r.tag == "INDI" || r.tag == "FAM"
            if let xref = r.xref {
                let k = Genealogy.group(r) + xref
                if firstAt[k] == nil {
                    firstAt[k] = lineOf[r]!
                    index(r)
                } else if indexed || RecordKind.of(r.tag) != nil {
                    repeats.append(i)
                } else {
                    warningList.append("duplicate id " + xref + ": the record at line " + String(lineOf[r]!)
                        + " is ignored (the first is at line " + String(firstAt[k]!) + ")")
                }
            } else if indexed {
                warningList.append("record without id at line " + String(lineOf[r]!) + " ignored")
            }
        }
        // A person, family, note, source or media record whose id another
        // record already has can't be told apart by it, so here it goes by the
        // next free id. The file keeps it as it is until the record is edited;
        // then it is written under the new id. Pointers to the shared id mean
        // the first record.
        for i in repeats {
            let r = records[i]
            let kind = RecordKind.of(r.tag)
            let freshId: String
            switch r.tag {
            case "INDI": freshId = nextId("I", peopleMap.keys)
            case "FAM": freshId = nextId("F", familyMap.keys)
            default: freshId = nextId(kind!.prefix, recordsOf(kind!).compactMap { $0.xref })
            }
            let fresh = r.renamed(freshId)
            records[i] = fresh
            index(fresh)
            warningList.append("duplicate id " + r.xref! + ": the record at line " + String(lineOf[r]!) + " is read as " + fresh.xref!
                + " (the first is at line " + String(firstAt[Genealogy.group(r) + r.xref!]!) + ")"
                + (kind != nil ? "" : " and is saved under that id once edited"))
        }
        self.headerNode = head
        for p in peopleMap.values { searchText[p.id] = Genealogy.fold(p.allNames()) }
        checkLinks()
    }

    private func index(_ r: Node) {
        switch r.tag {
        case "INDI": peopleMap.put(r.xref!, Person.of(r))
        case "FAM": familyMap.put(r.xref!, Family.of(r))
        default: otherRecords.put(r.xref!, r)
        }
    }

    /// Which set of ids a record's id belongs to.
    private static func group(_ r: Node) -> String {
        switch r.tag {
        case "INDI", "FAM": return r.tag + " "
        default: return ""
        }
    }

    /// Lines ended in `text` (`\r\n` is one ending).
    private static func lineCount(_ text: String) -> Int {
        let u = Array(text.utf16)
        var n = 0
        for i in 0..<u.count where u[i] == 10 || u[i] == 13 && (i + 1 >= u.count || u[i + 1] != 10) { n += 1 }
        return n
    }

    private func checkLinks() {
        for p in peopleMap.values {
            for f in p.childOf + p.spouseIn where familyMap[f] == nil {
                warningList.append(p.id + " points at missing family " + f)
            }
        }
        for f in familyMap.values {
            for i in [f.husband, f.wife].compactMap({ $0 }) + f.children where peopleMap[i] == nil {
                warningList.append(f.id + " points at missing person " + i)
            }
        }
    }

    /// Reads a GEDCOM file.
    public static func load(_ file: String) throws -> Genealogy {
        let g = Genealogy(file, try GedcomParser.parse(file: file))
        g.stamp()
        return g
    }

    private func stamp() {
        if let s = sourcePath, let (size, time) = Genealogy.sizeAndTime(s) {
            diskSize = size
            diskTime = time
        } else {
            diskSize = -1
            diskTime = nil
        }
    }

    private static func sizeAndTime(_ path: String) -> (Int64, Date)? {
        var st = stat()
        guard stat(path, &st) == 0 else { return nil }
        let t = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec) + TimeInterval(st.st_mtimespec.tv_nsec) / 1e9)
        return (Int64(st.st_size), t)
    }

    /// True if the source file is no longer as this program last read or
    /// wrote it: another program changed it, or it is gone.
    public func changedOnDisk() -> Bool {
        guard let s = sourcePath, let diskTime else { return false }
        guard let (size, time) = Genealogy.sizeAndTime(s) else { return true }
        return size != diskSize || time != diskTime
    }

    /// True if `target` is the file this genealogy was loaded from.
    public func isSource(_ target: String) -> Bool {
        guard let source = sourcePath else { return false }
        let fm = FileManager.default
        if fm.fileExists(atPath: target) && fm.fileExists(atPath: source) {
            return Genealogy.sameFile(source, target)
        }
        return Genealogy.absoluteNormalized(source) == Genealogy.absoluteNormalized(target)
    }

    static func sameFile(_ a: String, _ b: String) -> Bool {
        var sa = stat(), sb = stat()
        guard stat(a, &sa) == 0, stat(b, &sb) == 0 else { return false }
        return sa.st_dev == sb.st_dev && sa.st_ino == sb.st_ino
    }

    /// `toAbsolutePath().normalize()`.
    static func absoluteNormalized(_ p: String) -> String {
        let abs = p.hasPrefix("/") ? p : FileManager.default.currentDirectoryPath + "/" + p
        var parts: [String] = []
        for seg in abs.split(separator: "/", omittingEmptySubsequences: true) {
            if seg == "." { continue }
            if seg == ".." { if !parts.isEmpty { parts.removeLast() }; continue }
            parts.append(String(seg))
        }
        return "/" + parts.joined(separator: "/")
    }

    /// A genealogy read from text, with no file behind it.
    public static func of(_ gedcomText: String) -> Genealogy {
        Genealogy(nil, GedcomParser.parse(gedcomText))
    }

    // ---- records ---------------------------------------------------------

    /// The file this was loaded from, as given.
    public func source() -> String? { sourcePath }
    public func header() -> Node? { headerNode }
    public func encoding() -> Charsets.Decoded { decoded }

    /// The GEDCOM version the header declares (`HEAD.GEDC.VERS`, e.g.
    /// `5.5.1` or `7.0`), or `""` if it declares none.
    public func gedcomVersion() -> String {
        header()?.first("GEDC").map { $0.text("VERS").jStrip() } ?? ""
    }

    /// True for a GEDCOM 7 file: no `CONC`, `@VOID@` pointers, `SNOTE`.
    public func isGedcom7() -> Bool { gedcomVersion().jStartsWith("7") }

    public func warnings() -> [String] { warningList }
    public func people() -> [Person] { peopleMap.values }
    public func families() -> [Family] { familyMap.values }

    public func person(_ idOrKey: String) -> Person? { peopleMap[xref(idOrKey)] }

    public func family(_ idOrKey: String) -> Family? { familyMap[xref(idOrKey)] }

    /// The notes, sources or media records, in file order.
    public func records(_ kind: RecordKind) -> [Node] { recordsOf(kind) }

    private func recordsOf(_ kind: RecordKind) -> [Node] {
        records.filter { r in r.xref != nil && kind.tags.contains(r.tag) && otherRecords[r.xref!] === r }
    }

    /// A note, source or media record by id (`S1` or `@S1@`, any case).
    public func record(_ idOrKey: String) -> Node? {
        let x = idOrKey.jStartsWith("@") ? idOrKey : "@" + idOrKey + "@"
        if let exact = otherRecords[x] { return RecordKind.of(exact.tag) != nil ? exact : nil }
        return otherRecords.entries.first { $0.key.jEqualsIgnoreCase(x) && RecordKind.of($0.value.tag) != nil }?.value
    }

    /// The record a pointer such as `@R1@` leads to, of any kind but a
    /// person or family (a repository, a submitter, a note...).
    public func pointed(_ pointer: String) -> Node? { otherRecords[pointer] }

    /// A one-line name for a note, source or media record: a note's first
    /// line, a source's title, a picture's title or file.
    public static func recordTitle(_ r: Node) -> String {
        var title: String
        switch r.tag {
        case "NOTE", "SNOTE": title = r.value.jStrip().jLines().first ?? ""
        case "SOUR": title = firstOf(r.text("TITL"), r.text("ABBR"), r.text("AUTH"))
        case "OBJE": title = firstOf(r.text("TITL"), r.first("FILE").map { f in firstOf(f.text("TITL"), f.value) } ?? "")
        default: title = firstOf(r.text("NAME"), r.value)
        }
        title = title.jStrip().jReplaceAll("\\s+", " ")
        if title.jLength > 60 { title = title.jSubstring(0, 59).jStrip() + "…" }
        return title.isEmpty ? "(untitled " + (RecordKind.of(r.tag)?.member ?? "record") + ")" : title
    }

    private static func firstOf(_ texts: String...) -> String {
        texts.first { !$0.jIsBlank } ?? ""
    }

    /// Pointers to a record's id, from the people, families and records that use it.
    private var usedBy: [String: [Node]]?
    private let usedByLock = NSLock()

    /// The records that point at `r` anywhere inside them (a person citing a
    /// source in their birth, a source's picture), in file order.
    public func usersOf(_ r: Node) -> [Node] {
        usedByLock.lock()
        var index = usedBy
        if index == nil {
            // built whole before it is shared: readers holding the store's read lock may race here
            var built: [String: [Node]] = [:]
            for rec in records {
                guard rec.xref != nil, isCurrent(rec) else { continue }
                var targets: [String] = []
                var seen = Set<String>()
                Genealogy.pointers(rec, &targets, &seen)
                for t in targets { built[t, default: []].append(rec) }
            }
            usedBy = built
            index = built
        }
        usedByLock.unlock()
        guard let x = r.xref, otherRecords[x] === r else { return [] } // a repeat: pointers to its old id mean the first
        return index![x] ?? []
    }

    private func invalidateUsers() {
        usedByLock.lock()
        usedBy = nil
        usedByLock.unlock()
    }

    private func isCurrent(_ rec: Node) -> Bool {
        switch rec.tag {
        case "INDI": return person(rec.xref!)?.node === rec
        case "FAM": return family(rec.xref!)?.node === rec
        default: return otherRecords[rec.xref!] === rec
        }
    }

    private static func pointers(_ n: Node, _ into: inout [String], _ seen: inout Set<String>) {
        for c in n.children() {
            if c.isPointer() && !c.isVoid() && seen.insert(c.value).inserted { into.append(c.value) }
            pointers(c, &into, &seen)
        }
    }

    /// Text of a note, resolving `@N1@` pointers to shared NOTE records
    /// (and GEDCOM 7 `SNOTE` records, which have the same shape).
    public func noteText(_ valueOrPointer: String) -> String {
        if valueOrPointer.jStartsWith("@") && valueOrPointer.jEndsWith("@") {
            return otherRecords[valueOrPointer]?.value ?? valueOrPointer
        }
        return valueOrPointer
    }

    /// The person's pictures, in file order: the first is the preferred one
    /// (GEDCOM 7's rule; one marked `_PRIM Y`, as 5.5.1 programs write, goes
    /// ahead of it: on the person's link, or on the multimedia record unless
    /// the link says otherwise). Both forms of `OBJE` are read: a pointer to
    /// a multimedia record, and 5.5.1's embedded form with the `FILE` inline.
    /// The crop sits on the person's own link, so people sharing one group
    /// photo each have their own. Links without a file are left out.
    ///
    /// Each link is one picture. A record's several `FILE`s are the same
    /// object in other formats, so the first that is an image stands for it
    /// (the first of all, if none says it is one).
    public func photos(_ p: Person) -> [Photo] {
        var first: [Photo] = []
        var rest: [Photo] = []
        for link in p.node.links("OBJE") {
            guard let rec = link.isPointer() ? otherRecords[link.value] : link else { continue }
            let crop = Photo.cropOf(link)
            let title = link.text("TITL").jIsBlank ? rec.text("TITL") : link.text("TITL")
            let prim = (link.first("_PRIM") ?? rec.first("_PRIM"))?.value ?? ""
            let primary = prim.jStrip().jEqualsIgnoreCase("Y")
            let files = rec.all("FILE").filter { !$0.value.jIsBlank }
            if files.isEmpty { continue }
            let f = files.first(where: Photo.isImage) ?? files[0]
            let t = title.jIsBlank ? f.text("TITL") : title
            let photo = Photo(f.value.jStrip(), t.jStrip(), crop, Photo.dateOf(link, f, rec))
            if primary { first.append(photo) } else { rest.append(photo) }
        }
        return first + rest
    }

    /// Where a `FILE` value is on disk: an absolute path or `file:` URL as
    /// it stands, anything else relative to the GEDCOM file's folder.
    /// Nil for web addresses, for a file that is not there, and for a
    /// genealogy that was not loaded from a file and a relative path.
    public func mediaPath(_ file: String) -> String? {
        var path: String
        if file.jStartsWithIgnoreCase("file:") {
            guard let url = URL(string: file.jReplace(" ", "%20")), url.isFileURL else { return nil }
            path = url.path
        } else if file.jMatches("(?i)[a-z][a-z0-9+.-]+://.*") {
            return nil
        } else {
            path = file.jReplace("\\", "/")
        }
        if !path.hasPrefix("/") {
            guard let source = sourcePath else { return nil }
            let abs = source.hasPrefix("/") ? source : FileManager.default.currentDirectoryPath + "/" + source
            let dir = (abs as NSString).deletingLastPathComponent
            path = dir + "/" + path
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else { return nil }
        return Genealogy.absoluteNormalized(path)
    }

    /// `@I1@` → `I1`
    public static func key(_ xref: String) -> String {
        xref.jLength > 2 && xref.jStartsWith("@") && xref.jEndsWith("@") ? xref.jSubstring(1, xref.jLength - 1) : xref
    }

    /// `I1` or `@I1@` → `@I1@`, case-insensitively matched against known ids.
    private func xref(_ idOrKey: String) -> String {
        let x = idOrKey.jStartsWith("@") ? idOrKey : "@" + idOrKey + "@"
        if peopleMap.containsKey(x) || familyMap.containsKey(x) { return x }
        for k in peopleMap.keys where k.jEqualsIgnoreCase(x) { return k }
        for k in familyMap.keys where k.jEqualsIgnoreCase(x) { return k }
        return x
    }

    // ---- editing ---------------------------------------------------------

    /// Re-reads a person after their record's nodes were edited, marks the
    /// record dirty, and returns the fresh [Person].
    @discardableResult
    public func updated(_ p: Person) -> Person {
        let fresh = Person.of(p.node)
        peopleMap.put(fresh.id, fresh)
        searchText[fresh.id] = Genealogy.fold(fresh.allNames())
        dirty.insert(p.node)
        invalidateUsers()
        revisionCount += 1
        return fresh
    }

    /// Re-reads a family after its record's nodes were edited, marks the
    /// record dirty, and returns the fresh [Family].
    @discardableResult
    public func updated(_ f: Family) -> Family {
        let fresh = Family.of(f.node)
        familyMap.put(fresh.id, fresh)
        dirty.insert(f.node)
        invalidateUsers()
        revisionCount += 1
        return fresh
    }

    /// Marks a note, source or media record dirty after its nodes were edited.
    public func updated(_ record: Node) {
        dirty.insert(record)
        invalidateUsers()
        revisionCount += 1
    }

    /// Adds a family with no members yet.
    public func newFamily() -> Family {
        let fresh = Family.of(newRecord("FAM", "F", familyMap.keys))
        familyMap.put(fresh.id, fresh)
        return fresh
    }

    /// Adds a person with a NAME line (`Maria /Rossi/`) and SEX.
    public func newPerson(_ name: String, _ sex: Person.Sex) -> Person {
        let rec = newRecord("INDI", "I", peopleMap.keys)
        rec.insert(0, "NAME", name)
        rec.insert(1, "SEX", sex == .UNKNOWN ? "U" : sex.code)
        let fresh = Person.of(rec)
        peopleMap.put(fresh.id, fresh)
        searchText[fresh.id] = Genealogy.fold(fresh.allNames())
        return fresh
    }

    /// A new level-0 record, placed before the trailer and marked dirty.
    /// Its id follows the file's own style: the prefix most of `ids` use
    /// (`I`, `P`, …; `fallback` if none), numbered after the highest in use.
    private func newRecord(_ tag: String, _ fallback: String, _ ids: [String]) -> Node {
        let node = Node.record(nextId(fallback, ids), tag)
        if records.isEmpty { startFile() }
        var at = records.count
        if at > 0 && records[at - 1].tag == "TRLR" { at -= 1 }
        records.insert(node, at: at)
        rawRecords.insert("", at: at)
        dirty.insert(node)
        invalidateUsers()
        revisionCount += 1
        return node
    }

    private static let ID = JRegex("@([A-Za-z_]*)(\\d{1,9})@")

    /// An id no record has, in the file's own style (see [newRecord]).
    /// `ids` are in the order Java iterates them, which decides a tie
    /// between two prefixes used equally often (for notes, sources and
    /// media Java uses a hash set; here it is file order).
    private func nextId(_ fallback: String, _ ids: [String]) -> String {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for id in ids {
            if let m = Genealogy.ID.matches(id) {
                let p = m.group(1)!
                if counts[p] == nil { order.append(p) }
                counts[p, default: 0] += 1
            }
        }
        var best: String? = nil
        for p in order where best == nil || counts[p]! > counts[best!]! { best = p }
        let prefix = best ?? fallback
        var max = 0
        var width = 0 // of zero-padded ids (`I0042`), which new ones follow
        for r in records {
            guard let x = r.xref, let m = Genealogy.ID.matches(x), m.group(1)! == prefix else { continue }
            max = Swift.max(max, Int(m.group(2)!)!)
            if m.group(2)!.jStartsWith("0") { width = Swift.max(width, m.group(2)!.jLength) }
        }
        let number = width > 0 ? JFormat.zeroPad(max + 1, width) : String(max + 1)
        return "@" + prefix + number + "@"
    }

    /// Gives a file that had no records the header and trailer every
    /// GEDCOM file needs, so the first record added to it is readable elsewhere.
    private func startFile() {
        let header = Node.record(nil, "HEAD")
        headerNode = header
        let gedc = header.insert(0, "GEDC", "")
        gedc.insert(0, "VERS", "5.5.1")
        gedc.insert(1, "FORM", "LINEAGE-LINKED")
        header.insert(1, "CHAR", "UTF-8")
        for rec in [header, Node.record(nil, "TRLR")] {
            records.append(rec)
            rawRecords.append("")
            dirty.insert(rec)
        }
    }

    /// Deletes a family record (used when unlinking leaves it empty).
    public func removeFamily(_ f: Family) {
        guard let i = records.firstIndex(where: { $0 === f.node }) else { return }
        let wasInFile = !rawRecords[i].isEmpty
        records.remove(at: i)
        rawRecords.remove(at: i)
        dirty.remove(f.node)
        familyMap.removeValue(forKey: f.id)
        invalidateUsers()
        revisionCount += 1
        if wasInFile { deleted += 1 }
    }

    /// Deletes a person record that nothing points at any more (used to
    /// undo an `add` that couldn't be completed).
    public func removePerson(_ p: Person) {
        guard let i = records.firstIndex(where: { $0 === p.node }) else { return }
        let wasInFile = !rawRecords[i].isEmpty
        records.remove(at: i)
        rawRecords.remove(at: i)
        dirty.remove(p.node)
        peopleMap.removeValue(forKey: p.id)
        invalidateUsers()
        searchText.removeValue(forKey: p.id)
        revisionCount += 1
        if wasInFile { deleted += 1 }
    }

    /// See [revisionCount]: changes with every edit and save.
    public func revision() -> Int64 { revisionCount }

    public func isDirty() -> Bool { !dirty.isEmpty || deleted > 0 }

    public func dirtyCount() -> Int { dirty.count + deleted }

    /// The whole file as text, with untouched records verbatim.
    public func render() -> String {
        var sb = layout.prefix
        for i in 0..<records.count { sb += recordText(i) }
        if !layout.finalNewline && sb.jEndsWith(layout.newline) {
            sb = sb.jSubstring(0, sb.jLength - layout.newline.jLength)
        }
        return sb
    }

    /// Record `i` as it will be written: verbatim unless edited.
    private func recordText(_ i: Int) -> String {
        let raw = rawRecords[i]
        if !dirty.contains(records[i]) { return raw }
        var sb = ""
        records[i].write(&sb, layout.newline, !isGedcom7())
        // keep blank/junk lines that trailed the original record
        return sb + raw.jSubstring(parsedLength(raw))
    }

    private static let LINE_WITH_ENDING = JRegex("([^\\r\\n]*)(\\r\\n|\\r|\\n)")
    private static let GEDCOM_LINE = JRegex("\\s*\\d{1,2}\\s+\\S.*")

    /// Length of a raw record minus any blank or unparseable lines that
    /// trail it; those are kept as-is when the record itself is rewritten.
    private func parsedLength(_ raw: String) -> Int {
        // each line keeps its own ending, so they can differ within a record
        var len = 0
        for m in Genealogy.LINE_WITH_ENDING.findAll(raw) {
            if len == 0 || Genealogy.GEDCOM_LINE.isMatch(m.group(1)!) { len = m.end() }
        }
        return len
    }

    /// Writes the file atomically (temp file + rename) in its original
    /// encoding, line endings and BOM. Saving to the source file clears the
    /// dirty state; saving a copy elsewhere does not.
    ///
    /// Throws [Charsets.UnmappableException] if an edit introduced a
    /// character the file's encoding cannot represent, [IOException] if the
    /// file can't be written.
    public func save(_ targetIn: String) throws {
        let bytes = try Charsets.encode(render(), decoded)
        let toSource = isSource(targetIn)
        var target = targetIn
        let fm = FileManager.default
        if fm.fileExists(atPath: target) { target = (target as NSString).resolvingSymlinksInPath } // write through symlinks
        let absolute = Genealogy.absoluteNormalized(target)
        let dir = (absolute as NSString).deletingLastPathComponent
        let name = (absolute as NSString).lastPathComponent
        var template = Array((dir + "/." + name + ".XXXXXXXXXX.tmp").utf8CString)
        let fd = template.withUnsafeMutableBufferPointer { mkstemps($0.baseAddress!, 4) }
        if fd < 0 { throw IOException(dir + ": " + String(cString: strerror(errno))) }
        let tmp = template.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        defer { unlink(tmp) }
        var ok = true
        bytes.withUnsafeBytes { buf in
            var off = 0
            while off < buf.count {
                let n = Darwin.write(fd, buf.baseAddress! + off, buf.count - off)
                if n <= 0 { ok = false; break }
                off += n
            }
        }
        if fsync(fd) != 0 { ok = false }
        close(fd)
        if !ok { throw IOException(target + ": " + String(cString: strerror(errno))) }
        var st = stat()
        if stat(absolute, &st) == 0 { chmod(tmp, st.st_mode & 0o7777) }
        if rename(tmp, absolute) != 0 { throw IOException(target + ": " + String(cString: strerror(errno))) }
        if toSource {
            // what's on disk now is the baseline for later saves
            for i in 0..<records.count { rawRecords[i] = recordText(i) }
            dirty.removeAll()
            deleted = 0
            revisionCount += 1
            stamp()
        }
    }

    // ---- relationships ---------------------------------------------------

    public func familiesAsChild(_ p: Person) -> [Family] { p.childOf.compactMap { family($0) } }

    public func familiesAsSpouse(_ p: Person) -> [Family] { p.spouseIn.compactMap { family($0) } }

    /// Father then mother, both from [parentFamily], so they are never
    /// taken from two different families.
    public func father(_ p: Person) -> Person? { parentFamily(p)?.husband.flatMap { person($0) } }

    public func mother(_ p: Person) -> Person? { parentFamily(p)?.wife.flatMap { person($0) } }

    /// The family a person's father and mother come from: the first family
    /// they are a child of by birth (`FAMC` with no `PEDI`, or `PEDI birth`)
    /// that names a parent; failing that, the first adoptive, foster or
    /// other family that does.
    public func parentFamily(_ p: Person) -> Family? {
        var other: Family? = nil
        for link in p.node.links("FAMC") {
            guard let f = family(link.value) else { continue }
            if f.husband.flatMap({ person($0) }) == nil && f.wife.flatMap({ person($0) }) == nil { continue }
            let pedi = link.text("PEDI").jStrip()
            if pedi.isEmpty || pedi.jEqualsIgnoreCase("birth") { return f }
            if other == nil { other = f }
        }
        return other
    }

    public func parents(_ p: Person) -> [Person] {
        resolve(familiesAsChild(p).flatMap { [$0.husband, $0.wife].compactMap { $0 } })
    }

    public func spouses(_ p: Person) -> [Person] {
        resolve(familiesAsSpouse(p).compactMap { $0.partnerOf(p.id) })
    }

    public func children(_ p: Person) -> [Person] {
        resolve(familiesAsSpouse(p).flatMap { $0.children })
    }

    /// Children of the same family (full siblings, or half-siblings where
    /// the file models them in a shared family).
    public func siblings(_ p: Person) -> [Person] {
        resolve(familiesAsChild(p).flatMap { $0.children }.filter { $0 != p.id })
    }

    /// Children of a parent's other families: they share one parent with
    /// `p` but not a family. Full siblings (and `p`) are left out.
    public func halfSiblings(_ p: Person) -> [Person] {
        let own = p.childOf
        let full = siblings(p)
        return resolve(parents(p)
            .flatMap { familiesAsSpouse($0) }
            .filter { !own.contains($0.id) }
            .flatMap { $0.children }
            .filter { $0 != p.id })
            .filter { !full.contains($0) }
    }

    public func members(_ f: Family) -> [Person] {
        resolve([f.husband, f.wife].compactMap { $0 } + f.children)
    }

    /// Everyone reachable through parent links, nearest generation first.
    /// Cycle-safe (malformed files can make a person their own ancestor).
    public func ancestors(_ p: Person) -> [Person] { closure(p, parents) }

    public func descendants(_ p: Person) -> [Person] { closure(p, children) }

    private func closure(_ start: Person, _ next: (Person) -> [Person]) -> [Person] {
        var seen: [Person] = []
        var seenSet = Set<Person>()
        var queue = next(start)
        var head = 0
        while head < queue.count {
            let p = queue[head]
            head += 1
            if p != start && seenSet.insert(p).inserted {
                seen.append(p)
                queue.append(contentsOf: next(p))
            }
        }
        return seen
    }

    private func resolve(_ ids: [String]) -> [Person] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }.compactMap { person($0) }
    }

    // ---- search ----------------------------------------------------------

    /// True if every whitespace-separated term occurs in the person's name,
    /// ignoring case and accents ("jose" matches "José").
    public func nameMatches(_ p: Person, _ query: String) -> Bool {
        let hay = searchText[p.id] ?? ""
        for term in Genealogy.fold(query).jSplit("\\s+") where !term.isEmpty && !hay.jContains(term) { return false }
        return true
    }

    /// The other names and nicknames that made `p` match `query`, when the
    /// main name alone would not have: `find ruiz` lists María Gómez as
    /// `María Gómez de Ruiz`. Empty when the main name holds every term.
    public func matchedAs(_ p: Person, _ query: String) -> String {
        let main = Genealogy.fold(p.name.full())
        var missing: [String] = []
        for term in Genealogy.fold(query).jSplit("\\s+") where !term.isEmpty && !main.jContains(term) { missing.append(term) }
        if missing.isEmpty { return "" }
        var others: [String] = []
        p.otherNames().forEach { others.append($0.name.full()) }
        others.append(contentsOf: p.nicknames())
        var used: [String] = []
        for other in others {
            let folded = Genealogy.fold(other)
            let before = missing.count
            missing.removeAll { folded.jContains($0) }
            if missing.count != before { used.append(other) }
            if missing.isEmpty { break }
        }
        return used.joined(separator: ", ")
    }

    /// Lower-case and strip diacritics for forgiving comparisons.
    public static func fold(_ s: String) -> String {
        var scalars = String.UnicodeScalarView()
        for u in s.decomposedStringWithCanonicalMapping.unicodeScalars {
            switch u.properties.generalCategory {
            case .nonspacingMark, .spacingMark, .enclosingMark: continue
            default: scalars.append(u)
            }
        }
        return String(scalars).jLower()
            // letters Unicode doesn't take apart into a base and a mark
            .jReplace("ł", "l").jReplace("ø", "o").jReplace("đ", "d").jReplace("ð", "d").jReplace("ı", "i")
            .jReplace("ß", "ss").jReplace("æ", "ae").jReplace("œ", "oe").jReplace("þ", "th")
    }
}
