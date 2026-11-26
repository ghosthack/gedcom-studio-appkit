import Foundation
import Testing
@testable import GedcomCore

@Suite final class PersonFormTests {
    typealias Field = PersonForm.Field

    private static let GED = """
        0 @I1@ INDI
        1 NAME Marco /Rossi/
        2 GIVN Marco
        2 SURN Rossi
        1 SEX M
        1 BIRT
        2 DATE 12 JUN 1850
        2 PLAC Genova
        1 FAMS @F1@
        1 CHAN
        2 DATE 1 JAN 2000
        3 TIME 10:00:00
        0 @I2@ INDI
        1 NAME Anna
        1 FAMC @F1@
        0 @I3@ INDI
        1 NAME Old /Man/
        1 DEAT
        2 DATE 1900
        2 SOUR @S1@
        0 TRLR

        """

    private let g = Genealogy.of(GED)

    private func p(_ id: String) -> Person { g.person(id)! }

    @discardableResult
    private func edit(_ id: String, _ values: LinkedMap<Field, String>) throws -> Person {
        PersonForm.apply(g, p(id), try PersonForm.diff(p(id), values))
    }

    private func raw(_ id: String) -> String { p(id).node.toString() }

    @Test func testNormalizesDates() throws {
        for r in rows("""
            12 jun 1850          | 12 JUN 1850
            12 June 1850         | 12 JUN 1850
            1850-06-12           | 12 JUN 1850
            1850-06              | JUN 1850
            sept 1850            | SEP 1850
            circa 1850           | ABT 1850
            c. 1850              | ABT 1850
            before 3 mar 1900    | BEF 3 MAR 1900
            between 1800 and 1810| BET 1800 AND 1810
            from 1914 to 1918    | FROM 1914 TO 1918
            1750/51              | 1750/51
            500 BC               | 500 B.C.
            (in the spring)      | (in the spring)
            @#DJULIAN@ 5 oct 1582| @#DJULIAN@ 5 OCT 1582
            29 feb 1904          | 29 FEB 1904
            29 feb 2000          | 29 FEB 2000
            @#DJULIAN@ 29 feb 1900| @#DJULIAN@ 29 FEB 1900
            29 feb 1699/00       | 29 FEB 1699/00
            44 bce               | 44 B.C.
            """) {
            XCTAssertEqual(r[1], try GedDate.normalize(r[0]), r[0])
        }
    }

    @Test func testRejectsBadDates() {
        for input in ["31 FEB 1850", "12 1850", "June 12, 1850", "yesterday", "1850-13-01", "12 XYZ 1850", "85",
                      "29 FEB 1900", "29 FEB 1901", "1900-02-29", "ABT 29 FEB 1700"] {
            assertIllegal(try GedDate.normalize(input), input)
        }
    }

    @Test func testLeapDayErrorSaysHowToWriteAJulianDate() {
        let m = assertIllegal(try GedDate.normalize("29 feb 1900"))
        XCTAssertTrue(m.jContains("1900 was not a leap year"), m)
        XCTAssertTrue(m.jContains("@#DJULIAN@ 29 FEB 1900"), m)
    }

    @Test func testBcDatesSortBeforeAdAndCountAcrossTheEra() {
        let bc44 = GedDate.parse("15 MAR 44 B.C.")
        let bc10 = GedDate.parse("10 BCE")
        let ad14 = GedDate.parse("19 AUG 14")
        XCTAssertEqual(-44, bc44.year)
        XCTAssertTrue(bc44.compareTo(bc10) < 0 && bc10.compareTo(ad14) < 0)
        XCTAssertEqual("44 BC", bc44.yearText())
        XCTAssertEqual("10 BC", bc10.shortForm())
        // 63 B.C. to A.D. 14 is 76 years: there was no year 0
        XCTAssertEqual(76, GedDate.parse("14").astronomicalYear() - GedDate.parse("63 B.C.").astronomicalYear())
    }

    @Test func testRenderedFormParsesBackWithoutChanges() throws {
        for id in ["I1", "I2", "I3"] {
            let form = PersonForm.render(p(id), nil)
            XCTAssertTrue(try PersonForm.diff(p(id), PersonForm.parse(form)).isEmpty, id + "\n" + form)
        }
    }

