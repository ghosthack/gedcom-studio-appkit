import Foundation
import Testing
@testable import GedcomCore

@Suite final class CharsetsTests {
    private let HEAD_ANSEL = "0 HEAD\n1 CHAR ANSEL\n"

    @Test func testRealAnselCombiningMarksBecomePrecomposed() {
        // "Adri´an Mu~noz" with ANSEL acute (E2) and tilde (E4) before the base letter
        let d = Charsets.decode(bytes(HEAD_ANSEL, "1 NAME Tom", 0xE2, "as /Mu", 0xE4, "noz/\n",
                                      "1 PLAC M", 0xE8, "unchen\n1 PLAC Fran", 0xF0, "cois\n"))
        XCTAssertEqual("ANSEL", d.detected)
        XCTAssertTrue(d.text.jContains("Tomás /Muñoz/"), d.text)
        XCTAssertTrue(d.text.jContains("München"))
        XCTAssertTrue(d.text.jContains("François"))
        XCTAssertFalse(d.mismatch())
    }

    @Test func testAnselSpacingCharacters() {
        XCTAssertEqual("Łódź", Ansel.decode(bytes(0xA1, 0xE2, "od", 0xE2, "z")))
        XCTAssertEqual("Øster", Ansel.decode(bytes(0xA2, "ster")))
    }

    @Test func testLatin1MislabelledAsAnsel() {
        // José (é = E9), María (í = ED), Gómez (ó = F3) in ISO-8859-1
        let d = Charsets.decode(bytes(HEAD_ANSEL, "1 NAME Jos", 0xE9, " /G", 0xF3, "mez/\n", "1 NAME Mar", 0xED, "a\n"))
        XCTAssertEqual("windows-1252", d.detected)
        XCTAssertTrue(d.text.jContains("José /Gómez/"), d.text)
        XCTAssertTrue(d.text.jContains("María"))
        XCTAssertTrue(d.mismatch())
    }

    @Test func testUtf8MislabelledAsAnsel() {
        let text = HEAD_ANSEL + "1 NAME Renée /Müller/\n"
        let d = Charsets.decode(Array(text.utf8))
        XCTAssertEqual("UTF-8", d.detected)
        XCTAssertTrue(text.jEquals(d.text))
    }

    @Test func testUtf8BomIsStripped() {
        let d = Charsets.decode([0xEF, 0xBB, 0xBF] + Array("0 HEAD\n1 CHAR UTF-8\n1 NAME Zoë\n".utf8))
        XCTAssertTrue(d.text.jStartsWith("0 HEAD"))
        XCTAssertTrue(d.text.jContains("Zoë"))
        XCTAssertFalse(d.mismatch())
    }

    @Test func testUtf16WithoutBom() {
        let d = Charsets.decode(UnicodeBytes.utf16Bytes("0 HEAD\n1 CHAR UNICODE\n1 NAME Ægir\n", littleEndian: true))
        XCTAssertEqual("UTF-16LE", d.detected)
        XCTAssertTrue(d.text.jContains("Ægir"))
    }

    @Test func testPlainAsciiKeepsDeclaredName() {
        let d = Charsets.decode(Array("0 HEAD\n1 CHAR ANSEL\n".utf8))
        XCTAssertEqual("ANSEL", d.detected)
        XCTAssertFalse(d.mismatch())
    }
}

@Suite final class GedcomParserTests {
    @Test func testContinuationLinesFoldIntoValue() {
        let r = GedcomParser.parse("""
            0 @N1@ NOTE First line
            1 CONT second line
            1 CONC  continued
            0 TRLR

            """)
        XCTAssertEqual("First line\nsecond line continued", r.records[0].value)
    }

    @Test func testChangeDateDoesNotOverwriteBirthDate() {
        // Regression for the JS implementation, where CHAN's DATE clobbered BIRT's.
        let g = Fixtures.cousins()
        let marco = g.person("I3")!
        XCTAssertEqual("12 JUN 1850", marco.birth().raw)
        XCTAssertEqual("16 JUN 2007", marco.node.first("CHAN")!.text("DATE"))
    }

