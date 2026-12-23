import Foundation
import GedcomClient
import GedcomCore
@testable import GedcomDaemon
import GedcomJSON
import Testing

/// Every editable value, echoed everywhere the API and the shell show it.
///
/// Each nested suite edits one kind of value through the apps' edit calls
/// (over real HTTP) and then checks the exact value in every place it
/// appears: the person's page, the people list in each sort, search, the
/// chips of relatives on other people's pages, family titles and lists,
/// pedigree and descendant charts, the users of notes and sources, and the
/// shell's prompt, `ls`, `show`, `tree` and `find` (run in a shell session
/// on the same file, as an attached shell would). Every edit must move the
/// file's `revision`, and every kind of edit must survive saving, closing
/// and reopening, a new daemon, and a forced stop's recovery copy.
/// Port of `EchoTest`.
final class Echo: @unchecked Sendable {
    static let GED = """
        0 HEAD
        1 GEDC
        2 VERS 5.5.1
        1 CHAR UTF-8
        0 @I1@ INDI
        1 NAME Juan /Pérez/
        1 SEX M
        1 BIRT
        2 DATE 1900
        1 DEAT
        2 DATE 1970
        1 FAMS @F1@
        0 @I2@ INDI
        1 NAME María /López/
        1 NAME María /López/ de Pérez
        2 TYPE married
        1 SEX F
        1 BIRT
        2 DATE 1905
        1 FAMS @F1@
        0 @I3@ INDI
        1 NAME Tomás /Pérez/
        1 SEX M
        1 BIRT
        2 DATE 20 JUN 1930
        2 PLAC Segovia
        1 RESI
        2 DATE 1950
        1 NOTE Likes trains.
        1 NOTE @N1@
        1 SOUR @S1@
        1 OBJE @M1@
        1 FAMC @F1@
        1 FAMS @F2@
        0 @I4@ INDI
        1 NAME Ana /Pérez/
        1 SEX F
        1 BIRT
        2 DATE 1932
        1 NOTE @N1@
        1 FAMC @F1@
        0 @I5@ INDI
        1 NAME Lucía /Gómez/
        1 SEX F
        1 BIRT
        2 DATE 1933
        1 FAMS @F2@
        0 @I6@ INDI
        1 NAME Tomás /Pérez/
        1 SEX M
        1 BIRT
        2 DATE 1960
        1 FAMC @F2@
        0 @F1@ FAM
        1 HUSB @I1@
        1 WIFE @I2@
        1 CHIL @I3@
        1 CHIL @I4@
        1 MARR
        2 DATE 1925
        0 @F2@ FAM
        1 HUSB @I3@
        1 WIFE @I5@
        1 CHIL @I6@
        1 MARR
        2 DATE 1955
        1 SOUR @S1@
        0 @N1@ NOTE Shared research note.
        1 CONT Second line.
        0 @S1@ SOUR
        1 TITL Parish register
        0 @M1@ OBJE
        1 FILE tomas.jpg
        2 FORM jpg
        1 TITL Portrait
        0 TRLR

        """

    let t: TestServer
    var client: DaemonClient { t.client }
    let ged: URL
    var id: String
    var session: String?
    var revision: Int64 = 0

    init() throws {
        t = try TestServer()
        ged = t.dir.appendingPathComponent("perez.ged")
        write(Echo.GED, to: ged)
        id = try t.client.post("files", obj("path", ged.path)).string("id")!
        revision = try rev()
    }

    func startServer() throws {
        try t.startServer()
        session = nil
    }

    // ---- helpers ---------------------------------------------------------------

    func f(_ rest: String) -> String { "files/" + id + "/" + rest }

    func rev() throws -> Int64 { num(try client.get(f(""))["revision"]) }

    /// Posts an edit; checks the reply's revision moved past the last one, and
    /// that `changes` and the file summary say so too (clients refresh on it).
    @discardableResult
    func edit(_ what: String, _ body: JsonObject, sourceLocation: SourceLocation = #_sourceLocation) throws -> JsonObject {
        let reply = try client.post(f(what + "/edit"), body)
        XCTAssertFalse(list(reply["changes"]).isEmpty, "the edit changed something: \(body)", sourceLocation: sourceLocation)
        let now = num(reply["revision"])
        XCTAssertTrue(now > revision, "revision moves on with \(body)", sourceLocation: sourceLocation)
        XCTAssertEqual(now, num(try client.get(f("changes?after=\(revision)&wait=0"))["revision"]), sourceLocation: sourceLocation)
        XCTAssertEqual(now, try rev(), sourceLocation: sourceLocation)
        XCTAssertEqual(true, try client.get(f(""))["dirty"], sourceLocation: sourceLocation)
        revision = now
        return reply
    }

    func person(_ key: String) throws -> JsonObject { try client.get(f("people/" + key)) }

    func family(_ key: String) throws -> JsonObject { try client.get(f("families/" + key)) }

    func people(_ query: String) throws -> [JsonObject] { list(try client.get(f("people?" + query))["people"]) }

    static func withKey(_ list: [JsonObject], _ key: String, sourceLocation: SourceLocation = #_sourceLocation) -> JsonObject {
        guard let x = list.first(where: { $0["key"] == .string(key) || $0["family"] == .string(key) }) else {
            Issue.record("no \(key) in \(list)", sourceLocation: sourceLocation)
            return JsonObject()
        }
        return x
    }

    /// Every summary of `key` the API gives anywhere: lists, relatives' pages,
    /// families, charts and record users. Each must be the same.
    func summariesOf(_ key: String) throws -> [JsonObject] {
        let k = JsonValue.string(key)
        var out: [JsonObject] = []
        for sort in ["name", "born", "file"] { out.append(Echo.withKey(try people("sort=" + sort), key)) }
        for p in try people("sort=file") {
            let page = try person(str(p["key"]))
            for par in list(page["parents"]) {
                for who in ["father", "mother"] {
                    if let o = par[who]?.object, o["key"] == k { out.append(o) }
                }
                out += list(par["siblings"]).filter { $0["key"] == k }
            }
            out += list(page["halfSiblings"]).filter { $0["key"] == k }
            for fam in list(page["families"]) {
                if let o = fam["partner"]?.object, o["key"] == k { out.append(o) }
                out += list(fam["children"]).filter { $0["key"] == k }
            }
        }
        for fk in ["F1", "F2"] {
            let fam = try family(fk)
            for who in ["husband", "wife"] {
                if let o = fam[who]?.object, o["key"] == k { out.append(o) }
            }
            out += list(fam["children"]).filter { $0["key"] == k }
        }
        Echo.collect(try client.get(f("people/I6/pedigree?depth=3")), key, &out)
        Echo.collect(try client.get(f("people/I1/descendants?depth=3")), key, &out)
        for rec in ["N1", "S1"] {
            for u in list(try client.get(f("records/" + rec))["users"]) where u["key"] == k {
                if let o = u["person"]?.object { out.append(o) }
            }
        }
        return out
    }