    @Test func testParseRejectsUnknownAndDuplicateFields() {
        XCTAssertEqual("line 3: unknown field 'nickname'", assertIllegal(try PersonForm.parse("# c\n\nnickname: Bob\n")))
        assertIllegal(try PersonForm.parse("sex: M\nsex: F\n"))
        assertIllegal(try PersonForm.parse("just text\n"))
    }

    @Test func testAliases() {
        XCTAssertEqual(.BIRTH_PLACE, Field.parse("birthplace"))
        XCTAssertEqual(.SEX, Field.parse("gender"))
        XCTAssertEqual(.DEATH_DATE, Field.parse("died"))
        XCTAssertEqual(.SURNAME, Field.parse("last"))
    }

    @Test func testNameEditKeepsPiecesInSync() throws {
        try edit("I1", [.GIVEN: "Marco Antonio", .SUFFIX: "Jr."])
        XCTAssertTrue(raw("I1").jContains("1 NAME Marco Antonio /Rossi/ Jr.\n2 GIVN Marco Antonio\n2 SURN Rossi\n"), raw("I1"))
        XCTAssertTrue(g.nameMatches(p("I1"), "antonio"))
    }

    @Test func testSexAndBirthAreCreatedInConventionalPlaces() throws {
        try edit("I2", [.SEX: "female", .BIRTH_DATE: "1875", .SURNAME: "Rossi"])
        XCTAssertEqual("""
            0 @I2@ INDI
            1 NAME Anna /Rossi/
            1 SEX F
            1 BIRT
            2 DATE 1875
            1 FAMC @F1@

            """, raw("I2"))
    }

    @Test func testClearingTheOnlyBirthFactsRemovesTheEvent() throws {
        try edit("I1", [.BIRTH_DATE: "", .BIRTH_PLACE: ""])
        XCTAssertFalse(raw("I1").jContains("BIRT"), raw("I1"))
    }

    @Test func testDeceasedFlag() throws {
        try edit("I2", [.DECEASED: "yes"])
        XCTAssertTrue(raw("I2").jEndsWith("1 FAMC @F1@\n") && raw("I2").jContains("1 DEAT Y\n"), raw("I2"))
        XCTAssertTrue(p("I2").isDeceased())

        try edit("I2", [.DEATH_PLACE: "Roma"])
        XCTAssertTrue(raw("I2").jContains("1 DEAT\n2 PLAC Roma\n"), raw("I2"))

        try edit("I2", [.DEATH_PLACE: "", .DECEASED: "no"])
        XCTAssertFalse(raw("I2").jContains("DEAT"), raw("I2"))
    }

    @Test func testDeathDetailsImplyDeceased() throws {
        let changes = try PersonForm.diff(p("I2"), [.DEATH_DATE: "1930"])
        XCTAssertTrue(changes.contains { $0.field == .DECEASED && $0.after == "yes" })
        assertIllegal(try PersonForm.diff(p("I2"), [.DEATH_DATE: "1930", .DECEASED: "no"]))
    }

    @Test func testWontDropSourcedDeathRecord() {
        let m = assertIllegal(try PersonForm.diff(p("I3"), [.DEATH_DATE: "", .DECEASED: "no"]))
        XCTAssertTrue(m.jContains("sources or notes"))
    }

    @Test func testValidationMessages() {
        assertIllegal(try PersonForm.diff(p("I1"), [.SEX: "X"]))
        assertIllegal(try PersonForm.diff(p("I1"), [.SURNAME: "A/B"]))
        let m = assertIllegal(try PersonForm.diff(p("I1"), [.BIRTH_DATE: "soon"]))
        XCTAssertTrue(m.jStartsWith("birth.date: 'soon' is not a GEDCOM date"), m)
    }

    @Test func testUnchangedUnusualDateIsLeftAlone() throws {
        let odd = Genealogy.of("0 @I1@ INDI\n1 BIRT\n2 DATE Spring of 1850\n0 TRLR\n")
        let p = odd.person("I1")!
        XCTAssertTrue(try PersonForm.diff(p, PersonForm.parse(PersonForm.render(p, nil))).isEmpty)
    }

