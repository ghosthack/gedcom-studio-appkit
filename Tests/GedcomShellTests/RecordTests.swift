import Foundation
import Testing
@testable import GedcomCore
@testable import GedcomShell

/// GEDCOM 7 specifics on `gedcom7.ged`: Ada Lovelace (I1), daughter of
/// George Byron (I2) in F1, whose wife is `@VOID@`; mother of Byron King
/// (I3) in F2, whose husband is `@VOID@`. Shared notes are `SNOTE` records.
@Suite final class Gedcom7Tests {
    let dir = tempDir()
    let out = OutputBuffer()
    let file: String
    let g: Genealogy
    let shell: Shell

    init() throws {
        file = dir + "/gedcom7.ged"
        writeBytes(file, Fixtures.bytes("gedcom7.ged"))
        g = try Genealogy.load(file)
        shell = makeShell(g, "I1", out, OutputBuffer())
    }

    private func run(_ line: String) -> String {
        out.reset()
        shell.execute(line)
        return out.string()
    }

    @Test func testVersionIsReadFromTheHeader() {
        XCTAssertEqual("7.0", g.gedcomVersion())
        XCTAssertTrue(g.isGedcom7())
        XCTAssertTrue(run("show /").jContains("GEDCOM          7.0\n"))
        XCTAssertFalse(Fixtures.cousins().isGedcom7())
    }

    @Test func testSharedNotesAreResolvedOnPeopleFamiliesAndEvents() {
        let person = run("show @I1@")
        XCTAssertTrue(person.jContains("Notes\n  Mathematician and writer,\n  known for her notes on the Analytical Engine.\n"), person)
        XCTAssertTrue(person.jContains("Born            10 DEC 1815, London, England\n                Born in Piccadilly.\n"), person)
        XCTAssertTrue(run("show @F2@").jContains("Notes\n  Mathematician and writer,"))
    }

    @Test func testExternalIdsAreShownWithTheirType() {
        let person = run("show @I1@")
        XCTAssertTrue(person.jContains("External ids    12345  (http://example.com/people)\n                Q7259\n"), person)
        XCTAssertTrue(run("show @F2@").jContains("External ids    F-77\n"))
    }

    @Test func testVoidPointersAreNoLinkAndNoWarning() {
        XCTAssertEqual([], g.warnings(), "neither SNOTE records nor @VOID@ count as broken links")
        XCTAssertNil(g.family("F1")!.wife)
        XCTAssertNil(g.family("F2")!.husband)
        let byron = g.person("I3")!
        XCTAssertEqual(["@F2@"], byron.childOf)
        XCTAssertEqual("I1", g.mother(byron)!.key())
        XCTAssertNil(g.father(byron))
        XCTAssertEqual([], g.spouses(g.person("I1")!))
    }

    @Test func testLinkingFillsAVoidSlot() throws {
        let husband = g.newPerson("William /King/", .MALE)
        try Links.setPartner(g, g.family("F2")!, .HUSB, husband)
        XCTAssertEqual(husband.id, g.family("F2")!.husband)
        try g.save(file)
        let text = readFile(file)
        XCTAssertTrue(text.jContains("0 @F2@ FAM\n1 HUSB " + husband.id + "\n1 WIFE @I1@\n"), text)
        XCTAssertFalse(text.jContains("1 HUSB @VOID@"), text)
    }

    @Test func testUntouchedFileSavesByteForByte() throws {
        let copy = dir + "/copy.ged"
        try g.save(copy)
        XCTAssertEqual(readBytes(file), readBytes(copy))
    }

    @Test func testLongEditedValuesAreNotSplitWithConc() throws {
        let ada = g.person("I1")!
        let place = "x".jRepeat(450)
        ada.node.first("BIRT")!.first("PLAC")!.setValue(place)
        ada.node.insert(0, "NOTE", "y".jRepeat(300) + "\nsecond line")
        g.updated(ada)
        try g.save(file)
        let text = readFile(file)
        XCTAssertFalse(text.jContains("CONC"), text)
        XCTAssertTrue(text.jContains("\n2 PLAC " + place + "\n"), text)
        XCTAssertTrue(text.jContains("\n1 NOTE " + "y".jRepeat(300) + "\n2 CONT second line\n"), text)
        XCTAssertEqual(place, try Genealogy.load(file).person("I1")!.event("BIRT")!.place)
    }
}