    /// The summaries of `key` in a pedigree or descendants chart.
    static func collect(_ chart: JsonObject, _ key: String, _ out: inout [JsonObject]) {
        let k = JsonValue.string(key)
        if chart["key"] == k { out.append(summaryPart(chart)) }
        for who in ["father", "mother"] {
            if let m = chart[who]?.object { collect(m, key, &out) }
        }
        if let fams = chart["families"]?.array {
            for fam in fams.compactMap(\.object) {
                if let o = fam["partner"]?.object, o["key"] == k { out.append(o) }
                for c in list(fam["children"]) { collect(c, key, &out) }
            }
        }
    }

    static let SUMMARY = ["key", "name", "given", "surname", "sex", "born", "died", "deceased", "lifespan"]

    static func summaryPart(_ m: JsonObject) -> JsonObject {
        var out = JsonObject()
        for k in SUMMARY { out[k] = m[k] ?? .null }
        return out
    }

    /// Checks every summary of `key` has these values, and counts them.
    func everySummary(_ key: String, _ expected: JsonObject, _ atLeast: Int, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let all = try summariesOf(key)
        XCTAssertTrue(all.count >= atLeast, "found \(all.count) summaries of \(key), expected \(atLeast)", sourceLocation: sourceLocation)
        for s in all {
            for (k, v) in expected { XCTAssertEqual(v, s[k], "\(key).\(k) in \(s)", sourceLocation: sourceLocation) }
        }
        let page = try person(key)
        for (k, v) in expected { XCTAssertEqual(v, page[k], "\(key).\(k) on their page", sourceLocation: sourceLocation) }
    }

    /// Runs a line in a shell session on the file (as `gedcom-shell FILE`
    /// attached to the daemon would), starting at I3; returns its output.
    func shell(_ line: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> String {
        if session == nil { session = try client.post(f("shell"), obj("color", false, "home", "I3")).string("session") }
        let reply = try client.post("shell/" + session! + "/run", obj("line", line))
        XCTAssertEqual(true, reply["ok"], line + " → " + str(reply["output"]), sourceLocation: sourceLocation)
        return str(reply["output"])
    }

    func prompt() throws -> String {
        if session == nil { _ = try shell("pwd") }
        return str(try client.post("shell/" + session! + "/run", obj("line", "pwd"))["prompt"])
    }

    /// The line of a listing or tree that mentions `token`.
    static func lineWith(_ text: String, _ token: String, sourceLocation: SourceLocation = #_sourceLocation) -> String {
        guard let l = lines(text).first(where: { $0.contains(token) }) else {
            Issue.record("no line with \(token) in\n\(text)", sourceLocation: sourceLocation)
            return ""
        }
        return l
    }

    /// `show`'s line for a relative: `  son           I3     Name (lifespan)`.
    static func relative(_ label: String, _ key: String, _ labelText: String) -> String {
        "  " + label.jPadRight(12) + "  " + key.jPadRight(6) + " " + labelText
    }

    // ---- persistence ---------------------------------------------------------------

    /// One edit of every kind, unsaved.
    func editEverything() throws {
        try edit("people/I3", obj(
            "set", obj("given", "Tomás Iker", "surname", "Fábregas", "suffix", "Jr.", "occupation", "Sailor"),
            "events", [obj("ref", "RESI:0", "seen", obj("date", "1950"), "set", obj("date", "1935", "place", "Cuenca")),
                       obj("add", "EVEN", "set", obj("type", "First communion", "date", "1938"))],
            "notes", [obj("ref", "NOTE:0", "seen", obj("text", "Likes trains."), "set", obj("text", "Likes trains\nand boats.")),
                      obj("ref", "NOTE:1", "remove", true)],
            "names", [obj("add", "", "set", obj("given", "Tomás", "surname", "Pérez Gómez", "type", "birth"))],
            "nicknames", obj("seen", [String](), "set", ["Tito", "Adri"])))
        try edit("people/I4", obj("set", obj("sex", "M"), "events", [obj("add", "DEAT", "set", obj())]))
        try edit("people/I6", obj("events", [obj("ref", "BIRT:0", "remove", true)]))
        try edit("families/F2", obj("events", [obj("ref", "MARR:0", "set", obj("date", "12 mar 1956")), obj("add", "DIV", "set", obj())],
                                    "notes", [obj("add", "", "set", obj("text", "Civil wedding."))]))
        try edit("records/S1", obj("lines", [obj("ref", "0", "set", obj("value", "Parish register of Segovia")),
                                             obj("add", "AUTH", "set", obj("value", "Diocese"))]))
        try edit("records/N1", obj("text", "Updated research note.\nSecond line."))
        try edit("records/M1", obj("lines", [obj("ref", "1", "set", obj("value", "Portrait of Tomás"))]))
    }

    /// Everything the API shows of the file, as JSON text, with the file's id
    /// and revisions taken out so copies can be compared.
    func snapshot() throws -> String {
        var all = JsonObject()
        for sort in ["name", "born", "file"] { all.put("people " + sort, try people("sort=" + sort)) }
        all.put("search", try people("q=tito"))
        for p in try people("sort=file") {
            let key = str(p["key"])
            all.put(key, try person(key))
            all.put(key + " pedigree", try client.get(f("people/" + key + "/pedigree?depth=3")))
            all.put(key + " descendants", try client.get(f("people/" + key + "/descendants?depth=3")))
        }
        all.put("families", try client.get(f("families")))
        for fk in ["F1", "F2"] { all.put(fk, try family(fk)) }
        for kind in ["notes", "sources", "media"] {
            let records = try client.get(f("records?kind=" + kind))
            all.put(kind, records)
            for r in list(records["records"]) { all.put(str(r["key"]), try client.get(f("records/" + str(r["key"])))) }
        }
        return Json.write(JsonValue.object(all)).replacingOccurrences(of: id, with: "ID").jReplaceAll("\"revision\":\\d+", "\"revision\":0")
    }
}

@Suite struct EchoTests {
    // ---- the main name -------------------------------------------------------

