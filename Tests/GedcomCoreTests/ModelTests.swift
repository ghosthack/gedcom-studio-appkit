import Foundation
import Testing
@testable import GedcomCore

@Suite final class ModelTests {
    private let g = Fixtures.cousins()

    private func p(_ key: String) -> Person { g.person(key)! }

    private func keys(_ people: [Person]) -> [String] { people.map { $0.key() } }

    @Test func testParsesDates() {
        for r in rows("""
            12 JUN 1850          | EXACT   | 1850 | 6 | 12 | 1850
            1850                 | EXACT   | 1850 | 0 | 0  | 1850
            ABT 1890             | ABOUT   | 1890 | 0 | 0  | ~1890
            BEF MAR 1900         | BEFORE  | 1900 | 3 | 0  | <1900
            AFT 1700             | AFTER   | 1700 | 0 | 0  | >1700
            BET 1800 AND 1810    | BETWEEN | 1800 | 0 | 0  | ~1800
            FROM 1914 TO 1918    | PERIOD  | 1914 | 0 | 0  | 1914
            @#DJULIAN@ 5 OCT 1582| EXACT   | 1582 | 10| 15 | 1582
            """) {
            let date = GedDate.parse(r[0])
            XCTAssertEqual(r[1], date.qualifier.name, r[0])
            XCTAssertEqual(Int(r[2]), date.year)
            XCTAssertEqual(Int(r[3]), date.month)
            XCTAssertEqual(Int(r[4]), date.day)
            XCTAssertEqual(r[5], date.shortForm())
        }
    }

    @Test func testUnparseableDateIsKeptAsPhrase() {
        let d = GedDate.parse("in the spring")
        XCTAssertFalse(d.hasYear())
        XCTAssertEqual("in the spring", d.raw)
        XCTAssertEqual("?", d.shortForm())
    }

    @Test func testNames() {
        XCTAssertEqual("José", p("I5").name.given)
        XCTAssertEqual("Pérez", p("I5").name.surname)
        XCTAssertEqual("José Pérez", p("I5").name.full())
    }

    @Test func testRelationships() {
        let luca = p("I7")
        XCTAssertEqual("I3", g.father(luca)!.key())
        XCTAssertEqual("I5", g.mother(luca)!.key())
        XCTAssertEqual(["I8"], keys(g.spouses(luca)))
        XCTAssertEqual(["I9"], keys(g.children(luca)))
        XCTAssertEqual(["I4"], keys(g.siblings(p("I3"))))
        XCTAssertTrue(g.siblings(luca).isEmpty)
    }

    @Test func testAncestorsDeduplicatePedigreeCollapse() {
        // Elena's great-grandparents Giovanni and Lucia are reachable via both parents.
        XCTAssertEqual(["I7", "I8", "I3", "I5", "I6", "I4", "I1", "I2"], keys(g.ancestors(p("I9"))))
    }

    @Test func testDescendantsSurviveCycles() {
        let cyclic = Genealogy.of("""
            0 @I1@ INDI
            1 FAMS @F1@
            1 FAMC @F1@
            0 @F1@ FAM
            1 HUSB @I1@
            1 CHIL @I1@
            0 TRLR

            """)
        let me = cyclic.person("I1")!
        XCTAssertTrue(cyclic.descendants(me).isEmpty)
        XCTAssertTrue(cyclic.ancestors(me).isEmpty)
    }

    @Test func testSearchIgnoresCaseAndAccents() {
        XCTAssertTrue(g.nameMatches(p("I5"), "jose perez"))
        XCTAssertTrue(g.nameMatches(p("I5"), "PÉREZ"))
        XCTAssertFalse(g.nameMatches(p("I5"), "jose rossi"))
    }

    @Test func testSharedNotesResolve() {
        XCTAssertEqual("Went to sea\nat fifteen.", g.noteText(p("I3").notes[0]))
    }