@Suite final class OtherNamesTests {
    private static let GED = """
        0 HEAD
        0 @I1@ INDI
        1 NAME María José /Gómez/
        2 NICK Pepa
        1 NAME Maria Jose /Gomez/
        2 TYPE aka
        1 NAME María José /Gómez de Ruiz/
        2 TYPE married
        1 NAME Mariquita /Gómez/
        2 TYPE aka
        2 NICK Mari
        1 SEX F
        0 @I2@ INDI
        1 NAME Juan /Ruiz/
        1 SEX M
        0 @I3@ INDI
        1 NAME Ana /Sol/
        1 NAME Anita /Luz/
        2 TYPE OTHER
        3 PHRASE stage name
        1 NAME Nita /Sol/
        2 TYPE OTHER
        0 TRLR

        """

    let out = OutputBuffer()
    let err = OutputBuffer()
    let shell: Shell

    init() {
        let g = Genealogy.of(OtherNamesTests.GED)
        shell = makeShell(g, "@I1@", out, err)
    }

    private func run(_ line: String) -> String {
        out.reset()
        err.reset()
        shell.execute(line)
        return out.string()
    }

    @Test func testShowListsNicknamesAndOtherNames() {
        let s = run("show")
        XCTAssertTrue(s.jContains("Nicknames       Pepa, Mari"), s)
        XCTAssertTrue(s.jContains("Also known as   María José Gómez de Ruiz  (married)\n                Mariquita Gómez\n"), s)
    }

    @Test func testShowSkipsSpellingsThatOnlyDropAccents() {
        XCTAssertFalse(run("show").jContains("Maria Jose Gomez\n"))
    }

    @Test func testShowWithoutOtherNamesAddsNothing() {
        let s = run("show @I2@")
        XCTAssertFalse(s.jContains("Also known as"), s)
        XCTAssertFalse(s.jContains("Nickname"), s)
    }

    @Test func testFindMatchesOtherNamesAndNicknames() {
        XCTAssertTrue(run("find ruiz").jContains("María José Gómez"))
        XCTAssertTrue(run("find pepa").jContains("María José Gómez"))
        XCTAssertTrue(run("find mariquita").jContains("María José Gómez"))
    }

    @Test func testFindSaysWhichOtherNameMatched() {
        let s = run("find ruiz")
        XCTAssertTrue(s.jContains("NAME              MATCHED"), s)
        XCTAssertTrue(s.jContains("María José Gómez  María José Gómez de Ruiz"), s)
        XCTAssertTrue(s.jMatches("(?s).*Juan Ruiz +M.*"), "a main-name match has nothing to explain: " + s)
        XCTAssertTrue(run("find pepa").jContains("María José Gómez  Pepa"))
        XCTAssertTrue(run("find mari gomez").jContains("María José Gómez  F"), "the main name holds both words")
        XCTAssertFalse(run("find juan").jContains("MATCHED"), "no column when every match is by main name")
    }

    @Test func testAmbiguousNameSaysWhichOtherNameMatched() {
        _ = run("cd /; cd ruiz")
        let e = err.string()
        XCTAssertTrue(e.jContains("I1    María José Gómez  (matched María José Gómez de Ruiz)"), e)
        XCTAssertTrue(e.jContains("I2    Juan Ruiz\n"), e)
    }

    @Test func testCompletionSaysWhichOtherNameMatched() {
        let c = shell.completer().complete("cd ruiz", 7).candidates
        XCTAssertTrue(c.contains { $0.note.jContains("María José Gómez  (matched María José Gómez de Ruiz)") }, "\(c)")
        XCTAssertTrue(c.contains { $0.note.jEndsWith("Juan Ruiz") }, "\(c)")
    }