    @Suite final class MainName {
        static let NAME = "Tomás Iker Fábregas Jr."
        let e: Echo

        init() throws {
            e = try Echo()
            let reply = try e.edit("people/I3", obj(
                "set", obj("given", "Tomás Iker", "surname", "Fábregas", "suffix", "Jr."),
                "seen", obj("given", "Tomás", "surname", "Pérez", "suffix", "")))
            XCTAssertEqual(.string(MainName.NAME), map(reply["person"])["name"])
        }

        @Test func onThePersonsPage() throws {
            let p = try e.person("I3")
            XCTAssertEqual(.string(MainName.NAME), p["name"])
            XCTAssertEqual("Tomás Iker", p["given"])
            XCTAssertEqual("Fábregas", p["surname"])
            XCTAssertEqual("Jr.", p["suffix"])
            let fields = map(p["fields"])
            XCTAssertEqual(["Tomás Iker", "Fábregas", "Jr."], [fields["given"], fields["surname"], fields["suffix"]])
        }

        @Test func inEverySummaryOfThem() throws {
            // three lists, their parents' and son's pages, their sister's, wife's, two families, two charts, two records
            try e.everySummary("I3", obj("name", MainName.NAME, "given", "Tomás Iker", "surname", "Fábregas"), 14)
        }

        @Test func inTheListsOrderAndSearch() throws {
            XCTAssertEqual(["I3", "I5", "I2", "I4", "I1", "I6"], keys(try e.people("sort=name")), "Fábregas sorts first now")
            XCTAssertEqual(["I3"], keys(try e.people("q=fabregas")), "accents folded")
            XCTAssertEqual(["I3"], keys(try e.people("q=TOMAS%20jr")))
            XCTAssertEqual("", Echo.withKey(try e.people("q=fabregas"), "I3")["matched"])
            XCTAssertFalse(keys(try e.people("q=perez")).contains("I3"), "the old surname no longer finds them")
        }

        @Test func inFamilyTitles() throws {
            let title = MainName.NAME + " & Lucía Gómez"
            XCTAssertEqual(.string(title), try e.family("F2")["title"])
            XCTAssertEqual(.string(title), Echo.withKey(list(try e.client.get(e.f("families"))["families"]), "F2")["title"])
            XCTAssertEqual(["F2"], keys(list(try e.client.get(e.f("families?q=fabregas%20lucia"))["families"])))
            let users = list(try e.client.get(e.f("records/S1"))["users"])
            XCTAssertEqual([.string(MainName.NAME + " (b. 1930)"), .string(title)], users.map { $0["title"] ?? .null })
            XCTAssertEqual(.string(MainName.NAME + " (b. 1930)"), Echo.withKey(list(try e.client.get(e.f("records/N1"))["users"]), "I3")["title"])
        }

        @Test func inTheShell() throws {
            let NAME = MainName.NAME
            XCTAssertEqual(NAME + " I3 * › ", try e.prompt(), "unsaved")
            _ = try e.client.post(e.f("save"), obj())
            XCTAssertEqual(NAME + " I3 › ", try e.prompt(), "saved")
            XCTAssertTrue(try e.shell("show").hasPrefix(NAME + "  I3\n"), try e.shell("show"))
            XCTAssertTrue(Echo.lineWith(try e.shell("ls /people"), " I3 ").contains(NAME))
            XCTAssertTrue(Echo.lineWith(try e.shell("find fabregas"), " I3 ").contains(NAME))
            XCTAssertTrue(try e.shell("show @F2@").hasPrefix(NAME + " & Lucía Gómez  F2\n"))
            XCTAssertTrue(try e.shell("show @I1@").contains(Echo.relative("son", "I3", NAME + " (b. 1930)")), try e.shell("show @I1@"))
            XCTAssertTrue(try e.shell("show @I6@").contains(Echo.relative("father", "I3", NAME + " (b. 1930)")))
            XCTAssertTrue(Echo.lineWith(try e.shell("ls /families"), " F2 ").contains(NAME))
            XCTAssertTrue(try e.shell("tree @I1@").contains(NAME + " (b. 1930)  I3"))
            XCTAssertTrue(try e.shell("show @S1@").contains(Echo.relative("person", "I3", NAME + " (b. 1930)")))
            XCTAssertTrue(try e.shell("show @S1@").contains("F2     " + NAME + " & Lucía Gómez"))
        }
    }

    /// A shell sitting in a family, or holding results of `find`, sees an
    /// app's edit at its next command.
    @Test func aShellsPlaceAndFindResultsFollowEdits() throws {
        let e = try Echo()
        _ = try e.shell("cd /families/F2")
        XCTAssertTrue(Echo.lineWith(try e.shell("find perez"), " I3 ").contains("Tomás Pérez"))
        try e.edit("people/I3", obj("set", obj("given", "Tomás Iker")))
        try e.edit("families/F2", obj("events", [obj("ref", "MARR:0", "set", obj("date", "1956"))]))
        XCTAssertTrue(try e.prompt().hasPrefix("Tomás Iker Pérez & Lucía Gómez F2"), try e.prompt())
        let show = try e.shell("show")
        XCTAssertTrue(show.hasPrefix("Tomás Iker Pérez & Lucía Gómez  F2\n"), show)
        XCTAssertTrue(show.contains("Married         1956\n"), show)
        XCTAssertTrue(Echo.lineWith(try e.shell("ls"), " I3 ").contains("Tomás Iker Pérez"), try e.shell("ls"))
        XCTAssertTrue(Echo.lineWith(try e.shell("ls /found"), " I3 ").contains("Tomás Iker Pérez"), try e.shell("ls /found"))
    }

    // ---- sex -------------------------------------------------------------------

    @Suite final class Sex {
        let e: Echo

        init() throws {
            e = try Echo()
            try e.edit("people/I4", obj("set", obj("sex", "M"), "seen", obj("sex", "F")))
        }

        @Test func inEverySummary() throws {
            try e.everySummary("I4", obj("sex", "M"), 7)
            XCTAssertEqual("M", map(try e.person("I4")["fields"])["sex"])
        }