    @Test func testChangeDateIsTouchedOnlyWhenPresent() throws {
        try edit("I1", [.SEX: "F"])
        XCTAssertFalse(raw("I1").jContains("2 DATE 1 JAN 2000"), raw("I1"))
        XCTAssertTrue(raw("I1").jMatches("(?s).*1 CHAN\n2 DATE \\d{1,2} [A-Z]{3} \\d{4}\n3 TIME \\d\\d:\\d\\d:\\d\\d\n.*"), raw("I1"))
        try edit("I2", [.SEX: "F"])
        XCTAssertFalse(raw("I2").jContains("CHAN"))
    }

    // ---- baptism, burial, occupation, residence ----------------------------

    @Test func testOtherEventsGoInConventionalPlaces() throws {
        let fresh = try edit("I1", [.BAPTISM_DATE: "20 jun 1850", .BAPTISM_PLACE: "San Lorenzo, Genova",
                                    .OCCUPATION: "Sailor", .RESIDENCE_PLACE: "Livorno",
                                    .DEATH_DATE: "1920", .BURIAL_PLACE: "Staglieno"])
        XCTAssertEqual("""
            0 @I1@ INDI
            1 NAME Marco /Rossi/
            2 GIVN Marco
            2 SURN Rossi
            1 SEX M
            1 BIRT
            2 DATE 12 JUN 1850
            2 PLAC Genova
            1 BAPM
            2 DATE 20 JUN 1850
            2 PLAC San Lorenzo, Genova
            1 DEAT
            2 DATE 1920
            1 BURI
            2 PLAC Staglieno
            1 OCCU Sailor
            1 RESI
            2 PLAC Livorno
            1 FAMS @F1@

            """, raw("I1").jReplaceFirst("1 CHAN[\\s\\S]*", ""))
        XCTAssertEqual("Baptised", fresh.event("BAPM")!.label())
        let form = PersonForm.render(fresh, nil)
        XCTAssertTrue(form.jContains("baptism.place:   San Lorenzo, Genova"), form)
        XCTAssertTrue(try PersonForm.diff(fresh, PersonForm.parse(form)).isEmpty, "and the form reads back unchanged")
    }

    @Test func testAFileThatRecordsChristeningsKeepsUsingChr() throws {
        let g2 = Genealogy.of("0 @I1@ INDI\n1 NAME A /B/\n1 CHR\n2 DATE 1800\n0 TRLR\n")
        let p = g2.person("I1")!
        XCTAssertEqual("1800", PersonForm.values(p)[.BAPTISM_DATE])
        PersonForm.apply(g2, p, try PersonForm.diff(p, [.BAPTISM_PLACE: "Lyon"]))
        XCTAssertEqual("0 @I1@ INDI\n1 NAME A /B/\n1 CHR\n2 DATE 1800\n2 PLAC Lyon\n", g2.person("I1")!.node.toString())
    }

    @Test func testABurialImpliesDeceased() throws {
        let changes = try PersonForm.diff(p("I2"), [.BURIAL_DATE: "1930"])
        XCTAssertTrue(changes.contains { $0.field == .DECEASED && $0.after == "yes" }, "\(changes)")
        let m = assertIllegal(try PersonForm.diff(p("I2"), [.BURIAL_PLACE: "Roma", .DECEASED: "no"]))
        XCTAssertTrue(m.jContains("burial"), m)
    }

    @Test func testMarkingLivingRemovesABareBurialButNotOneWithSources() throws {
        let g2 = Genealogy.of("0 @I1@ INDI\n1 NAME A /B/\n1 BURI Y\n0 @I2@ INDI\n1 NAME C /D/\n1 BURI\n2 SOUR @S1@\n0 TRLR\n")
        let a = g2.person("I1")!
        PersonForm.apply(g2, a, try PersonForm.diff(a, [.DECEASED: "no"]))
        XCTAssertFalse(g2.person("I1")!.isDeceased())
        let c = g2.person("I2")!
        assertIllegal(try PersonForm.diff(c, [.DECEASED: "no"]))
    }

