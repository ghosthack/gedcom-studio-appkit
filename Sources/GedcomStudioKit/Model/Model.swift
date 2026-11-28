import Foundation
import GedcomJSON

/// The daemon's replies (see `docs/api.md`) as records, read from the objects
/// `Json` parses. Readers are lenient: a missing field is empty, never an
/// error, so a newer daemon with extra fields still works.
public enum Model {

    // ---- reading JSON objects ----------------------------------------------------

    /// Java's `String.valueOf` on a value: text as is, anything else as JSON.
    static func text(_ v: JsonValue) -> String {
        switch v {
        case .string(let s): return s
        case .null: return "null"
        case .double(let d): return Json.javaDouble(d)
        default: return Json.write(v)
        }
    }

    static func str(_ m: JsonObject?, _ key: String) -> String {
        guard let v = m?[key], !v.isNull else { return "" }
        return text(v)
    }

    static func num(_ m: JsonObject?, _ key: String) -> Int64 {
        switch m?[key] {
        case .int(let n)?: return n
        case .double(let d)?: return d.isFinite && abs(d) < 9.2e18 ? Int64(d) : 0
        default: return 0
        }
    }

    static func intOrNull(_ m: JsonObject?, _ key: String) -> Int? {
        switch m?[key] {
        case .int(let n)?: return Int(truncatingIfNeeded: n)
        case .double(let d)?: return d.isFinite && abs(d) < 9.2e18 ? Int(d) : nil
        default: return nil
        }
    }

    static func bool(_ m: JsonObject?, _ key: String) -> Bool {
        m?[key] == .bool(true)
    }

    static func map(_ m: JsonObject?, _ key: String) -> JsonObject? {
        m?[key]?.object
    }

    static func list<T>(_ m: JsonObject?, _ key: String, _ f: (JsonObject) -> T) -> [T] {
        guard let a = m?[key]?.array else { return [] }
        return a.compactMap { $0.object.map(f) }
    }

    static func strings(_ m: JsonObject?, _ key: String) -> [String] {
        guard let a = m?[key]?.array else { return [] }
        return a.compactMap { $0.isNull ? nil : text($0) }
    }

    /// An object of strings, in its order (`fields`, `present`).
    static func stringMap(_ m: JsonObject?, _ key: String) -> OrderedStrings {
        var out = OrderedStrings()
        if let x = map(m, key) {
            for (k, v) in x { out[k] = v.isNull ? "" : text(v) }
        }
        return out
    }

    /// The daemon's short dates mark approximate years with `~` (`1850–~1920`);
    /// people read "c. 1920" better, as the web app writes it.
    public static func approx(_ s: String) -> String {
        guard s.contains("~") else { return s }
        return s.replacingOccurrences(of: "~\\s*(?=\\d)", with: "c. ", options: .regularExpression)
    }

    private static func summary(_ m: JsonObject?, _ key: String) -> PersonSummary? {
        map(m, key).map(PersonSummary.from)
    }

    // ---- files ------------------------------------------------------------------

    public struct FileInfo: Equatable {
        public var id, name, path, gedcom, encoding: String
        public var people, families, notes, sources, media: Int64
        public var dirty: Bool
        public var dirtyCount: Int64
        public var changedOnDisk: Bool
        public var revision: Int64
        public var home: String
        public var warnings: [String]

        public static func from(_ m: JsonObject) -> FileInfo {
            let r = map(m, "records")
            return FileInfo(id: str(m, "id"), name: str(m, "name"), path: str(m, "path"), gedcom: str(m, "gedcom"),
                            encoding: str(m, "encoding"), people: num(m, "people"), families: num(m, "families"),
                            notes: num(r, "notes"), sources: num(r, "sources"), media: num(r, "media"),
                            dirty: bool(m, "dirty"), dirtyCount: num(m, "dirtyCount"), changedOnDisk: bool(m, "changedOnDisk"),
                            revision: num(m, "revision"), home: str(m, "home"), warnings: strings(m, "warnings"))
        }
    }

    public struct RecentFile: Equatable {
        public var id, name, path: String
        public var open, exists: Bool
        static func from(_ m: JsonObject) -> RecentFile {
            RecentFile(id: str(m, "id"), name: str(m, "name"), path: str(m, "path"), open: bool(m, "open"), exists: bool(m, "exists"))
        }
    }