        @Test func inTheShellsWording() throws {
            XCTAssertTrue(try e.shell("show @I3@").contains(Echo.relative("brother", "I4", "Ana Pérez (b. 1932)")), try e.shell("show @I3@"))
            XCTAssertTrue(try e.shell("show @I1@").contains(Echo.relative("son", "I4", "Ana Pérez (b. 1932)")))
            XCTAssertTrue(Echo.lineWith(try e.shell("ls siblings"), " I4 ").contains("brother"))
            XCTAssertTrue(Echo.lineWith(try e.shell("ls /people"), " I4 ").contains(" M "))
            XCTAssertTrue(try e.shell("show /").contains("People          6  (4 male, 2 female, 0 unknown)"), try e.shell("show /"))
        }

        @Test func aPartnersSexDoesNotMoveThemInTheFamily() throws {
            try e.edit("people/I5", obj("set", obj("sex", "U")))
            let fam = try e.family("F2")
            XCTAssertEqual("I5", map(fam["wife"])["key"])
            XCTAssertEqual("U", map(fam["wife"])["sex"])
            XCTAssertEqual("wife", Echo.withKey(list(try e.person("I5")["families"]), "F2")["role"])
            XCTAssertTrue(Echo.lineWith(try e.shell("ls spouses"), " I5 ").contains("spouse"))
        }
    }

    // ---- life events: born, died, deceased, lifespan ------------------------------

    @Suite final class LifeEvents {
        let e: Echo

        init() throws { e = try Echo() }

        static func refs(_ p: JsonObject) -> [JsonValue] { list(p["events"]).map { $0["ref"] ?? .null } }

        @Test func anEmptyDeathMakesThemDeceasedAndRemovingItUndoes() throws {
            try e.edit("people/I4", obj("events", [obj("add", "DEAT", "set", obj())]))
            try e.everySummary("I4", obj("born", "1932", "died", "", "deceased", true, "lifespan", "1932–†"), 7)
            XCTAssertEqual("yes", map(try e.person("I4")["fields"])["deceased"])
            XCTAssertTrue(try e.shell("tree @I1@").contains("Ana Pérez (1932–†)  I4"))
            XCTAssertTrue(Echo.lineWith(try e.shell("ls /people"), " I4 ").contains("†"))
            XCTAssertTrue(try e.shell("show @I4@").contains("Died            yes\n"), try e.shell("show @I4@"))

            let deat = list(try e.person("I4")["events"]).first { $0["tag"] == "DEAT" } ?? JsonObject()
            XCTAssertEqual("", deat["value"], "a bare death shows no value")
            try e.edit("people/I4", obj("events", [obj("ref", deat["ref"], "seen", obj("date", ""), "remove", true)]))
            try e.everySummary("I4", obj("died", "", "deceased", false, "lifespan", "b. 1932"), 7)
            XCTAssertEqual("no", map(try e.person("I4")["fields"])["deceased"])
            XCTAssertTrue(try e.shell("tree @I1@").contains("Ana Pérez (b. 1932)  I4"))
        }

        @Test func aDeathDateByTheForm() throws {
            try e.edit("people/I4", obj("set", obj("death.date", "3 mar 1990", "death.place", "Lanús")))
            try e.everySummary("I4", obj("died", "1990", "deceased", true, "lifespan", "1932–1990"), 7)
            let ev = list(try e.person("I4")["events"]).last ?? JsonObject()
            XCTAssertEqual(["DEAT", "3 MAR 1990", "Lanús"], [ev["tag"], ev["date"], ev["place"]])
            XCTAssertTrue(try e.shell("show @I4@").contains("Died            3 MAR 1990, Lanús\n"))
            XCTAssertTrue(try e.shell("show @I4@").contains("Age             ~58 at death"))
            XCTAssertTrue(Echo.lineWith(try e.shell("ls -l /people"), " I4 ").contains("Lanús"))
            XCTAssertEqual(["I4"], keys(try e.people("q=ana")))
        }

        @Test func aBurialAloneGivesTheDeathYear() throws {
            try e.edit("people/I4", obj("events", [obj("add", "BURI", "set", obj("date", "1991", "place", "Chacarita"))]))
            try e.everySummary("I4", obj("died", "1991", "deceased", true, "lifespan", "1932–1991"), 7)
            XCTAssertTrue(Echo.lineWith(try e.shell("ls /people"), " I4 ").contains("1991"))
        }

        @Test func editingTheBirthByItsEvent() throws {
            try e.edit("people/I6", obj("events", [obj("ref", "BIRT:0", "seen", obj("date", "1960"), "set", obj("date", "abt 1920"))]))
            try e.everySummary("I6", obj("born", "~1920", "lifespan", "b. ~1920"), 7)
            XCTAssertEqual("ABT 1920", map(try e.person("I6")["fields"])["birth.date"])
            XCTAssertEqual(["I1", "I2", "I6", "I3", "I4", "I5"], keys(try e.people("sort=born")))
            XCTAssertTrue(try e.shell("tree @I3@").contains("Tomás Pérez (b. ~1920)  I6"), try e.shell("tree @I3@"))
            XCTAssertTrue(Echo.lineWith(try e.shell("ls -s birth /people"), " I6 ").contains("~1920"))
            XCTAssertTrue(try e.shell("find -b 1915..1925").contains("Tomás Pérez"))
        }

        @Test func removingTheBirthEmptiesTheBornField() throws {
            try e.edit("people/I6", obj("events", [obj("ref", "BIRT:0", "seen", obj("date", "1960"), "remove", true)]))
            try e.everySummary("I6", obj("born", "", "lifespan", ""), 7)
            XCTAssertEqual("I6", keys(try e.people("sort=born")).last, "the undated go last")
        }

        @Test func eventsStayInDateOrderAsTheyChange() throws {
            try e.edit("people/I3", obj("events", [obj("add", "EVEN", "set", obj("type", "First communion", "date", "1938"))]))
            XCTAssertEqual(["BIRT:0", "EVEN:0", "RESI:0"], LifeEvents.refs(try e.person("I3")))
            try e.edit("people/I3", obj("events", [obj("ref", "RESI:0", "seen", obj("date", "1950"), "set", obj("date", "1935", "place", "Cuenca"))]))
            let p = try e.person("I3")
            XCTAssertEqual(["BIRT:0", "RESI:0", "EVEN:0"], LifeEvents.refs(p))
            let resi = list(p["events"])[1]
            XCTAssertEqual(["1935", 1935, "Cuenca"], [resi["date"], resi["year"], resi["place"]])
            XCTAssertEqual(.object(["type": "", "date": "1935", "place": "Cuenca", "value": ""]), resi["fields"])
            XCTAssertEqual("1935", map(p["fields"])["residence.date"])
            XCTAssertEqual("Cuenca", map(p["fields"])["residence.place"])
            let show = try e.shell("show")
            XCTAssertTrue(show.contains("Residence       1935, Cuenca\n"), show)
            XCTAssertTrue(show.contains("Event           First communion, 1938\n"), show)
            XCTAssertTrue(try e.shell("find -p cuenca").contains("Tomás Pérez"))
        }

