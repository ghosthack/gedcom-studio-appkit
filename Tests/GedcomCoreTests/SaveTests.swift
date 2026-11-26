import Foundation
import Testing
@testable import GedcomCore

@Suite final class SaveTests {
    private var dir: String!

    init() { dir = tempDir() }
    deinit { try? FileManager.default.removeItem(atPath: dir) }

    private static let SAMPLES = ["bonaparteFamily.ged", "bourbonRoyalty.ged", "danishRoyalty.ged", "genealogyJohnDoe.ged",
                                  "habsburgRoyalty.ged", "mediciFamily.ged", "romanovRoyalty.ged", "test_divorce.ged",
                                  "windsorRoyalty.ged", "gedcom7.ged"]

    private func copy(_ sample: String) -> String {
        let target = dir + "/" + sample
        writeBytes(target, Fixtures.bytes(sample))
        return target
    }

    private func write(_ name: String, _ b: [UInt8]) -> String {
        let p = dir + "/" + name
        writeBytes(p, b)
        return p
    }

    /// Edits person `id` through the same path the `edit` command uses.
    private func edit(_ g: Genealogy, _ id: String, _ values: LinkedMap<PersonForm.Field, String>) throws {
        let p = g.person(id)!
        PersonForm.apply(g, p, try PersonForm.diff(p, values))
    }

    @Test func testUnchangedFilesRoundTripByteForByte() throws {
        for sample in SaveTests.SAMPLES {
            let original = copy(sample)
            let before = readBytes(original)
            let g = try Genealogy.load(original)
            let out = dir + "/out-" + sample
            try g.save(out)
            XCTAssertEqual(before, readBytes(out), sample)
        }
    }

    @Test func testEditChangesOnlyTheEditedLines() throws {
        let file = copy("romanovRoyalty.ged")
        let before = readFile(file).jLines()
        let g = try Genealogy.load(file)
        try edit(g, "I1", [.BIRTH_PLACE: "Pushkin, Russia"])
        XCTAssertTrue(g.isDirty())
        try g.save(file)
        XCTAssertFalse(g.isDirty())

        let after = readFile(file).jLines()
        XCTAssertEqual(before.count, after.count)
        var changed: [String] = []
        for i in 0..<before.count where !before[i].jEquals(after[i]) { changed.append(after[i]) }
        // the PLAC line, plus the record's CHAN DATE and TIME
        XCTAssertEqual(3, changed.count, "\(changed)")
        XCTAssertEqual("2 PLAC Pushkin, Russia", changed[0])
        XCTAssertEqual("Pushkin, Russia", try Genealogy.load(file).person("I1")!.event("BIRT")!.place)
    }

    @Test func testLaterSavesKeepEarlierEdits() throws {
        let file = copy("test_divorce.ged")
        let g = try Genealogy.load(file)
        try edit(g, "I1", [.BIRTH_DATE: "1901"])
        try g.save(file)
        try edit(g, "I2", [.BIRTH_DATE: "1902"])
        try g.save(file)
        let text = readFile(file)
        XCTAssertTrue(text.jContains("2 DATE 1901"), "the first save's edit survives the second save")
        XCTAssertTrue(text.jContains("2 DATE 1902"))
        XCTAssertTrue(text.jEquals(try Genealogy.load(file).render()), "and the file reloads as written")
    }

    @Test func testWindows1252UndefinedBytesSurviveASave() throws {
        // 0x81 has no character in windows-1252; it used to make every save fail
        let file = write("cp1252.ged", bytes("0 HEAD\n1 CHAR ANSI\n0 @I1@ INDI\n1 NAME A", 0x81, "b /X/\n",
                                             "0 @I2@ INDI\n1 NAME Ren", 0xE9, " /Y/\n0 TRLR\n"))
        let g = try Genealogy.load(file)
        XCTAssertEqual("windows-1252", g.encoding().detected)
        try edit(g, "I2", [.BIRTH_PLACE: "Lyon"])
        try g.save(file)
        XCTAssertEqual(bytes("0 HEAD\n1 CHAR ANSI\n0 @I1@ INDI\n1 NAME A", 0x81, "b /X/\n",
                             "0 @I2@ INDI\n1 NAME Ren", 0xE9, " /Y/\n1 BIRT\n2 PLAC Lyon\n0 TRLR\n"), readBytes(file))
    }