    public struct Files: Equatable {
        public var open: [FileInfo]
        public var recent: [RecentFile]
        public static func from(_ m: JsonObject) -> Files {
            Files(open: list(m, "files", FileInfo.from), recent: list(m, "recent", RecentFile.from))
        }
    }

    // ---- people -----------------------------------------------------------------

    public struct PersonSummary: Equatable, Hashable {
        public var key, name, given, surname, sex, born, died: String
        public var deceased: Bool
        public var lifespan: String
        public var photo: String?
        public var matched: String
        public var photoCrop: Crop?
        /// `photoCrop` is newer than the first daemons: `cropKnown` says whether
        /// this one sent it (nil then means "no crop", not "don't know").
        public var cropKnown: Bool

        public init(key: String, name: String, given: String = "", surname: String = "", sex: String = "U",
                    born: String = "", died: String = "", deceased: Bool = false, lifespan: String = "",
                    photo: String? = nil, matched: String = "", photoCrop: Crop? = nil, cropKnown: Bool = false) {
            self.key = key; self.name = name; self.given = given; self.surname = surname; self.sex = sex
            self.born = born; self.died = died; self.deceased = deceased; self.lifespan = lifespan
            self.photo = photo; self.matched = matched; self.photoCrop = photoCrop; self.cropKnown = cropKnown
        }

        public static func from(_ m: JsonObject) -> PersonSummary {
            let photo: String? = (m["photo"] == nil || m["photo"] == .null) ? nil : str(m, "photo")
            return PersonSummary(key: str(m, "key"), name: str(m, "name"), given: str(m, "given"), surname: str(m, "surname"),
                                 sex: str(m, "sex"), born: approx(str(m, "born")), died: approx(str(m, "died")),
                                 deceased: bool(m, "deceased"), lifespan: approx(str(m, "lifespan")), photo: photo,
                                 matched: str(m, "matched"), photoCrop: Crop.from(map(m, "photoCrop")),
                                 cropKnown: m["photoCrop"] != nil)
        }

        /// The name to show: an unnamed person still needs a label.
        public var displayName: String {
            name.isBlank ? "Unnamed (" + key + ")" : name
        }
    }

    public struct People: Equatable {
        public var total: Int64
        public var people: [PersonSummary]
        public var revision: Int64
        static func from(_ m: JsonObject) -> People {
            People(total: num(m, "total"), people: list(m, "people", PersonSummary.from), revision: num(m, "revision"))
        }
    }

    /// An event as shown, and for editing: its `ref` (`RESI:1`), its editable
    /// `fields` (type, date, place, value) and whether it holds more (`details`).
    public struct Event: Equatable {
        public var tag, label, type, date: String
        public var year: Int?
        public var place, value, ref: String
        public var fields: OrderedStrings
        public var details: Bool

        public init(tag: String, label: String, type: String, date: String, year: Int?, place: String, value: String,
                    ref: String = "", fields: OrderedStrings = OrderedStrings(), details: Bool = false) {
            self.tag = tag; self.label = label; self.type = type; self.date = date; self.year = year
            self.place = place; self.value = value; self.ref = ref; self.fields = fields; self.details = details
        }

        static func from(_ m: JsonObject?) -> Event? {
            guard let m else { return nil }
            return Event(tag: str(m, "tag"), label: str(m, "label"), type: str(m, "type"), date: str(m, "date"),
                         year: intOrNull(m, "year"), place: str(m, "place"), value: str(m, "value"), ref: str(m, "ref"),
                         fields: stringMap(m, "fields"), details: bool(m, "details"))
        }
    }

    /// A further name; `fields` are its parts (given, surname, type).
    public struct OtherName: Equatable {
        public var name, type, ref: String
        public var fields: OrderedStrings
        static func from(_ m: JsonObject) -> OtherName {
            OtherName(name: str(m, "name"), type: str(m, "type"), ref: str(m, "ref"), fields: stringMap(m, "fields"))
        }
    }

    /// One note on a person or family; `shared` is the note record's key when
    /// it is a shared note (edited on its own page), else nil.
    public struct NoteItem: Equatable {
        public var ref, text: String
        public var shared: String?
        static func from(_ m: JsonObject) -> NoteItem {
            NoteItem(ref: str(m, "ref"), text: str(m, "text"), shared: (m["shared"] ?? .null).isNull ? nil : str(m, "shared"))
        }
    }