        @Test func aFactsValueAndType() throws {
            try e.edit("people/I3", obj("events", [obj("add", "OCCU", "set", obj("value", "Sailor"))]))
            var p = try e.person("I3")
            var occu = list(p["events"]).first { $0["tag"] == "OCCU" } ?? JsonObject()
            XCTAssertEqual("Sailor", occu["value"])
            XCTAssertEqual("Sailor", map(p["fields"])["occupation"])
            XCTAssertEqual("", map(p["present"])["occupation"])
            try e.edit("people/I3", obj("events", [obj("ref", "OCCU:0", "seen", obj("value", "Sailor"),
                                                       "set", obj("value", "Captain", "type", "Merchant navy"))]))
            p = try e.person("I3")
            occu = list(p["events"]).first { $0["tag"] == "OCCU" } ?? JsonObject()
            XCTAssertEqual(["Captain", "Merchant navy"], [occu["value"], occu["type"]])
            XCTAssertEqual("Captain", map(p["fields"])["occupation"])
            XCTAssertEqual("Merchant navy", map(p["present"])["occupation"])
            XCTAssertTrue(try e.shell("show").contains("Occupation      Captain, Merchant navy\n"))
        }
    }

    // ---- families: married, divorced ----------------------------------------------

    @Suite final class FamilyEvents {
        let e: Echo

        init() throws { e = try Echo() }

        @Test func theMarriageDate() throws {
            try e.edit("families/F2", obj("events", [obj("ref", "MARR:0", "seen", obj("date", "1955"), "set", obj("date", "12 mar 1956", "place", "Segovia"))]))
            XCTAssertEqual("1956", try e.family("F2")["married"])
            XCTAssertEqual("12 MAR 1956", map(try e.family("F2")["fields"])["marriage.date"])
            XCTAssertEqual("1956", Echo.withKey(list(try e.client.get(e.f("families"))["families"]), "F2")["married"])
            for who in ["I3", "I5"] {
                let married = map(Echo.withKey(list(try e.person(who)["families"]), "F2")["married"])
                XCTAssertEqual(["12 MAR 1956", 1956, "Segovia"], [married["date"], married["year"], married["place"]])
            }
            let chart = list(try e.client.get(e.f("people/I1/descendants?depth=3"))["families"])[0]
            let f2 = Echo.withKey(list(list(chart["children"])[0]["families"]), "F2")
            XCTAssertEqual("12 MAR 1956", map(f2["married"])["date"])
            XCTAssertTrue(try e.shell("tree @I3@").contains("[F2 m. 1956]"), try e.shell("tree @I3@"))
            XCTAssertTrue(Echo.lineWith(try e.shell("ls /families"), " F2 ").contains("1956"))
            XCTAssertTrue(try e.shell("show @F2@").contains("Married         12 MAR 1956, Segovia\n"))
            XCTAssertTrue(try e.shell("show @I5@").contains("Married         12 MAR 1956, Segovia\n"))
        }

        @Test func aDivorceAndRemovingTheMarriage() throws {
            try e.edit("families/F2", obj("events", [obj("add", "DIV", "set", obj("date", "1970")),
                                                     obj("ref", "MARR:0", "seen", obj("date", "1955"), "remove", true)]))
            let fam = try e.family("F2")
            XCTAssertEqual("", fam["married"])
            XCTAssertEqual("yes", map(fam["fields"])["divorced"])
            XCTAssertEqual("", Echo.withKey(list(try e.client.get(e.f("families"))["families"]), "F2")["married"])
            for who in ["I3", "I5"] {
                let f2 = Echo.withKey(list(try e.person(who)["families"]), "F2")
                XCTAssertEqual(JsonValue.null, f2["married"])
                XCTAssertEqual(true, f2["divorced"])
            }
            let chart = list(try e.client.get(e.f("people/I3/descendants?depth=1"))["families"])[0]
            XCTAssertEqual(true, chart["divorced"])
            XCTAssertEqual(JsonValue.null, chart["married"])
            XCTAssertTrue(Echo.lineWith(try e.shell("tree @I3@"), "∞").hasSuffix("[F2]"), try e.shell("tree @I3@"))
            XCTAssertTrue(try e.shell("show @F2@").contains("Divorced        1970\n"))
        }

        @Test func theDivorcedFieldOfTheForm() throws {
            try e.edit("families/F2", obj("set", obj("divorced", "yes")))
            XCTAssertEqual(true, Echo.withKey(list(try e.person("I5")["families"]), "F2")["divorced"])
            XCTAssertEqual(["MARR:0", "DIV:0"], list(try e.family("F2")["events"]).map { $0["ref"] ?? .null })
            try e.edit("families/F2", obj("set", obj("divorced", "no")))
            XCTAssertEqual(false, Echo.withKey(list(try e.person("I5")["families"]), "F2")["divorced"])
        }