    @Test func testMixedLineEndingsAreKeptOutsideEditedLines() throws {
        let original = "0 HEAD\r\n1 CHAR UTF-8\n0 @I1@ INDI\n1 NAME A /X/\r\n" + "0 @I2@ INDI\r\n1 NAME B /Y/\r\n0 TRLR\r\n"
        let file = write("mixed.ged", Array(original.utf8))
        let g = try Genealogy.load(file)
        try g.save(dir + "/copy.ged")
        XCTAssertEqual(Array(original.utf8), readBytes(dir + "/copy.ged"), "untouched: identical")

        try edit(g, "I2", [.BIRTH_PLACE: "Roma"])
        try g.save(file)
        // I1 keeps its mix; the edited record is written with the commonest ending (\r\n)
        XCTAssertEqual(Array(("0 HEAD\r\n1 CHAR UTF-8\n0 @I1@ INDI\n1 NAME A /X/\r\n"
            + "0 @I2@ INDI\r\n1 NAME B /Y/\r\n1 BIRT\r\n2 PLAC Roma\r\n0 TRLR\r\n").utf8), readBytes(file))
    }

    @Test func testAnselFileStaysAnsel() throws {
        let file = write("ansel.ged", bytes("0 HEAD\r\n1 CHAR ANSEL\r\n0 @I1@ INDI\r\n1 NAME Jos", 0xE2, "e /Mu", 0xE4, "noz/\r\n0 TRLR\r\n"))
        let g = try Genealogy.load(file)
        XCTAssertEqual("ANSEL", g.encoding().detected)
        try edit(g, "I1", [.BIRTH_PLACE: "Málaga, España"])
        try g.save(file)
        XCTAssertEqual(bytes("0 HEAD\r\n1 CHAR ANSEL\r\n0 @I1@ INDI\r\n1 NAME Jos", 0xE2, "e /Mu", 0xE4, "noz/\r\n",
                             "1 BIRT\r\n2 PLAC M", 0xE2, "alaga, Espa", 0xE4, "na\r\n0 TRLR\r\n"), readBytes(file))
    }

    @Test func testLatin1FileStaysLatin1() throws {
        let file = write("latin.ged", bytes("0 HEAD\n1 CHAR ANSEL\n0 @I1@ INDI\n1 NAME Jos", 0xE9, " /G", 0xF3, "mez/\n0 TRLR\n"))
        let g = try Genealogy.load(file)
        try edit(g, "I1", [.GIVEN: "José María"])
        try g.save(file)
        XCTAssertEqual(bytes("0 HEAD\n1 CHAR ANSEL\n0 @I1@ INDI\n1 NAME Jos", 0xE9, " Mar", 0xED, "a /G", 0xF3, "mez/\n0 TRLR\n"),
                       readBytes(file))
    }

    @Test func testUnencodableCharacterIsRefusedAndNothingIsWritten() throws {
        let original = bytes("0 HEAD\n1 CHAR ANSEL\n0 @I1@ INDI\n1 NAME Jos", 0xE9, "\n0 TRLR\n")
        let file = write("latin.ged", original)
        let g = try Genealogy.load(file)
        try edit(g, "I1", [.SURNAME: "Wąsowicz-李"])
        XCTAssertThrowsError(try g.save(file)) { XCTAssertTrue($0 is Charsets.UnmappableException) }
        XCTAssertEqual(original, readBytes(file))
        XCTAssertTrue(g.isDirty())
    }

    @Test func testBomCrlfMissingFinalNewlineAndJunkLinesSurvive() throws {
        let text = "0 HEAD\r\n1 CHAR UTF-8\r\n0 @I1@ INDI\r\n1 NAME Zoë /Smith/\r\n\r\nstray junk\r\n0 TRLR"
        let file = write("bom.ged", [0xEF, 0xBB, 0xBF] + Array(text.utf8))
        let g = try Genealogy.load(file)
        try edit(g, "I1", [.SEX: "F"])
        try g.save(file)
        let expected = "0 HEAD\r\n1 CHAR UTF-8\r\n0 @I1@ INDI\r\n1 NAME Zoë /Smith/\r\n1 SEX F\r\n\r\nstray junk\r\n0 TRLR"
        XCTAssertEqual([0xEF, 0xBB, 0xBF] + Array(expected.utf8), readBytes(file))
    }

    @Test func testSaveKeepsPermissionsAndCopiesDontClearDirty() throws {
        let file = copy("test_divorce.ged")
        chmod(file, 0o644)
        let g = try Genealogy.load(file)
        try edit(g, g.people()[0].key(), [.SEX: "U"])
        try g.save(dir + "/copy.ged")
        XCTAssertTrue(g.isDirty(), "a copy elsewhere doesn't save the original")
        try g.save(file)
        XCTAssertFalse(g.isDirty())
        var st = stat()
        stat(file, &st)
        XCTAssertEqual(0o644, Int(st.st_mode & 0o777))
    }

    @Test func testLongValuesAreSplitWithConc() throws {
        let g = Genealogy.of("0 @I1@ INDI\n1 NAME A /B/\n0 TRLR\n")
        try edit(g, "I1", [.BIRTH_PLACE: "x".jRepeat(450)])
        let text = g.render()
        XCTAssertTrue(text.jContains("\n3 CONC "), text)
        XCTAssertEqual("x".jRepeat(450), Genealogy.of(text).person("I1")!.event("BIRT")!.place)
    }
}