    public struct ParentFamily: Equatable {
        public var family: String
        public var father, mother: PersonSummary?
        public var siblings: [PersonSummary]
        static func from(_ m: JsonObject) -> ParentFamily {
            ParentFamily(family: str(m, "family"), father: summary(m, "father"), mother: summary(m, "mother"),
                         siblings: list(m, "siblings", PersonSummary.from))
        }
    }

    public struct OwnFamily: Equatable {
        public var family, role: String
        public var partner: PersonSummary?
        public var married: Event?
        public var divorced: Bool
        /// The family is marked `1 _HIDE Y`, so the person page leaves it out until asked.
        public var hidden: Bool
        public var children: [PersonSummary]
        static func from(_ m: JsonObject) -> OwnFamily {
            OwnFamily(family: str(m, "family"), role: str(m, "role"), partner: summary(m, "partner"),
                      married: Event.from(map(m, "married")), divorced: bool(m, "divorced"), hidden: bool(m, "hidden"),
                      children: list(m, "children", PersonSummary.from))
        }
    }

    public struct Crop: Equatable, Hashable, CustomStringConvertible {
        public var left, top, width, height: Int
        public init(_ left: Int, _ top: Int, _ width: Int, _ height: Int) {
            self.left = left; self.top = top; self.width = width; self.height = height
        }
        static func from(_ m: JsonObject?) -> Crop? {
            guard let m else { return nil }
            return Crop(Int(num(m, "left")), Int(num(m, "top")), Int(num(m, "width")), Int(num(m, "height")))
        }
        public var description: String { "Crop[left=\(left), top=\(top), width=\(width), height=\(height)]" }
    }

    public struct Photo: Equatable {
        public var url: String?
        public var file, title, date: String
        public var crop: Crop?
        static func from(_ m: JsonObject) -> Photo {
            Photo(url: (m["url"] ?? .null).isNull ? nil : str(m, "url"), file: str(m, "file"), title: str(m, "title"),
                  date: str(m, "date"), crop: Crop.from(map(m, "crop")))
        }
    }

    public struct RecordRef: Equatable {
        public var key, kind, title: String
        static func from(_ m: JsonObject) -> RecordRef {
            RecordRef(key: str(m, "key"), kind: str(m, "kind"), title: str(m, "title"))
        }
    }

    public struct Person: Equatable {
        public var summary: PersonSummary
        public var suffix: String
        public var otherNames: [OtherName]
        public var nicknames: [String]
        public var events: [Event]
        public var parents: [ParentFamily]
        public var halfSiblings: [PersonSummary]
        public var families: [OwnFamily]
        public var notes: [String]
        public var photos: [Photo]
        public var records: [RecordRef]
        public var fields: OrderedStrings
        public var present: OrderedStrings
        public var noteItems: [NoteItem]

        public static func from(_ m: JsonObject) -> Person {
            Person(summary: PersonSummary.from(m), suffix: str(m, "suffix"), otherNames: list(m, "otherNames", OtherName.from),
                   nicknames: strings(m, "nicknames"), events: list(m, "events", { Event.from($0)! }),
                   parents: list(m, "parents", ParentFamily.from), halfSiblings: list(m, "halfSiblings", PersonSummary.from),
                   families: list(m, "families", OwnFamily.from), notes: strings(m, "notes"), photos: list(m, "photos", Photo.from),
                   records: list(m, "records", RecordRef.from), fields: stringMap(m, "fields"), present: stringMap(m, "present"),
                   noteItems: list(m, "noteItems", NoteItem.from))
        }

        public var key: String { summary.key }

        /// Everyone this person can be unlinked from, with the `unlink` path
        /// for each, in the order the person page shows them.
        public func relatives() -> [Relative] {
            var out: [Relative] = []
            for pf in parents {
                if let f = pf.father { out.append(Relative(person: f, role: "Father", unlinkPath: "father")) }
                if let m = pf.mother { out.append(Relative(person: m, role: "Mother", unlinkPath: "mother")) }
                for s in pf.siblings { out.append(Relative(person: s, role: "Sibling", unlinkPath: "siblings/" + s.key)) }
            }
            for f in families {
                if let p = f.partner { out.append(Relative(person: p, role: "Spouse", unlinkPath: "spouses/" + p.key)) }
                for c in f.children { out.append(Relative(person: c, role: "Child", unlinkPath: "children/" + c.key)) }
            }
            return out
        }
    }