    @Test func testOccupationAndResidenceEditTheFirstAndKeepTheRest() throws {
        let g2 = Genealogy.of("""
            0 @I1@ INDI
            1 NAME A /B/
            1 OCCU Baker
            1 OCCU Miller
            1 RESI
            2 PLAC Pisa
            1 RESI
            2 PLAC Lucca
            0 TRLR

            """)
        let p = g2.person("I1")!
        XCTAssertEqual("Baker", PersonForm.values(p)[.OCCUPATION])
        PersonForm.apply(g2, p, try PersonForm.diff(p, [.OCCUPATION: "", .RESIDENCE_DATE: "1880"]))
        XCTAssertEqual("""
            0 @I1@ INDI
            1 NAME A /B/
            1 OCCU Miller
            1 RESI
            2 DATE 1880
            2 PLAC Pisa
            1 RESI
            2 PLAC Lucca

            """, g2.person("I1")!.node.toString())
    }

    @Test func testAnOccupationWithSourcesIsNotRemovedSilently() throws {
        let g2 = Genealogy.of("0 @I1@ INDI\n1 NAME A /B/\n1 OCCU Baker\n2 SOUR @S1@\n0 TRLR\n")
        let p = g2.person("I1")!
        assertIllegal(try PersonForm.diff(p, [.OCCUPATION: ""]))
        XCTAssertEqual(1, try PersonForm.diff(p, [.OCCUPATION: "Master baker"]).count, "changing it is fine")
    }

    @Test func testNewAliases() {
        XCTAssertEqual(.BAPTISM_DATE, Field.parse("christened"))
        XCTAssertEqual(.BURIAL_DATE, Field.parse("buried"))
        XCTAssertEqual(.BURIAL_PLACE, Field.parse("burialplace"))
        XCTAssertEqual(.OCCUPATION, Field.parse("job"))
        XCTAssertEqual(.RESIDENCE_PLACE, Field.parse("residence"))
    }

    // ---- the rarer events and attributes -----------------------------------

    private static func record(_ lines: String) -> Genealogy {
        Genealogy.of("0 @I1@ INDI\n1 NAME A /B/\n" + lines + "1 FAMS @F1@\n0 TRLR\n")
    }

    private static func applied(_ g: Genealogy, _ values: LinkedMap<Field, String>) throws -> String {
        let p = g.person("I1")!
        PersonForm.apply(g, p, try PersonForm.diff(p, values))
        return g.person("I1")!.node.toString()
    }

    @Test func testExtraEventsAndAttributesGoInConventionalPlaces() throws {
        let fresh = try edit("I1", [.CENSUS_DATE: "1881", .CENSUS_PLACE: "Genova",
                                    .EMIGRATION_DATE: "1890", .ADOPTION_DATE: "1851", .RELIGION: "Catholic",
                                    .DEATH_DATE: "1920", .PROBATE_DATE: "1921", .OCCUPATION: "Sailor"])
        XCTAssertEqual("""
            0 @I1@ INDI
            1 NAME Marco /Rossi/
            2 GIVN Marco
            2 SURN Rossi
            1 SEX M
            1 BIRT
            2 DATE 12 JUN 1850
            2 PLAC Genova
            1 ADOP
            2 DATE 1851
            1 EMIG
            2 DATE 1890
            1 CENS
            2 DATE 1881
            2 PLAC Genova
            1 DEAT
            2 DATE 1920
            1 PROB
            2 DATE 1921
            1 OCCU Sailor
            1 RELI Catholic
            1 FAMS @F1@

            """, raw("I1").jReplaceFirst("1 CHAN[\\s\\S]*", ""))
        XCTAssertEqual("Emigrated", fresh.event("EMIG")!.label())
        let form = PersonForm.render(fresh, nil)
        XCTAssertTrue(form.jContains("\ncensus.date:      1881\ncensus.place:     Genova\n"), form)
        XCTAssertTrue(form.jContains("\nreligion:         Catholic\n"), form)
        XCTAssertTrue(try PersonForm.diff(fresh, PersonForm.parse(form)).isEmpty, "and the form reads back unchanged")
    }