    @Test func testATypeExplainedInWordsShowsThoseWords() {
        let s = run("show @I3@")
        XCTAssertTrue(s.jContains("Also known as   Anita Luz  (stage name)\n                Nita Sol\n"), s)
    }
}

/// Notes, sources and media as directories: `/sources/S1` and who uses it.
@Suite final class RecordsTests {
    static let GED = """
        0 HEAD
        1 GEDC
        2 VERS 5.5.1
        0 @I1@ INDI
        1 NAME Ana /Paz/
        1 BIRT
        2 DATE 1900
        2 SOUR @S1@
        3 PAGE p. 12
        1 OBJE @M1@
        1 NOTE @N1@
        1 FAMS @F1@
        0 @I2@ INDI
        1 NAME Luis /Paz/
        1 SOUR @S2@
        1 FAMS @F1@
        0 @F1@ FAM
        1 HUSB @I2@
        1 WIFE @I1@
        1 MARR
        2 SOUR @S1@
        0 @S1@ SOUR
        1 TITL Parish register of San Juan, 1880-1920
        1 AUTH Parroquia de San Juan
        1 REPO @R1@
        2 CALN 12/4
        1 OBJE @M2@
        1 NOTE Microfilmed in 1975.
        0 @S2@ SOUR
        1 ABBR Census 1910
        0 @S1@ SOUR
        1 TITL Second source with a taken id
        0 @M1@ OBJE
        1 FILE photos/wedding.jpg
        2 FORM jpeg
        2 TITL Wedding, 1925
        0 @M2@ OBJE
        1 FILE https://example.org/page.png
        0 @N1@ NOTE Ana kept the family Bible.
        1 CONT It burned in 1950.
        0 @N1@ NOTE A second note with a taken id
        0 @R1@ REPO
        1 NAME Archivo Diocesano
        0 @R1@ REPO
        1 NAME Another archive
        0 @X1@ INDI
        1 NAME Eva /Sol/
        0 @X1@ FAM
        1 HUSB @X1@
        0 TRLR

        """

    let out = OutputBuffer()
    let err = OutputBuffer()
    let g = Genealogy.of(GED)
    lazy var shell = makeShell(g, "I1", out, err)

    private func run(_ line: String) -> String {
        out.reset()
        err.reset()
        shell.execute(line)
        return out.string() + err.string()
    }

    @Test func testEachKindIsADirectoryWithWhatUsesEachRecord() {
        XCTAssertTrue(run("ls /").jContains("4  notes/              2\n5  sources/            3\n6  media/              2\n"), out.string())
        XCTAssertEqual("""
            #  ID  TITLE                                   USED BY
            1  S1  Parish register of San Juan, 1880-1920        2
            2  S2  Census 1910                                   1
            3  S3  Second source with a taken id                 0

            """, run("ls /sources"))
        let users = run("ls /sources/S1")
        XCTAssertTrue(users.jContains("1  I1    person         Ana Paz"), users)
        XCTAssertTrue(users.jContains("2  F1    family         Luis Paz & Ana Paz"), users)
        XCTAssertTrue(run("ls /media/M2").jContains("1  S1  source  Parish register"), out.string())
        XCTAssertEqual("/people/I1\n", run("cd S1; cd 1; pwd -P"))
    }

    @Test func testShowGivesASourcesFieldsAndWhoCitesIt() {
        let s = run("show @S1@")
        XCTAssertTrue(s.jStartsWith("Parish register of San Juan, 1880-1920  S1\n"), s)
        XCTAssertTrue(s.jContains("Author          Parroquia de San Juan\n"), s)
        XCTAssertTrue(s.jContains("Repository      R1 Archivo Diocesano\n  Call number   12/4\n"), s)
        XCTAssertTrue(s.jContains("Media           M2 https://example.org/page.png\n"), s)
        XCTAssertTrue(s.jContains("Notes\n  Microfilmed in 1975.\n"), s)
        XCTAssertTrue(s.jContains("Used by\n  person        I1     Ana Paz (b. 1900)\n  family        F1     Luis Paz & Ana Paz\n"), s)
        XCTAssertFalse(s.jContains("Title "), "the title is the heading: " + s)
    }