        @Test func theHiddenFieldOfTheForm() throws {
            XCTAssertEqual(false, Echo.withKey(list(try e.person("I5")["families"]), "F2")["hidden"])
            XCTAssertEqual("no", map(try e.family("F2")["fields"])["hidden"])
            try e.edit("families/F2", obj("set", obj("hidden", "yes"), "seen", obj("hidden", "no")))
            for who in ["I3", "I5"] {
                let f2 = Echo.withKey(list(try e.person(who)["families"]), "F2")
                XCTAssertEqual(true, f2["hidden"])
                XCTAssertEqual((f2.keys.firstIndex(of: "divorced") ?? -9) + 1, f2.keys.firstIndex(of: "hidden"), "\(f2.keys)")
            }
            XCTAssertEqual("yes", map(try e.family("F2")["fields"])["hidden"])
            let chart = list(try e.client.get(e.f("people/I3/descendants?depth=1"))["families"])[0]
            XCTAssertEqual(true, chart["hidden"])
            XCTAssertEqual((chart.keys.firstIndex(of: "divorced") ?? -9) + 1, chart.keys.firstIndex(of: "hidden"), "\(chart.keys)")
            // nothing else hides it
            XCTAssertFalse(Echo.withKey(list(try e.client.get(e.f("families"))["families"]), "F2").keys.isEmpty)
            XCTAssertTrue(Echo.lineWith(try e.shell("ls /families"), " F2 ").contains("F2"))
            XCTAssertTrue(try e.shell("edit @F2@ hidden=yes").contains("no changes"))

            let refused = refusal { try self.e.client.post(self.e.f("families/F2/edit"), obj("set", obj("hidden", "perhaps"))) }
            XCTAssertEqual(422, refused.status)

            _ = try e.client.post(e.f("save"), obj())
            XCTAssertTrue(read(e.ged).contains("1 _HIDE Y"))
            try e.edit("families/F2", obj("set", obj("hidden", "no")))
            XCTAssertEqual(false, Echo.withKey(list(try e.person("I5")["families"]), "F2")["hidden"])
            _ = try e.client.post(e.f("save"), obj())
            XCTAssertFalse(read(e.ged).contains("_HIDE"))
        }
    }

    // ---- other names and nicknames ----------------------------------------------

    @Suite final class OtherNames {
        let e: Echo

        init() throws {
            e = try Echo()
            try e.edit("people/I3", obj("names", [obj("add", "", "set", obj("given", "Tomás", "surname", "Pérez Gómez", "type", "birth"))],
                                        "nicknames", obj("seen", [String](), "set", ["Tito"])))
        }

        @Test func onThePage() throws {
            let p = try e.person("I3")
            XCTAssertEqual(["Tito"], p["nicknames"])
            let other = list(p["otherNames"])[0]
            XCTAssertEqual("Tomás Pérez Gómez", other["name"])
            XCTAssertEqual("birth", other["type"])
            XCTAssertEqual("NAME:1", other["ref"])
            XCTAssertEqual(.object(["given": "Tomás", "surname": "Pérez Gómez", "type": "birth"]), other["fields"])
            XCTAssertEqual("Tomás Pérez", p["name"], "the main name is unchanged")
        }

        @Test func inSearch() throws {
            XCTAssertEqual(["I3"], keys(try e.people("q=tito")))
            XCTAssertEqual("Tito", Echo.withKey(try e.people("q=tito"), "I3")["matched"])
            XCTAssertEqual(["I3"], keys(try e.people("q=gomez%20tomas")))
            XCTAssertEqual("Tomás Pérez Gómez", Echo.withKey(try e.people("q=gomez%20tomas"), "I3")["matched"])
            XCTAssertTrue(Echo.lineWith(try e.shell("find tito"), " I3 ").contains("Tito"))
        }

        @Test func inTheShell() throws {
            let show = try e.shell("show")
            XCTAssertTrue(show.contains("Nickname        Tito\n"), show)
            XCTAssertTrue(show.contains("Also known as   Tomás Pérez Gómez  (birth)\n"), show)
        }

        /// Words after the surname (`María /López/ de Pérez`) stay there
        /// whatever part of the name is edited.
        @Test func aNameWithWordsAfterTheSurname() throws {
            let other = list(try e.person("I2")["otherNames"])[0]
            XCTAssertEqual("María López de Pérez", other["name"])
            XCTAssertEqual(.object(["given": "María de Pérez", "surname": "López", "type": "married"]), other["fields"])
            try e.edit("people/I2", obj("names", [obj("ref", "NAME:1", "seen", obj("type", "married"), "set", obj("type", "aka"))]))
            XCTAssertEqual("María López de Pérez", list(try e.person("I2")["otherNames"])[0]["name"], "only the type changed")
            try e.edit("people/I2", obj("names", [obj("ref", "NAME:1", "seen", obj("surname", "López"), "set", obj("surname", "López Díaz"))]))
            XCTAssertEqual("María López Díaz de Pérez", list(try e.person("I2")["otherNames"])[0]["name"])
            XCTAssertEqual(.object(["given": "María de Pérez", "surname": "López Díaz", "type": "aka"]),
                           list(try e.person("I2")["otherNames"])[0]["fields"])
            XCTAssertTrue(try e.shell("show @I2@").contains("Also known as   María López Díaz de Pérez\n"), try e.shell("show @I2@"))
            try e.edit("people/I2", obj("names", [obj("ref", "NAME:1", "seen", obj("given", "María de Pérez"), "set", obj("given", "Mariela de Pérez"))]))
            XCTAssertEqual("Mariela López Díaz de Pérez", list(try e.person("I2")["otherNames"])[0]["name"])
        }

        @Test func editedAndRemoved() throws {
            try e.edit("people/I3", obj("names", [obj("ref", "NAME:1", "seen", obj("surname", "Pérez Gómez"), "set", obj("surname", "Pérez Ruiz", "type", "aka"))],
                                        "nicknames", obj("seen", ["Tito"], "set", ["Tito", "Adri"])))
            var p = try e.person("I3")
            XCTAssertEqual(["Tito", "Adri"], p["nicknames"])
            XCTAssertEqual("Tomás Pérez Ruiz", list(p["otherNames"])[0]["name"])
            XCTAssertEqual([], keys(try e.people("q=gomez%20tomas")), "the old other name no longer finds them")
            XCTAssertEqual(["I3"], keys(try e.people("q=ruiz")))
            XCTAssertEqual(["I3"], keys(try e.people("q=adri")))
            XCTAssertTrue(try e.shell("show").contains("Also known as   Tomás Pérez Ruiz\n"))
            XCTAssertTrue(try e.shell("show").contains("Nicknames       Tito, Adri\n"))

            try e.edit("people/I3", obj("names", [obj("ref", "NAME:1", "seen", obj("surname", "Pérez Ruiz"), "remove", true)],
                                        "nicknames", obj("seen", ["Tito", "Adri"], "set", [String]())))
            p = try e.person("I3")
            XCTAssertEqual([], p["otherNames"])
            XCTAssertEqual([], p["nicknames"])
            XCTAssertEqual([], keys(try e.people("q=tito")))
            XCTAssertEqual([], keys(try e.people("q=ruiz")))
            XCTAssertFalse(try e.shell("show").contains("Also known as"))
            XCTAssertFalse(try e.shell("show").contains("Nickname"))
            XCTAssertTrue(try e.shell("find tito").contains("no matches"))
        }
    }