    @Test func testExtraFieldsAreShownOnlyWhenRecorded() {
        let form = PersonForm.render(p("I1"), nil)
        XCTAssertFalse(form.jContains("census.date:"), form)
        XCTAssertFalse(form.jContains("religion:"), form)
        XCTAssertTrue(form.jContains("#   to add an event"), form)
        XCTAssertTrue(form.jContains(" census,"), "the missing ones are listed\n" + form)
        XCTAssertTrue(form.jContains(" religion,"), form)
        XCTAssertTrue(form.jLines().allSatisfy { $0.jLength <= 80 }, form)

        let g2 = PersonFormTests.record("1 NATU\n2 DATE 1901\n1 TITL Count\n1 TITL Baron\n")
        let shown = PersonForm.render(g2.person("I1")!, nil)
        XCTAssertTrue(shown.jContains("\nnaturalisation.date:  1901\nnaturalisation.place:\n"), "the column widens\n" + shown)
        XCTAssertTrue(shown.jContains("\ntitle:                Count\n"), shown)
        XCTAssertFalse(shown.jMatches("(?s).*#[^\\n]*naturalisation.*"), "not offered again\n" + shown)
        XCTAssertFalse(shown.jContains("title,"), shown)
    }

    @Test func testAnEventCanBeAddedThroughTheForm() throws {
        let form = PersonForm.render(p("I2"), nil) + "census.date: 1881\ncensus.place: Leeds\nreligion: Methodist\n"
        let changes = try PersonForm.diff(p("I2"), PersonForm.parse(form))
        XCTAssertEqual(3, changes.count, "\(changes)")
        PersonForm.apply(g, p("I2"), changes)
        XCTAssertEqual("0 @I2@ INDI\n1 NAME Anna\n1 CENS\n2 DATE 1881\n2 PLAC Leeds\n1 RELI Methodist\n1 FAMC @F1@\n", raw("I2"))
    }

    @Test func testExtraFieldsEditTheFirstAndKeepTheRest() throws {
        let g2 = PersonFormTests.record("1 CENS\n2 DATE 1871\n1 CENS\n2 DATE 1881\n1 RELI Catholic\n1 RELI Anglican\n")
        XCTAssertEqual("1871", PersonForm.values(g2.person("I1")!)[.CENSUS_DATE])
        XCTAssertEqual("""
            0 @I1@ INDI
            1 NAME A /B/
            1 CENS
            2 DATE 1871
            2 PLAC York
            1 CENS
            2 DATE 1881
            1 RELI Anglican
            1 FAMS @F1@

            """, try PersonFormTests.applied(g2, [.CENSUS_PLACE: "York", .RELIGION: ""]))
    }

    @Test func testSourcedEventsAndAttributesAreNotDroppedSilently() throws {
        let g2 = PersonFormTests.record("1 CENS\n2 DATE 1881\n2 SOUR @S1@\n1 EDUC Lyceum\n2 SOUR @S1@\n")
        let p = g2.person("I1")!
        let m = assertIllegal(try PersonForm.diff(p, [.EDUCATION: ""]))
        XCTAssertTrue(m.jStartsWith("can't remove the education"), m)
        XCTAssertEqual(1, try PersonForm.diff(p, [.EDUCATION: "University"]).count, "changing it is fine")
        XCTAssertTrue(try PersonFormTests.applied(g2, [.CENSUS_DATE: ""]).jContains("1 CENS\n2 SOUR @S1@\n"), "the source stays")
        XCTAssertTrue(PersonForm.render(g2.person("I1")!, nil).jContains("\ncensus.date:\n"), "and so does the field")
    }

    @Test func testAnOccupationWithADateIsNotRemovedEither() {
        let g2 = PersonFormTests.record("1 OCCU Baker\n2 DATE 1880\n")
        assertIllegal(try PersonForm.diff(g2.person("I1")!, [.OCCUPATION: ""]))
    }

    @Test func testCremationImpliesDeceased() throws {
        let changes = try PersonForm.diff(p("I2"), [.CREMATION_PLACE: "Woking"])
        XCTAssertTrue(changes.contains { $0.field == .DECEASED && $0.after == "yes" }, "\(changes)")
        assertIllegal(try PersonForm.diff(p("I2"), [.CREMATION_DATE: "1930", .DECEASED: "no"]))
        try edit("I2", [.DEATH_DATE: "1929", .CREMATION_DATE: "1930"])
        XCTAssertTrue(raw("I2").jContains("1 DEAT\n2 DATE 1929\n1 CREM\n2 DATE 1930\n1 FAMC"), raw("I2"))
        try edit("I2", [.DEATH_DATE: "", .CREMATION_DATE: "", .DECEASED: "no"])
        XCTAssertFalse(raw("I2").jContains("DEAT") || raw("I2").jContains("CREM"), raw("I2"))
    }