    @Test func testShowGivesANotesTextAndAPicturesFile() {
        XCTAssertEqual("""
            Note  N1
            ────────────────────
            Ana kept the family Bible.
            It burned in 1950.

            Used by
              person        I1     Ana Paz (b. 1900)

            """, run("show /notes/N1"))
        let m1 = run("show M1")
        XCTAssertTrue(m1.jContains("File            photos/wedding.jpg  (jpeg)\n                Wedding, 1925  (not found)\n"), m1)
        XCTAssertFalse(run("show M2").jContains("not found"), "a web address isn't looked for on disk")
        XCTAssertEqual("0 @S2@ SOUR\n1 ABBR Census 1910\n", run("show -r S2"))
    }

    @Test func testARepeatedRecordIdIsReadUnderTheNextFreeOne() {
        XCTAssertEqual([
            "duplicate id @R1@: the record at line 44 is ignored (the first is at line 42)",
            "duplicate id @S1@: the record at line 31 is read as @S3@ (the first is at line 22)",
            "duplicate id @N1@: the record at line 41 is read as @N2@ (the first is at line 39)"], g.warnings())
        XCTAssertTrue(run("show S3").jContains("Used by\n  nobody\n"), "pointers to @S1@ mean the first")
        XCTAssertEqual(RecordsTests.GED, g.render(), "the file is not changed by reading it")
    }

    @Test func testAPersonAndAFamilyMayShareAnId() {
        XCTAssertEqual("Eva Sol", g.person("X1")!.name.full())
        XCTAssertEqual("@X1@", g.family("X1")!.husband)
        XCTAssertTrue(run("ls /families").jContains("X1"), out.string())
    }

    @Test func testSummaryCountsThemAndTheyCanBeSortedAndCompleted() {
        let s = run("show /")
        XCTAssertTrue(s.jContains("Notes           2\nSources         3\nMedia           2\n"), s)
        XCTAssertTrue(run("ls -s title /media").jMatches("(?s).*2  M2.*1  M1.*"), out.string())
        let c = shell.completer().complete("cd S1", 5).candidates
        XCTAssertTrue(c.contains { $0.text == "S1" && $0.note.jContains("Parish register") }, "\(c)")
        XCTAssertTrue(run("edit /sources/S1").jContains("only people and families can be edited"), out.string())
    }
}

/// Hostile input, odd files and refused commands: the session survives,
/// nothing half-done is left behind, and saving changes only what was edited.
@Suite final class RobustnessTests: ShellHarness {
    let dir = tempDir()

    private func cousins() { load(Fixtures.cousins(), "I9") }

    private func file(_ name: String, _ b: [UInt8]) -> String {
        let p = dir + "/" + name
        writeBytes(p, b)
        return p
    }

    // ---- the session survives ------------------------------------------------

    @Test func testAbsurdRowNumbersAreErrorsNotCrashes() {
        cousins()
        XCTAssertTrue(run("cd 99999999999").jContains("no row 99999999999"), out.string())
        XCTAssertTrue(run("pwd").jContains("/people/I9"), "still running, still where we were")
    }

    // ---- editing --------------------------------------------------------------

    @Test func testADeathDateTypedIntoTheFormImpliesDeceased() {
        // the form lists `deceased: no` for the living; leaving it alone is not a veto
        load(Fixtures.cousins(), "I9", editor: Editor { f in
            writeFile(f, readFile(f).jReplace("death.date:", "death.date:   1920"))
            return true
        })
        let said = run("edit @I2@")
        XCTAssertTrue(said.jContains("death.date"), said)
        let lucia = g.person("I2")!
        XCTAssertTrue(lucia.isDeceased())
        XCTAssertEqual(1920, lucia.death().year)
    }

    @Test func testADivorceDateTypedIntoTheFormImpliesDivorced() {
        load(Fixtures.cousins(), "I9", editor: Editor { f in
            writeFile(f, readFile(f).jReplace("divorce.date:", "divorce.date:    1870"))
            return true
        })
        run("edit @F1@")
        XCTAssertNotNil(g.family("F1")!.event("DIV"), out.string())
    }