    // ---- notes ---------------------------------------------------------------------

    @Suite final class Notes {
        let e: Echo

        init() throws { e = try Echo() }

        @Test func anInlineNoteEditedAddedAndRemoved() throws {
            try e.edit("people/I3", obj("notes", [
                obj("ref", "NOTE:0", "seen", obj("text", "Likes trains."), "set", obj("text", "Likes trains\nand boats.")),
                obj("add", "", "set", obj("text", "Moved in 1950."))]))
            let p = try e.person("I3")
            XCTAssertEqual(["Likes trains\nand boats.", "Shared research note.\nSecond line.", "Moved in 1950."], p["notes"])
            XCTAssertEqual(["Likes trains\nand boats.", "Shared research note.\nSecond line.", "Moved in 1950."],
                           list(p["noteItems"]).map { $0["text"] ?? .null })
            XCTAssertEqual(["NOTE:0", "NOTE:1", "NOTE:2"], list(p["noteItems"]).map { $0["ref"] ?? .null })
            XCTAssertTrue(try e.shell("show").contains("Notes\n  Likes trains\n  and boats.\n  Shared research note.\n  Second line.\n  Moved in 1950.\n"),
                          try e.shell("show"))

            try e.edit("people/I3", obj("notes", [obj("ref", "NOTE:2", "seen", obj("text", "Moved in 1950."), "remove", true),
                                                  obj("ref", "NOTE:0", "seen", obj("text", "Likes trains\nand boats."), "set", obj("text", ""))]))
            XCTAssertEqual(["Shared research note.\nSecond line."], try e.person("I3")["notes"])
            XCTAssertFalse(try e.shell("show").contains("trains"))
        }

        @Test func unlinkingASharedNote() throws {
            XCTAssertEqual(2, num(Echo.withKey(list(try e.client.get(e.f("records?kind=notes"))["records"]), "N1")["usedBy"]))
            try e.edit("people/I3", obj("notes", [obj("ref", "NOTE:1", "seen", obj("text", "Shared research note.\nSecond line."), "remove", true)]))
            let p = try e.person("I3")
            XCTAssertEqual(["Likes trains."], p["notes"])
            XCTAssertEqual(["S1", "M1"], keys(list(p["records"])), "no longer cites the note")
            XCTAssertEqual(1, num(Echo.withKey(list(try e.client.get(e.f("records?kind=notes"))["records"]), "N1")["usedBy"]))
            let n1 = try e.client.get(e.f("records/N1"))
            XCTAssertEqual(1, n1["usedBy"])
            XCTAssertEqual(["I4"], keys(list(n1["users"])))
            XCTAssertTrue(Echo.lineWith(try e.shell("ls /notes"), " N1 ").jStrip().hasSuffix(" 1"), try e.shell("ls /notes"))
            XCTAssertFalse(try e.shell("show @N1@").contains(" I3 "))
            XCTAssertFalse(try e.shell("show").contains("Shared research note."))
        }

        /// GEDCOM 7 links a shared note with `SNOTE`: it is one of the
        /// person's notes, to edit (on its record) and unlink like any other.
        @Test func aGedcom7SharedNote() throws {
            let seven = e.t.dir.appendingPathComponent("seven.ged")
            write("""
                0 HEAD
                1 GEDC
                2 VERS 7.0
                0 @I1@ INDI
                1 NAME Ana /Sol/
                1 NOTE Inline.
                1 SNOTE @N1@
                0 @N1@ SNOTE Shared in seven.
                0 TRLR

                """, to: seven)
            e.id = try e.client.post("files", obj("path", seven.path)).string("id")!
            e.revision = try e.rev()
            let p = try e.person("I1")
            XCTAssertEqual(["Inline.", "Shared in seven."], p["notes"])
            XCTAssertEqual(.array([.object(obj("ref", "NOTE:0", "text", "Inline.", "shared", nil)),
                                   .object(obj("ref", "SNOTE:0", "text", "Shared in seven.", "shared", "N1"))]), p["noteItems"])

            try e.edit("records/N1", obj("seenText", "Shared in seven.", "text", "Shared, edited."))
            XCTAssertEqual("Shared, edited.", list(try e.person("I1")["noteItems"])[1]["text"])
            let refused = refusal { try self.e.client.post(self.e.f("people/I1/edit"), obj("notes", [obj("ref", "SNOTE:0", "set", obj("text", "x"))])) }
            XCTAssertEqual(422, refused.status)
            XCTAssertTrue(refused.message.contains("edit it on its own page"), refused.message)

            try e.edit("people/I1", obj("notes", [obj("ref", "SNOTE:0", "seen", obj("text", "Shared, edited."), "remove", true)]))
            XCTAssertEqual(["Inline."], try e.person("I1")["notes"])
            XCTAssertEqual(1, list(try e.person("I1")["noteItems"]).count)
            XCTAssertEqual(0, try e.client.get(e.f("records/N1"))["usedBy"])
            XCTAssertTrue(read(seven).contains("1 SNOTE @N1@"), "unsaved yet")
            _ = try e.client.post(e.f("save"), obj())
            XCTAssertFalse(read(seven).contains("1 SNOTE"), read(seven))
        }

        @Test func aFamilyNote() throws {
            try e.edit("families/F2", obj("notes", [obj("add", "", "set", obj("text", "Civil wedding."))]))
            XCTAssertEqual(["Civil wedding."], try e.family("F2")["notes"])
            XCTAssertEqual("NOTE:0", list(try e.family("F2")["noteItems"])[0]["ref"])
            XCTAssertTrue(try e.shell("show @F2@").contains("Notes\n  Civil wedding.\n"))
        }
    }

    // ---- lines of notes, sources and media --------------------------------------

    @Suite final class RecordLines {
        let e: Echo

        init() throws { e = try Echo() }