    @Test func testMarkingLivingRemovesABareCremationButNotOneWithSources() throws {
        let bare = PersonFormTests.record("1 CREM Y\n")
        _ = try PersonFormTests.applied(bare, [.DECEASED: "no"])
        XCTAssertFalse(bare.person("I1")!.isDeceased())
        let sourced = PersonFormTests.record("1 CREM\n2 SOUR @S1@\n")
        let m = assertIllegal(try PersonForm.diff(sourced.person("I1")!, [.DECEASED: "no"]))
        XCTAssertTrue(m.jContains("cremation"), m)
    }

    @Test func testChristeningIsSeparateOnlyAlongsideABaptism() throws {
        let both = PersonFormTests.record("1 BAPM\n2 DATE 1800\n1 CHR\n2 DATE 1801\n")
        let p = both.person("I1")!
        XCTAssertEqual("1801", PersonForm.values(p)[.CHRISTENING_DATE])
        XCTAssertTrue(PersonForm.render(p, nil).jContains("\nchristening.date:  1801\n"), PersonForm.render(p, nil))
        XCTAssertTrue(try PersonFormTests.applied(both, [.CHRISTENING_PLACE: "Lyon"]).jContains("1 CHR\n2 DATE 1801\n2 PLAC Lyon\n"))

        // a lone CHR is the baptism: christening fields reach it as such
        let lone = PersonFormTests.record("1 CHR\n2 DATE 1800\n")
        let q = lone.person("I1")!
        XCTAssertFalse(PersonForm.render(q, nil).jContains("christening"), PersonForm.render(q, nil))
        let changes = try PersonForm.diff(q, [.CHRISTENING_DATE: "1802"])
        XCTAssertEqual(.BAPTISM_DATE, changes[0].field)
        let m = assertIllegal(try PersonForm.diff(q, PersonForm.parse(PersonForm.render(q, nil) + "christening.date: 1803\n")))
        XCTAssertTrue(m.jContains("change baptism.date instead"), m)

        // with neither, a christening is written as CHR, next to a new baptism
        let none = PersonFormTests.record("1 BIRT\n2 DATE 1799\n")
        let raw = try PersonFormTests.applied(none, [.BAPTISM_DATE: "1800", .CHRISTENING_DATE: "1801"])
        XCTAssertTrue(raw.jContains("1 BIRT\n2 DATE 1799\n1 BAPM\n2 DATE 1800\n1 CHR\n2 DATE 1801\n"), raw)
    }

    @Test func testExtraAliases() {
        XCTAssertEqual(.EMIGRATION_DATE, Field.parse("emigrated"))
        XCTAssertEqual(.EMIGRATION_PLACE, Field.parse("emigratedplace"))
        XCTAssertEqual(.NATURALISATION_DATE, Field.parse("naturalized"))
        XCTAssertEqual(.NATURALISATION_PLACE, Field.parse("naturalization.place"))
        XCTAssertEqual(.CREMATION_DATE, Field.parse("cremated"))
        XCTAssertEqual(.CREMATION_PLACE, Field.parse("cremationplace"))
        XCTAssertEqual(.CENSUS_DATE, Field.parse("census"))
        XCTAssertEqual(.CENSUS_DATE, Field.parse("CENS"))
        XCTAssertEqual(.BASMITZVAH_DATE, Field.parse("bat-mitzvah"))
        XCTAssertEqual(.COMMUNION_DATE, Field.parse("first_communion"))
        XCTAssertEqual(.RELIGION, Field.parse("religion"))
        XCTAssertEqual(.RELIGION, Field.parse("reli"))
        XCTAssertEqual(.TITLE, Field.parse("titl"))
        XCTAssertEqual(.BAPTISM_DATE, Field.parse("christening"), "as before")
        XCTAssertNil(Field.parse("religionplace"))
    }
}