    @Test func testFlippingDeceasedToNoInTheFormStillNeedsTheDateCleared() {
        var runs = 0
        load(Fixtures.cousins(), "I9", editor: Editor { f in
            runs += 1
            if runs > 1 { return false } // the form reopens with the error: give up
            writeFile(f, readFile(f).jReplaceAll("(?m)^(deceased:\\s+)yes$", "$1no"))
            return true
        })
        XCTAssertTrue(run("edit @I1@").jContains("deceased is 'no'"), out.string())
        XCTAssertTrue(g.person("I1")!.isDeceased())
    }

    @Test func testChangingAPartnersSexPointsOutTheFamilySlot() {
        cousins()
        XCTAssertTrue(run("edit @I1@ sex=F").jContains("still recorded as the husband in F1"), out.string())
    }

    @Test func testRefusedLinksLeaveNothingBehind() {
        cousins()
        run("add person \"Solo Test\"")
        let solo = g.people().last!.key()
        let families = g.families().count
        for where_ in ["children", "spouses", "father", "mother", "parents"] {
            run("cd /people/" + solo + "; link . " + where_)
            XCTAssertEqual(families, g.families().count, "link . " + where_ + ": " + out.string())
            XCTAssertTrue(g.person(solo)!.spouseIn.isEmpty, where_)
            XCTAssertTrue(g.person(solo)!.childOf.isEmpty, where_)
        }
    }

    @Test func testNobodyBecomesTheirOwnAncestor() {
        cousins()
        // Elena (I9) is a great-granddaughter of Giovanni (I1)
        XCTAssertTrue(run("link I1 children").jContains("is an ancestor of"), out.string())
        XCTAssertTrue(run("cd /people/I1; link I9 mother").jContains("is an ancestor of"), out.string())
        XCTAssertTrue(run("link I1 /families/F4/children").jContains("is an ancestor of"), out.string())
        XCTAssertFalse(g.isDirty(), "all three were refused before anything changed")
    }

    // ---- dates ----------------------------------------------------------------

    @Test func testDatesFilesContainButGedcomForbidsKeepTheirYear() {
        XCTAssertEqual(1900, GedDate.parse("3 MARCH 1900").year)
        XCTAssertEqual(3, GedDate.parse("3 MARCH 1900").month)
        XCTAssertEqual(3, GedDate.parse("3 MARCH 1900").day)
        XCTAssertEqual(1850, GedDate.parse("12/06/1850").year)
        XCTAssertEqual(1850, GedDate.parse("12.06.1850").year)
        XCTAssertEqual(0, GedDate.parse("12/06/1850").month, "day/month order is anyone's guess")
        let us = GedDate.parse("June 12, 1850")
        XCTAssertEqual([1850, 6, 12], [us.year, us.month, us.day])
        let iso = GedDate.parse("1850-06-12")
        XCTAssertEqual([1850, 6, 12], [iso.year, iso.month, iso.day])
        XCTAssertFalse(GedDate.parse("12 JUN").hasYear(), "a day is not a year")
        XCTAssertEqual(6, GedDate.parse("12 JUN").month)
        XCTAssertEqual(1850, GedDate.parse("ABT 1850").year)
        XCTAssertEqual(1800, GedDate.parse("BET 1800 AND 1810").year)
        XCTAssertEqual(1914, GedDate.parse("FROM 1914 TO 1918").year)
        XCTAssertEqual(12, GedDate.parse("12 JUN 1850").day)
        XCTAssertEqual(1751, GedDate.parse("11 FEB 1750/51").year, "Old Style: the later year")
        XCTAssertEqual(.JULIAN, GedDate.parse("@#DJULIAN@ 4 OCT 1582").calendar)
    }