    @Test func testFatherAndMotherComeFromTheSameFamily() {
        // F1 names only a mother; F2 names both parents
        let g = Genealogy.of("""
            0 HEAD
            0 @I1@ INDI
            1 NAME Child /A/
            1 FAMC @F1@
            1 FAMC @F2@
            0 @I2@ INDI
            1 NAME Birth Mother /B/
            0 @I3@ INDI
            1 NAME Other Father /C/
            0 @I4@ INDI
            1 NAME Other Mother /D/
            0 @F1@ FAM
            1 WIFE @I2@
            1 CHIL @I1@
            0 @F2@ FAM
            1 HUSB @I3@
            1 WIFE @I4@
            1 CHIL @I1@
            0 TRLR

            """)
        let child = g.person("I1")!
        XCTAssertEqual("I2", g.mother(child)!.id.jReplace("@", ""))
        XCTAssertNil(g.father(child), "not F2's husband")
    }

    @Test func testBirthFamilyIsPreferredOverAdoptive() {
        let g = Genealogy.of("""
            0 HEAD
            0 @I1@ INDI
            1 NAME Child /A/
            1 FAMC @F1@
            2 PEDI adopted
            1 FAMC @F2@
            0 @I2@ INDI
            1 NAME Adoptive Father /B/
            0 @I3@ INDI
            1 NAME Birth Father /C/
            0 @F1@ FAM
            1 HUSB @I2@
            1 CHIL @I1@
            0 @F2@ FAM
            1 HUSB @I3@
            1 CHIL @I1@
            0 TRLR

            """)
        let child = g.person("I1")!
        XCTAssertEqual("Birth Father C", g.father(child)!.name.full())
        XCTAssertEqual(2, g.parents(child).count, "parents/ still lists both")
    }
}

@Suite final class NamesAndRecordsTests {
    private func with(_ lines: String...) -> Genealogy {
        Genealogy.of("0 HEAD\n1 CHAR UTF-8\n" + lines.joined(separator: "\n") + "\n0 TRLR\n")
    }

    @Test func testSearchFoldsLettersWithNoAccentToStrip() {
        let g = with("0 @I1@ INDI", "1 NAME Đorđe Þór Yıldız /Ægirsson Œuvre Straße/")
        for query in ["dorde", "DORĐE", "aegirsson", "Ægir", "oeuvre", "thor", "yildiz", "strasse"] {
            XCTAssertTrue(g.nameMatches(g.person("I1")!, query), query)
        }
    }

    @Test func testNamesWithOddSlashes() {
        for r in rows("""
            José María /García/ /López/ | José María | García | López  | José María García López
            John /Doe                   | John       | Doe    | ''     | John Doe
            John Smith                  | John Smith | ''     | ''     | John Smith
            John /Doe/ Jr.              | John       | Doe    | Jr.    | John Doe Jr.
            """) {
            let name = with("0 @I1@ INDI", "1 NAME " + r[0]).person("I1")!.name
            XCTAssertEqual(r[1], name.given)
            XCTAssertEqual(r[2], name.surname)
            XCTAssertEqual(r[3], name.suffix)
            XCTAssertEqual(r[4], name.full())
        }
    }

    @Test func testAPhraseOrACremationDoesNotHideTheDate() {
        let g = with("0 @I1@ INDI", "1 BIRT", "2 DATE (unknown)", "1 CHR", "2 DATE 3 MAY 1850", "1 CREM", "2 DATE 1920")
        let p = g.person("I1")!
        XCTAssertEqual(1850, p.birth().year)
        XCTAssertEqual(1920, p.death().year)
    }

    @Test func testNewIdsKeepTheFilesZeroPadding() {
        let g = with("0 @I0001@ INDI", "1 NAME A /B/", "0 @I0002@ INDI", "1 NAME C /B/")
        XCTAssertEqual("@I0003@", g.newPerson("D /B/", .UNKNOWN).id)
        let plain = with("0 @I9@ INDI", "1 NAME A /B/")
        XCTAssertEqual("@I10@", plain.newPerson("D /B/", .UNKNOWN).id)
    }