    @Test func testRawRecordRoundTrips() {
        let g = Fixtures.cousins()
        let raw = g.person("I3")!.node.toString()
        XCTAssertTrue(raw.jStartsWith("0 @I3@ INDI\n1 NAME Marco /Rossi/\n"), raw)
        XCTAssertTrue(raw.jContains("2 DATE 16 JUN 2007\n3 TIME 17:07:01\n"))
    }

    @Test func testContinuationAfterASubLineStaysThereWhenTheRecordIsRewritten() {
        let text = """
            0 HEAD
            0 @I1@ INDI
            1 NAME Ann /Lee/
            1 NOTE first
            2 SOUR @S1@
            2 CONT second
            1 BIRT
            2 DATE 1900
            0 TRLR

            """
        let g = Genealogy.of(text)
        let p = g.person("I1")!
        XCTAssertEqual("first\nsecond", p.node.first("NOTE")!.value)
        g.updated(p) // marked dirty, so the record is written from its nodes
        XCTAssertEqual(text, g.render())

        // removing the sub-line keeps the continuation with its note
        let note = p.node.first("NOTE")!
        note.remove(note.first("SOUR")!)
        XCTAssertEqual(text.jReplace("2 SOUR @S1@\n", ""), g.render())
    }

    @Test func testTabAfterTagSeparatesTheValue() {
        let g = Genealogy.of("0 HEAD\n0 @I1@ INDI\n1 NAME\tJohn /Smith/\n1 SEX M\n0 TRLR\n")
        XCTAssertEqual("John Smith", g.person("I1")!.name.full())
        XCTAssertTrue(g.warnings().isEmpty, "\(g.warnings())")
        XCTAssertEqual("0 HEAD\n0 @I1@ INDI\n1 NAME\tJohn /Smith/\n1 SEX M\n0 TRLR\n", g.render(), "written back as it was")
    }

    @Test func testMalformedLinesBecomeWarnings() {
        let r = GedcomParser.parse("0 HEAD\nthis is not gedcom\n2 ORPHAN x\n0 TRLR\n")
        XCTAssertEqual(2, r.records.count)
        XCTAssertEqual(1, r.warnings.count, "\(r.warnings)")
    }

    @Test func testDanglingPointersAreReported() {
        let g = Genealogy.of("0 @I1@ INDI\n1 FAMC @F9@\n0 TRLR\n")
        XCTAssertTrue(g.warnings()[0].jContains("@F9@"))
    }
}

@Suite final class StoreTests {
    private func rename(_ g: Genealogy, _ id: String, _ given: String) {
        let p = g.person(id)!
        PersonForm.apply(g, p, try! PersonForm.diff(p, [.GIVEN: given]))
    }

    @Test func testEveryChangeMovesTheRevision() {
        let store = Store(Fixtures.cousins())
        let before = store.revision()
        store.write { g in rename(g, "I9", "Elio") }
        XCTAssertTrue(store.revision() > before)
        let after = store.revision()
        _ = store.read { $0.people().count }
        _ = store.write { $0.people().count }
        XCTAssertEqual(after, store.revision(), "reading changes nothing")
    }

    @Test func testWaitersWakeOnAChange() {
        let store = Store(Fixtures.cousins())
        let rev = store.revision()
        let woke = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var seen: Int64 = 0
        DispatchQueue.global().async {
            seen = store.awaitChange(rev, 20)
            woke.signal()
        }
        Thread.sleep(forTimeInterval: 0.1)
        store.write { g in rename(g, "I9", "Elio") }
        XCTAssertTrue(woke.wait(timeout: .now() + 5) == .success)
        XCTAssertTrue(seen > rev)
        XCTAssertEqual(rev, Store(Fixtures.cousins()).awaitChange(rev, 0.05), "times out unchanged")
    }