    /// A relative and how to unlink them (see `unlink` in the API).
    public struct Relative: Equatable {
        public var person: PersonSummary
        public var role: String
        public var unlinkPath: String
    }

    // ---- charts -------------------------------------------------------------------

    /// `pedigree`: a person with their parents, recursively; a missing parent is nil.
    public final class Pedigree {
        public let person: PersonSummary
        public let father: Pedigree?
        public let mother: Pedigree?
        public init(_ person: PersonSummary, _ father: Pedigree?, _ mother: Pedigree?) {
            self.person = person; self.father = father; self.mother = mother
        }
        public static func from(_ m: JsonObject?) -> Pedigree? {
            guard let m else { return nil }
            return Pedigree(PersonSummary.from(m), from(map(m, "father")), from(map(m, "mother")))
        }
    }

    /// `descendants`: a person with their families and children, recursively.
    public final class Descendants {
        public let person: PersonSummary
        public let families: [DescendantFamily]
        public init(_ person: PersonSummary, _ families: [DescendantFamily]) {
            self.person = person; self.families = families
        }
        public static func from(_ m: JsonObject) -> Descendants {
            Descendants(PersonSummary.from(m), list(m, "families", DescendantFamily.from))
        }
    }

    public struct DescendantFamily {
        public var family: String
        public var partner: PersonSummary?
        public var married: Event?
        public var divorced: Bool
        public var children: [Descendants]
        public init(_ family: String, _ partner: PersonSummary?, _ married: Event?, _ divorced: Bool, _ children: [Descendants]) {
            self.family = family; self.partner = partner; self.married = married; self.divorced = divorced; self.children = children
        }
        static func from(_ m: JsonObject) -> DescendantFamily {
            DescendantFamily(str(m, "family"), summary(m, "partner"), Event.from(map(m, "married")), bool(m, "divorced"),
                             list(m, "children", Descendants.from))
        }
    }

    // ---- families -----------------------------------------------------------------

    public struct FamilySummary: Equatable {
        public var key, title, married: String
        public var children: Int64
        static func from(_ m: JsonObject) -> FamilySummary {
            FamilySummary(key: str(m, "key"), title: str(m, "title"), married: str(m, "married"), children: num(m, "children"))
        }
    }

    public struct Family: Equatable {
        public var key, title, married: String
        public var husband, wife: PersonSummary?
        public var children: [PersonSummary]
        public var events: [Event]
        public var notes: [String]
        public var records: [RecordRef]
        public var fields: OrderedStrings
        public var noteItems: [NoteItem]
        public static func from(_ m: JsonObject) -> Family {
            Family(key: str(m, "key"), title: str(m, "title"), married: str(m, "married"), husband: summary(m, "husband"),
                   wife: summary(m, "wife"), children: list(m, "children", PersonSummary.from),
                   events: list(m, "events", { Event.from($0)! }), notes: strings(m, "notes"),
                   records: list(m, "records", RecordRef.from), fields: stringMap(m, "fields"),
                   noteItems: list(m, "noteItems", NoteItem.from))
        }
    }

    // ---- notes, sources, media ----------------------------------------------------

    /// `file` and `mime` are set for media whose file is on this computer.
    public struct RecordSummary: Equatable {
        public var key, kind, title: String
        public var usedBy: Int64
        public var file, mime: String?
        public init(_ key: String, _ kind: String, _ title: String, _ usedBy: Int64, _ file: String?, _ mime: String?) {
            self.key = key; self.kind = kind; self.title = title; self.usedBy = usedBy; self.file = file; self.mime = mime
        }
        static func from(_ m: JsonObject) -> RecordSummary {
            RecordSummary(str(m, "key"), str(m, "kind"), str(m, "title"), num(m, "usedBy"),
                          (m["file"] ?? .null).isNull ? nil : str(m, "file"), (m["mime"] ?? .null).isNull ? nil : str(m, "mime"))
        }

        /// The address of a picture to show for it, if it is one.
        public var thumbnail: String? {
            guard let file else { return nil }
            guard let mime else { return file }
            return mime.hasPrefix("image/") ? file : nil
        }
    }