    @Test func testAnselKeepsItsHornLetters() throws {
        // Thơ, and ờ (ơ with a grave: the mark byte comes first)
        let b: [UInt8] = [0x54, 0x68, 0xBC, 0x20, 0xE1, 0xBC, 0x20, 0xAD, 0xAC]
        let text = Ansel.decode(b)
        XCTAssertEqual("Thơ ờ ƯƠ", text)
        XCTAssertEqual(b, try Ansel.encode(text))
    }

    @Test func testALongValueIsNotSplitInsideACharacter() throws {
        let g = with("0 @I1@ INDI", "1 NAME A /B/", "1 OCCU x")
        let occu = g.person("I1")!.node.first("OCCU")!
        let value = "x".jRepeat(199) + "😀" + "y".jRepeat(50) + "é".jRepeat(120)
        occu.setValue(value)
        var sb = ""
        occu.write(&sb, "\n")
        for line in sb.jSplit("\n") {
            let u = Array(line.utf16)
            let sp = line.jIndexOf(" ", from: 2)
            XCTAssertFalse(JChar.isLowSurrogate(u[sp + 1]), line)
            XCTAssertFalse(JChar.isHighSurrogate(u[u.count - 1]), line)
        }
        let bytes = try Charsets.encode(sb, Charsets.Decoded("", "UTF-8", "UTF-8"))
        let back = Genealogy.of("0 HEAD\n0 @I1@ INDI\n" + String(decoding: bytes, as: UTF8.self) + "0 TRLR\n")
        XCTAssertTrue(value.jEquals(back.person("I1")!.node.text("OCCU")))
    }
}

@Suite final class PhotoTests {
    private func with(_ lines: String...) -> Genealogy {
        Genealogy.of("0 HEAD\n1 CHAR UTF-8\n" + lines.joined(separator: "\n") + "\n0 TRLR\n")
    }

    private func photos(_ g: Genealogy, _ id: String) -> [Photo] { g.photos(g.person(id)!) }

    @Test func testOneGroupPhotoServesTwoPeopleEachWithTheirOwnCrop() {
        let g = with(
            "0 @I1@ INDI", "1 NAME Ana /Paz/", "1 OBJE @M1@",
            "2 CROP", "3 TOP 410", "3 LEFT 1220", "3 HEIGHT 300", "3 WIDTH 280",
            "0 @I2@ INDI", "1 NAME Luis /Paz/", "1 OBJE @M1@",
            "2 _CROP", "3 TOP 10", "3 LEFT 20",
            "0 @M1@ OBJE", "1 FILE photos/wedding.jpg", "2 FORM image/jpeg", "2 TITL Wedding, 1952")
        XCTAssertEqual([Photo("photos/wedding.jpg", "Wedding, 1952", Photo.Crop(1220, 410, 280, 300))], photos(g, "I1"))
        XCTAssertEqual(Photo.Crop(20, 10, 0, 0), photos(g, "I2")[0].crop)
    }

    @Test func testTheFirstPhotoIsPreferredUnlessOneIsMarkedPrimary() {
        let g = with(
            "0 @I1@ INDI", "1 OBJE @M1@", "1 OBJE", "2 FILE b.jpg", "2 TITL Inline", "1 OBJE @M3@", "2 _PRIM Y",
            "0 @M1@ OBJE", "1 FILE a.jpg",
            "0 @M3@ OBJE", "1 FILE c.jpg")
        XCTAssertEqual(["c.jpg", "a.jpg", "b.jpg"], photos(g, "I1").map { $0.file })
        XCTAssertEqual("Inline", photos(g, "I1").last!.title)
    }