        @Test func aSourcesTitle() throws {
            try e.edit("records/S1", obj("lines", [obj("ref", "0", "seen", obj("value", "Parish register"), "set", obj("value", "Parish register of Segovia"))]))
            let t = "Parish register of Segovia"
            XCTAssertEqual(.string(t), try e.client.get(e.f("records/S1"))["title"])
            XCTAssertEqual(.string(t), list(try e.client.get(e.f("records/S1"))["fields"])[0]["value"])
            XCTAssertEqual(.string(t), Echo.withKey(list(try e.client.get(e.f("records?kind=sources"))["records"]), "S1")["title"])
            XCTAssertEqual(["S1"], keys(list(try e.client.get(e.f("records?kind=sources&q=segovia"))["records"])))
            XCTAssertEqual(.string(t), Echo.withKey(list(try e.person("I3")["records"]), "S1")["title"])
            XCTAssertEqual(.string(t), Echo.withKey(list(try e.family("F2")["records"]), "S1")["title"])
            XCTAssertTrue(Echo.lineWith(try e.shell("ls /sources"), " S1 ").contains(t), try e.shell("ls /sources"))
            XCTAssertTrue(try e.shell("show @S1@").hasPrefix(t + "  S1\n"), try e.shell("show @S1@"))
        }

        @Test func aSharedNotesText() throws {
            try e.edit("records/N1", obj("seenText", "Shared research note.\nSecond line.", "text", "Updated research note.\nSecond line."))
            let text = "Updated research note.\nSecond line."
            XCTAssertEqual(.string(text), try e.client.get(e.f("records/N1"))["text"])
            XCTAssertEqual("Updated research note.", try e.client.get(e.f("records/N1"))["title"])
            XCTAssertEqual("Updated research note.", Echo.withKey(list(try e.client.get(e.f("records?kind=notes"))["records"]), "N1")["title"])
            for who in ["I3", "I4"] {
                let p = try e.person(who)
                XCTAssertTrue(list(p["noteItems"]).contains { $0["text"] == .string(text) && $0["shared"] == "N1" }, who)
                XCTAssertTrue((p["notes"]?.array ?? []).contains(.string(text)), who)
                XCTAssertEqual("Updated research note.", Echo.withKey(list(p["records"]), "N1")["title"])
            }
            XCTAssertTrue(try e.shell("show @I4@").contains("Notes\n  Updated research note.\n  Second line.\n"), try e.shell("show @I4@"))
            XCTAssertTrue(Echo.lineWith(try e.shell("ls /notes"), " N1 ").contains("Updated research note."))
            XCTAssertTrue(try e.shell("show @N1@").contains(text + "\n"))
        }

        @Test func aMediaTitle() throws {
            try e.edit("records/M1", obj("lines", [obj("ref", "1", "seen", obj("value", "Portrait"), "set", obj("value", "Portrait of Tomás"))]))
            let t = "Portrait of Tomás"
            XCTAssertEqual(.string(t), list(try e.person("I3")["photos"])[0]["title"])
            XCTAssertEqual(.string(t), Echo.withKey(list(try e.person("I3")["records"]), "M1")["title"])
            XCTAssertEqual(.string(t), Echo.withKey(list(try e.client.get(e.f("records?kind=media"))["records"]), "M1")["title"])
            XCTAssertTrue(Echo.lineWith(try e.shell("ls /media"), " M1 ").contains(t))
        }

        @Test func addingAndRemovingLines() throws {
            try e.edit("records/S1", obj("lines", [obj("add", "AUTH", "set", obj("value", "Diocese"))]))
            let fields = list(try e.client.get(e.f("records/S1"))["fields"])
            XCTAssertEqual(["TITL", "AUTH"], Array(fields.map { $0["tag"] ?? .null }.prefix(2)))
            XCTAssertEqual("Diocese", fields[1]["value"])
            XCTAssertTrue(try e.shell("show @S1@").contains("Author          Diocese\n"))
            try e.edit("records/S1", obj("lines", [obj("ref", "0", "seen", obj("tag", "TITL"), "remove", true)]))
            XCTAssertEqual("Diocese", try e.client.get(e.f("records/S1"))["title"], "the author stands in for a title")
            XCTAssertEqual("Diocese", Echo.withKey(list(try e.person("I3")["records"]), "S1")["title"])
        }
    }

    // ---- persistence ---------------------------------------------------------------

    @Test func everyKindOfEditSurvivesSavingClosingAndReopening() throws {
        let e = try Echo()
        try e.editEverything()
        let before = try e.snapshot()
        XCTAssertTrue(before.contains("Tomás Iker Fábregas Jr."))

        let saved = try e.client.post(e.f("save"), obj())
        XCTAssertEqual(true, saved["saved"])
        XCTAssertTrue(num(saved["revision"]) > e.revision, "saving moves the revision too")
        XCTAssertEqual(false, try e.client.get(e.f(""))["dirty"])
        XCTAssertEqual(before, try e.snapshot(), "saving changes nothing shown")

        _ = try e.client.post(e.f("close"), obj())
        XCTAssertEqual(.string(e.id), try e.client.post("files", obj("path", e.ged.path))["id"])
        XCTAssertEqual(before, try e.snapshot(), "read back from the file")

        e.t.stop()
        try e.startServer()
        _ = try e.client.post("files", obj("path", e.ged.path))
        XCTAssertEqual(before, try e.snapshot(), "read back by a new daemon")
        XCTAssertTrue(try e.shell("show").hasPrefix("Tomás Iker Fábregas Jr.  I3\n"))
    }

    @Test func unsavedEditsSurviveAForcedStop() throws {
        let e = try Echo()
        try e.editEverything()
        let before = try e.snapshot()
        _ = try e.client.post("daemon/stop", obj("force", true))
        var copy: URL?
        for _ in 0..<100 where copy == nil {
            // not a copy still being written: those are hidden temp files, renamed into place when done
            if let first = try? FileManager.default.contentsOfDirectory(atPath: e.t.home.recoveryDir.path)
                .first(where: { !$0.hasPrefix(".") }) {
                copy = e.t.home.recoveryDir.appendingPathComponent(first)
            } else {
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
        XCTAssertNotNil(copy, "a recovery copy was written")
        XCTAssertFalse(read(e.ged).contains("Fábregas"), "the file itself is untouched")
        e.t.stop()

        try e.startServer()
        let recovered = e.t.dir.appendingPathComponent("perez.ged")
        if let copy {
            try? FileManager.default.removeItem(at: recovered)
            try FileManager.default.copyItem(at: copy, to: recovered)
        }
        _ = try e.client.post("files", obj("path", recovered.path))
        XCTAssertEqual(before, try e.snapshot(), "the recovery copy holds every edit")
    }
}