    /// A line of a record: `ref` is its path (`2.0`), `editable` whether its value can change.
    public struct RecordField: Equatable {
        public var label, tag, value: String
        public var depth: Int
        public var link, linkKind: String?
        public var ref: String
        public var editable: Bool
        static func from(_ m: JsonObject) -> RecordField {
            RecordField(label: str(m, "label"), tag: str(m, "tag"), value: str(m, "value"), depth: Int(num(m, "depth")),
                        link: (m["link"] ?? .null).isNull ? nil : str(m, "link"),
                        linkKind: (m["linkKind"] ?? .null).isNull ? nil : str(m, "linkKind"),
                        ref: str(m, "ref"), editable: bool(m, "editable"))
        }
    }

    public struct RecordUser: Equatable {
        public var kind, key, title: String
        public var person: PersonSummary?
        static func from(_ m: JsonObject) -> RecordUser {
            RecordUser(kind: str(m, "kind"), key: str(m, "key"), title: str(m, "title"), person: summary(m, "person"))
        }
    }

    public struct RecordDetail: Equatable {
        public var key, kind, title: String
        public var usedBy: Int64
        public var text: String
        public var fields: [RecordField]
        public var users: [RecordUser]
        public var file: String?
        public static func from(_ m: JsonObject) -> RecordDetail {
            RecordDetail(key: str(m, "key"), kind: str(m, "kind"), title: str(m, "title"), usedBy: num(m, "usedBy"),
                         text: str(m, "text"), fields: list(m, "fields", RecordField.from), users: list(m, "users", RecordUser.from),
                         file: (m["file"] ?? .null).isNull ? nil : str(m, "file"))
        }
    }

    // ---- field definitions --------------------------------------------------------

    public struct FieldDef: Equatable {
        public var key, label, group, kind: String
        public var extra: Bool
        static func from(_ m: JsonObject) -> FieldDef {
            FieldDef(key: str(m, "key"), label: str(m, "label"), group: str(m, "group"), kind: str(m, "kind"), extra: bool(m, "extra"))
        }
    }

    public struct FieldDefs: Equatable {
        public var person, family: [FieldDef]
        public var dates: String
        static func from(_ m: JsonObject) -> FieldDefs {
            FieldDefs(person: list(m, "person", FieldDef.from), family: list(m, "family", FieldDef.from), dates: str(m, "dates"))
        }
    }

    /// What `add`, `link` and `unlink` return.
    public struct Outcome: Equatable {
        public var message: String
        public var person: Person?
        public var revision: Int64
        static func from(_ m: JsonObject) -> Outcome {
            Outcome(message: str(m, "message"), person: map(m, "person").map(Person.from), revision: num(m, "revision"))
        }
    }
}

/// A string-to-string map that keeps its keys in order (Java's `LinkedHashMap<String, String>`).
public struct OrderedStrings: Equatable, Sequence, ExpressibleByDictionaryLiteral {
    public private(set) var keys: [String] = []
    private var storage: [String: String] = [:]

    public init() {}
    public init(dictionaryLiteral elements: (String, String)...) {
        for (k, v) in elements { self[k] = v }
    }
    public init(_ pairs: [(String, String)]) {
        for (k, v) in pairs { self[k] = v }
    }

    public subscript(key: String) -> String? {
        get { storage[key] }
        set {
            if let newValue {
                if storage.updateValue(newValue, forKey: key) == nil { keys.append(key) }
            } else if storage.removeValue(forKey: key) != nil {
                keys.removeAll { $0 == key }
            }
        }
    }

    public func containsKey(_ k: String) -> Bool { storage[k] != nil }
    public var count: Int { keys.count }
    public var isEmpty: Bool { keys.isEmpty }
    public var dictionary: [String: String] { storage }

    public func makeIterator() -> AnyIterator<(key: String, value: String)> {
        var i = 0
        let keys = self.keys, storage = self.storage
        return AnyIterator {
            guard i < keys.count else { return nil }
            defer { i += 1 }
            return (keys[i], storage[keys[i]]!)
        }
    }

    /// Equal like Java's `Map.equals`: same entries, any order.
    public static func == (a: OrderedStrings, b: OrderedStrings) -> Bool { a.storage == b.storage }

    public var json: JsonObject {
        var o = JsonObject()
        for (k, v) in self { o[k] = .string(v) }
        return o
    }
}

extension String {
    /// Java's `isBlank`: empty or only white space.
    var isBlank: Bool { allSatisfy { $0.isWhitespace } }
    /// Java's `strip`.
    var stripped: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