    @Test func testAPhotoCanSayWhenItWasTaken() {
        let g = with(
            "0 @I1@ INDI", "1 OBJE @M1@", "2 _DATE 1952", "1 OBJE @M2@", "1 OBJE @M3@", "1 OBJE @M4@",
            "0 @M1@ OBJE", "1 FILE a.jpg", "1 DATE 1999",
            "0 @M2@ OBJE", "1 FILE b.jpg", "2 _DATE 12 JUN 1960",
            "0 @M3@ OBJE", "1 FILE c.jpg", "1 _DATE ABT 1970",
            "0 @M4@ OBJE", "1 FILE d.jpg")
        XCTAssertEqual([1952, 1960, 1970, 0], photos(g, "I1").map { $0.date.year })
    }

    @Test func testLinksThatLeadNowhereAreLeftOut() {
        let g = with("0 @I1@ INDI", "1 OBJE @M9@", "1 OBJE @VOID@", "1 OBJE", "2 TITL Teacher",
                     "1 OBJE @M1@", "2 CROP", "3 TOP -5",
                     "0 @M1@ OBJE", "1 FILE a.jpg")
        XCTAssertEqual([Photo("a.jpg", "", nil)], photos(g, "I1"))
    }

    @Test func testFilesAreFoundBesideTheGedcom() throws {
        let dir = tempDir()
        try FileManager.default.createDirectory(atPath: dir + "/photos", withIntermediateDirectories: true)
        writeBytes(dir + "/photos/a b.jpg", [1])
        let ged = dir + "/f.ged"
        writeFile(ged, "0 HEAD\n1 CHAR UTF-8\n0 @I1@ INDI\n0 TRLR\n")
        let g = try Genealogy.load(ged)
        let real = { (p: String) in (p as NSString).resolvingSymlinksInPath }
        let there = real(dir + "/photos/a b.jpg")
        XCTAssertEqual(there, real(g.mediaPath("photos/a b.jpg")!))
        XCTAssertEqual(there, real(g.mediaPath(there)!))
        XCTAssertEqual(there, real(g.mediaPath(URL(fileURLWithPath: there).absoluteString)!))
        XCTAssertNil(g.mediaPath("photos/missing.jpg"))
        XCTAssertNil(g.mediaPath("https://example.com/a.jpg"))
        XCTAssertNil(with("0 @I1@ INDI").mediaPath("photos/a b.jpg"))
    }

    @Test func testARecordsSeveralFilesAreOnePicture() {
        let g = with(
            "0 @I1@ INDI", "1 OBJE @M1@", "2 CROP", "3 TOP 5", "3 LEFT 6", "1 OBJE @M2@", "1 OBJE @M3@",
            "0 @M1@ OBJE", "1 FILE a.tif", "2 FORM image/tiff", "1 FILE a.jpg", "2 FORM image/jpeg",
            "0 @M2@ OBJE", "1 FILE speech.mp3", "2 FORM audio/mpeg", "1 FILE portrait.png",
            "0 @M3@ OBJE", "1 FILE letter.pdf", "1 FILE letter.txt")
        let photos = photos(g, "I1")
        XCTAssertEqual(["a.tif", "portrait.png", "letter.pdf"], photos.map { $0.file })
        XCTAssertEqual(Photo.Crop(6, 5, 0, 0), photos[0].crop)
    }

    @Test func testARecordCanBeMarkedPrimaryUnlessTheLinkSaysNo() {
        let g = with(
            "0 @I1@ INDI", "1 OBJE @M1@", "1 OBJE @M2@", "1 OBJE @M3@", "2 _PRIM N",
            "0 @M1@ OBJE", "1 FILE a.jpg",
            "0 @M2@ OBJE", "1 FILE b.jpg", "1 _PRIM Y",
            "0 @M3@ OBJE", "1 FILE c.jpg", "1 _PRIM Y")
        XCTAssertEqual(["b.jpg", "a.jpg", "c.jpg"], photos(g, "I1").map { $0.file })
    }
}