    @Test func testLeapDayNeedsAYearThatCanHaveOne() {
        XCTAssertThrowsError(try GedDate.normalize("29 feb 1901"))
        XCTAssertEqual("29 FEB 1904", try GedDate.normalize("29 feb 1904"))
        XCTAssertThrowsError(try GedDate.normalize("29 feb 1900"), "not in the Gregorian calendar")
    }

    @Test func testAnUndatedBirthDoesNotHideADatedChristening() {
        let p = Genealogy.of("0 @I1@ INDI\n1 BIRT\n2 PLAC Roma\n1 CHR\n2 DATE 4 MAY 1801\n1 DEAT Y\n1 BURI\n2 DATE 1870\n0 TRLR\n").person("I1")!
        XCTAssertEqual(1801, p.birth().year)
        XCTAssertEqual(1870, p.death().year)
    }

    // ---- saving ---------------------------------------------------------------

    @Test func testMixedLineEndingsAndStrayLinesInsideARecordSurviveAnEdit() throws {
        let before = "0 HEAD\r\n1 CHAR UTF-8\r\n0 @I1@ INDI\r\n1 NAME Ana /Ruiz/\nthis is a stray line\r\n1 SEX F\r\n"
            + "1 BIRT\r\n2 DATE 1900\r\n0 @I2@ INDI\r\n1 NAME Bo /Ruiz/\n1 SEX M\r\n0 TRLR\r\n"
        let f = file("mixed.ged", Array(before.utf8))
        load(try Genealogy.load(f), "I1")
        XCTAssertTrue(before.jEquals(g.render()), "unedited, the file reads back as it is")
        run("edit @I1@ born=1901; save")
        XCTAssertEqual(Array(before.jReplace("2 DATE 1900", "2 DATE 1901").utf8), readBytes(f), out.string())
    }

    @Test func testAStrayLineOutlivesTheLineItFollowed() {
        load(Genealogy.of("0 @I1@ INDI\n1 NAME A /B/\n1 DEAT\n2 DATE 1900\nscribble\n1 NOTE x\n0 TRLR\n"), "I1")
        run("edit deceased=no death.date=")
        XCTAssertEqual("0 @I1@ INDI\n1 NAME A /B/\nscribble\n1 NOTE x\n0 TRLR\n", g.render())
    }

    @Test func testBytesWindows1252LeavesUndefinedAreWrittenBackAsTheyWere() throws {
        let before = bytes("0 HEAD\n1 CHAR ANSI\n0 @I1@ INDI\n1 NAME Jos", 0xE9, " /Ruiz/\n1 NOTE odd ", 0x81, " byte\n0 @I2@ INDI\n1 NAME Bo /Ruiz/\n0 TRLR\n")
        let f = file("cp1252.ged", before)
        load(try Genealogy.load(f), "I1")
        XCTAssertTrue(run("edit @I2@ sex=M; save").jContains("saved"), out.string())
        let expected = bytes("0 HEAD\n1 CHAR ANSI\n0 @I1@ INDI\n1 NAME Jos", 0xE9, " /Ruiz/\n1 NOTE odd ", 0x81, " byte\n0 @I2@ INDI\n1 NAME Bo /Ruiz/\n1 SEX M\n0 TRLR\n")
        XCTAssertEqual(expected, readBytes(f))
    }

    @Test func testSaveRefusesToOverwriteAnotherProgramsChanges() throws {
        let f = file("shared.ged", Array(Fixtures.COUSINS.utf8))
        load(try Genealogy.load(f), "I9")
        run("edit sex=U")
        let theirs = Fixtures.COUSINS.jReplace("Sailor", "Captain")
        writeFile(f, theirs)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: f)

        XCTAssertTrue(run("save").jContains("changed by another program"), out.string())
        XCTAssertEqual(theirs, readFile(f))
        XCTAssertTrue(g.isDirty())
        XCTAssertTrue(run("save " + dir + "/mine.ged").jContains("saved"), "a copy is always allowed")
        XCTAssertTrue(run("save -f").jContains("saved"), out.string())
        XCTAssertFalse(g.isDirty())
        run("edit sex=F")
        XCTAssertTrue(run("save").jContains("saved"), "our own save is the new baseline")
    }
}