    @Test func testOutsideLetsOthersWriteMeanwhile() {
        let store = Store(Fixtures.cousins())
        let editing = DispatchSemaphore(value: 0)
        let other = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            _ = store.write { g -> String in
                store.outside {
                    editing.signal()
                    _ = other.wait(timeout: .now() + 5)
                }
                return g.person("I9")!.name.given
            }
            done.signal()
        }
        XCTAssertEqual(.success, editing.wait(timeout: .now() + 5))
        // the web app gets in while the shell's form is out
        store.write { g in rename(g, "I9", "Elio") }
        other.signal()
        XCTAssertTrue(done.wait(timeout: .now() + 5) == .success)
        XCTAssertEqual("Elio", store.read { $0.person("I9")!.name.given })
    }
}

@Suite final class NavigatorTests {
    private var g: Genealogy!
    private var nav: Navigator!

    init() {
        g = Fixtures.cousins()
        nav = Navigator(FileSystem(g), g.person("I9"))
    }

    @discardableResult
    private func cd(_ path: String) throws -> String {
        nav.cd(try nav.resolve(path))
        return nav.cwd().text()
    }

    private func here() -> String { nav.cwd().location.canonicalPath() }

    @Test func testStartsAtHome() {
        XCTAssertEqual("/people/I9", nav.cwd().text())
    }

    @Test func testWalksRelationsAndBackLogically() throws {
        XCTAssertEqual("/people/I9/father/father", try cd("father/father"))
        XCTAssertEqual("/people/I3", here())
        XCTAssertEqual("/people/I9/father", try cd(".."))
        XCTAssertEqual("/people/I7", here())
    }

    @Test func testRowNumbersFollowLs() throws {
        // rows of Elena: father (Luca), mother (Sofia)
        try cd("2")
        XCTAssertEqual("/people/I8", here())
        // rows of Sofia: father, mother, spouses/I7, children/I9
        try cd("4")
        XCTAssertEqual("/people/I9", here())
        XCTAssertEqual("/people/I9/mother/children/I9", nav.cwd().text())
    }

    @Test func testGroupsAndIds() throws {
        try cd("/people/I1/children/I4")
        XCTAssertEqual("/people/I4", here())
        try cd("@F2@")
        XCTAssertEqual("/families/F2", nav.cwd().text())
        try cd("children/1")
        XCTAssertEqual("/people/I7", here())
        try cd("I1")
        XCTAssertEqual("/people/I1", nav.cwd().text())
    }

    @Test func testNameFragmentsResolveLocallyThenGlobally() throws {
        try cd("sofia")
        XCTAssertEqual("/people/I9/mother", nav.cwd().text())
        try cd("paolo") // Sofia's father, a local row
        XCTAssertEqual("/people/I9/mother/father", nav.cwd().text())
        try cd("jose perez") // not a relative of Paolo: global jump
        XCTAssertEqual("/people/I5", nav.cwd().text())
    }

    @Test func testAmbiguousNamesListCandidates() {
        XCTAssertThrowsError(try nav.resolve("/people/rossi")) { e in
            let m = (e as! Navigator.NotFound).message
            XCTAssertTrue(m.jContains("people match"), m)
            XCTAssertTrue(m.jContains("Giovanni Rossi"))
        }
    }

    @Test func testHomePreviousAndRoot() throws {
        try cd("/families")
        try cd("~/mother")
        XCTAssertEqual("/people/I9/mother", nav.cwd().text())
        try cd("-")
        XCTAssertEqual("/families", nav.cwd().text())
        try cd("/")
        XCTAssertEqual(.root, nav.cwd().location)
        try cd("..")
        XCTAssertEqual("/", nav.cwd().text())
    }

    @Test func testNotFoundIsReported() {
        for p in ["grandmother", "@I999@", "99"] {
            XCTAssertThrowsError(try nav.resolve(p)) { XCTAssertTrue($0 is Navigator.NotFound, p) }
        }
    }
}
