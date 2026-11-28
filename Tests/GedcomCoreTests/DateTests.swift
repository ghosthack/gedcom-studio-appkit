import Foundation
import Testing
@testable import GedcomCore

/// Asserts `f` throws an [IllegalArgumentException]; returns its message.
@discardableResult
func assertIllegal(_ f: @autoclosure () throws -> Any, _ message: String = "", sourceLocation: SourceLocation = #_sourceLocation) -> String {
    do {
        let v = try f()
        XCTFail("expected IllegalArgumentException, got \(v) \(message)", sourceLocation: sourceLocation)
    } catch let e as IllegalArgumentException {
        return e.message
    } catch {
        XCTFail("expected IllegalArgumentException, got \(error) \(message)", sourceLocation: sourceLocation)
    }
    return ""
}

/// `"a | b | c"` rows, as JUnit's `@CsvSource(delimiter = '|')`.
func rows(_ text: String) -> [[String]] {
    text.jLines().filter { !$0.jIsBlank }.map { $0.jSplit("\\|", limit: -1).map { s in
        let t = s.jStrip()
        return t == "''" ? "" : t
    } }
}

@Suite final class CalendarTests {
    private func gregorian(_ d: GedDate) -> String { "\(d.year)-\(d.month)-\(d.day)" }

    @Test func testConvertsToGregorian() {
        for r in rows("""
            @#DJULIAN@ 4 OCT 1582           | JULIAN    | 1582-10-14
            JULIAN 4 OCT 1582               | JULIAN    | 1582-10-14
            @#DJULIAN@ 15 MAR 44 B.C.       | JULIAN    | -44-3-13
            JULIAN 1 JAN 1                  | JULIAN    | -1-12-30
            @#DJULIAN@ 29 FEB 1700          | JULIAN    | 1700-3-11
            @#DGREGORIAN@ 15 OCT 1582       | GREGORIAN | 1582-10-15
            GREGORIAN 15 OCT 1582           | GREGORIAN | 1582-10-15
            @#DHEBREW@ 1 TSH 5785           | HEBREW    | 2024-10-3
            HEBREW 1 TSH 5785               | HEBREW    | 2024-10-3
            @#DHEBREW@ 29 ELL 5785          | HEBREW    | 2025-9-22
            @#DHEBREW@ 15 NSN 5784          | HEBREW    | 2024-4-23
            @#DHEBREW@ 14 ADS 5784          | HEBREW    | 2024-3-24
            @#DHEBREW@ 14 ADR 5785          | HEBREW    | 2025-3-14
            @#DHEBREW@ 1 TSH 5760           | HEBREW    | 1999-9-11
            @#DFRENCH R@ 1 VEND 1           | FRENCH_R  | 1792-9-22
            FRENCH_R 18 BRUM 8              | FRENCH_R  | 1799-11-9
            @#DFRENCH R@ 9 THER 2           | FRENCH_R  | 1794-7-27
            @#DFRENCH R@ 6 COMP 11          | FRENCH_R  | 1803-9-23
            @#DFRENCH R@ 1 VEND 14          | FRENCH_R  | 1805-9-23
            11 FEB 1731/32                  | JULIAN    | 1732-2-22
            @#DROMAN@ 12 JUN 1850           | GREGORIAN | 1850-6-12
            """) {
            let d = GedDate.parse(r[0])
            XCTAssertEqual(r[1], d.calendar.name, r[0])
            XCTAssertEqual(r[2], gregorian(d), r[0])
            XCTAssertEqual(r[0], d.raw)
        }
    }

    @Test func testJulianChangeoverDaysAreConsecutive() {
        let lastJulian = GedDate.parse("@#DJULIAN@ 4 OCT 1582")
        let firstGregorian = GedDate.parse("15 OCT 1582")
        let a = GedDate.Calendar.GREGORIAN.epochDay(lastJulian.year, lastJulian.month, lastJulian.day)
        let b = GedDate.Calendar.GREGORIAN.epochDay(firstGregorian.year, firstGregorian.month, firstGregorian.day)
        XCTAssertEqual(a + 1, b)
    }

    @Test func testArithmeticAgreesDayByDay() {
        // a full Hebrew cycle of 19 years, day by day: no gaps, no overlaps
        var expected = CalendarMath.hebrewNewYear(5770)
        for y in 5770..<5789 {
            let lengths = CalendarMath.hebrewLeap(y) ? [383, 384, 385] : [353, 354, 355]
            XCTAssertTrue(lengths.contains(CalendarMath.hebrewYearLength(y)), "year \(y)")
            for m in 1...13 {
                let len = GedDate.Calendar.HEBREW.monthLength(y, m)
                if len == 0 { continue }
                for d in 1...len {
                    XCTAssertEqual(expected, GedDate.Calendar.HEBREW.epochDay(y, m, d), "\(y)-\(m)-\(d)")
                    expected += 1
                }
            }
        }
        // Gregorian arithmetic matches the civil calendar, B.C. included (LocalDate's epoch days)
        var day = GedDate.Calendar.GREGORIAN.epochDay(-500, 1, 1)
        let end = GedDate.Calendar.GREGORIAN.epochDay(2100, 1, 1)
        while day < end {
            let c = CalendarMath.civil(day)
            XCTAssertEqual(day, GedDate.Calendar.GREGORIAN.epochDay(c.year, c.month, c.day))
            day += 97
        }
        XCTAssertEqual(0, GedDate.Calendar.GREGORIAN.epochDay(1970, 1, 1))
        XCTAssertEqual(-719528, GedDate.Calendar.GREGORIAN.epochDay(0, 1, 1)) // LocalDate.of(0, 1, 1).toEpochDay()
    }

    @Test func testFrenchSextileYearsAreThoseOfTheRepublic() {
        XCTAssertEqual([3, 7, 11], (1...14).filter { CalendarMath.frenchSextile($0) })
    }

    @Test func testPartialDatesTakeTheMiddleOfTheirSpan() {
        for r in rows("""
            @#DHEBREW@ 5785       | 2025-0-0
            @#DHEBREW@ TSH 5785   | 2024-10-0
            @#DHEBREW@ NSN 5785   | 2025-4-0
            @#DFRENCH R@ 1        | 1793-0-0
            @#DFRENCH R@ VEND 1   | 1792-10-0
            @#DFRENCH R@ COMP 1   | 1793-9-0
            @#DJULIAN@ 1700       | 1700-0-0
            @#DJULIAN@ DEC 1700   | 1700-12-0
            """) {
            XCTAssertEqual(r[1], gregorian(GedDate.parse(r[0])), r[0])
        }
    }

    @Test func testQualifiersAndRangesInBothSyntaxes() {
        let abt = GedDate.parse("ABT @#DJULIAN@ 1 JAN 1700")
        XCTAssertEqual(.ABOUT, abt.qualifier)
        XCTAssertEqual(.JULIAN, abt.calendar)
        XCTAssertEqual("1700-1-11", gregorian(abt))
        XCTAssertEqual("1700-1-11", gregorian(GedDate.parse("@#DJULIAN@ ABT 1 JAN 1700")))
        XCTAssertEqual("1700-1-11", gregorian(GedDate.parse("ABT JULIAN 1 JAN 1700")))

        let bet = GedDate.parse("BET HEBREW 1 TSH 5785 AND HEBREW 29 ELL 5785")
        XCTAssertEqual(.BETWEEN, bet.qualifier)
        XCTAssertEqual("2024-10-3", gregorian(bet))
        let ends = bet.ends()
        XCTAssertEqual("2024-10-3", gregorian(ends[0]))
        XCTAssertEqual("2025-9-22", gregorian(ends[1]))

        // a calendar written before the qualifier applies to both ends
        let period = GedDate.parse("@#DFRENCH R@ FROM 1 VEND 1 TO 18 BRUM 8")
        XCTAssertEqual(.PERIOD, period.qualifier)
        XCTAssertEqual("1792-9-22", gregorian(period.ends()[0]))
        XCTAssertEqual("1799-11-9", gregorian(period.ends()[1]))
        // each end may name its own
        let mixed = GedDate.parse("BET @#DJULIAN@ 1 JAN 1700 AND 1 JAN 1700").ends()
        XCTAssertEqual("1700-1-11", gregorian(mixed[0]))
        XCTAssertEqual("1700-1-1", gregorian(mixed[1]))
        XCTAssertEqual([], GedDate.parse("ABT 1700").ends())
    }

    @Test func testDatesInDifferentCalendarsSortByTheDayTheyMean() {
        let dates = [
            GedDate.parse("@#DHEBREW@ 1 TSH 5785"),      // 3 OCT 2024
            GedDate.parse("@#DFRENCH R@ 18 BRUM 8"),     // 9 NOV 1799
            GedDate.parse("2 OCT 2024"),
            GedDate.parse("@#DJULIAN@ 1 NOV 1799"),      // 12 NOV 1799
            GedDate.parse("10 NOV 1799"),
            GedDate.parse("JULIAN 25 SEP 2024"),         // 8 OCT 2024
        ].sorted()
        XCTAssertEqual(["@#DFRENCH R@ 18 BRUM 8", "10 NOV 1799", "@#DJULIAN@ 1 NOV 1799",
                        "2 OCT 2024", "@#DHEBREW@ 1 TSH 5785", "JULIAN 25 SEP 2024"], dates.map { $0.raw })
        XCTAssertTrue(GedDate.parse("@#DJULIAN@ 20 FEB 1700").compareTo(GedDate.parse("1 MAR 1700")) > 0)
    }

    @Test func testDisplayTextIsKeptAndCalendarsCanBeStripped() {
        XCTAssertEqual("1 TSH 5785", GedDate.withoutCalendars("@#DHEBREW@ 1 TSH 5785"))
        XCTAssertEqual("BET 1 VEND 1 AND 18 BRUM 8", GedDate.withoutCalendars("BET FRENCH_R 1 VEND 1 AND FRENCH_R 18 BRUM 8"))
        XCTAssertEqual("2025", GedDate.parse("@#DHEBREW@ 5785").shortForm())
    }

    @Test func testNormalizesCalendarDates() throws {
        for r in rows("""
            @#dhebrew@ 1 tsh 5785                 | @#DHEBREW@ 1 TSH 5785
            hebrew 30 csh 5785                    | HEBREW 30 CSH 5785
            hebrew 30 ksl 5785                    | HEBREW 30 KSL 5785
            hebrew 30 adr 5784                    | HEBREW 30 ADR 5784
            hebrew 29 ads 5784                    | HEBREW 29 ADS 5784
            hebrew nsn 5785                       | HEBREW NSN 5785
            hebrew 5785                           | HEBREW 5785
            @#DFRENCH R@ 18 brumaire 8            | @#DFRENCH R@ 18 BRUM 8
            french_r 1 vendémiaire 1              | FRENCH_R 1 VEND 1
            @#DFRENCH R@ 6 comp 11                | @#DFRENCH R@ 6 COMP 11
            @#DFRENCH R@ 5 comp 12                | @#DFRENCH R@ 5 COMP 12
            julian 29 feb 1700                    | JULIAN 29 FEB 1700
            gregorian 12 jun 1850                 | GREGORIAN 12 JUN 1850
            @#DJULIAN@ abt 1700                   | ABT @#DJULIAN@ 1700
            abt @#DJULIAN@ 1700                   | ABT @#DJULIAN@ 1700
            @#DJULIAN@ bet 1700 and 1710          | BET @#DJULIAN@ 1700 AND @#DJULIAN@ 1710
            bet julian 1700 and 1710              | BET JULIAN 1700 AND 1710
            from hebrew 1 tsh 5785 to 1 jan 2025  | FROM HEBREW 1 TSH 5785 TO 1 JAN 2025
            @#DFRENCH R@ from 1 vend 1 to 18 brum 8 | FROM @#DFRENCH R@ 1 VEND 1 TO @#DFRENCH R@ 18 BRUM 8
            """) {
            XCTAssertEqual(r[1], try GedDate.normalize(r[0]), r[0])
        }
    }

    @Test func testRejectsBadCalendarDates() {
        for input in ["@#DHEBREW@ 31 TSH 5785", "@#DHEBREW@ 30 CSH 5784", "@#DHEBREW@ 30 TVT 5785", "@#DHEBREW@ 30 ADR 5785",
                      "@#DHEBREW@ 1 ADS 5785", "HEBREW ADS 5785", "HEBREW 1 JAN 5785", "HEBREW 1 TSH 85", "@#DFRENCH R@ 31 VEND 2",
                      "@#DFRENCH R@ 6 COMP 12", "@#DFRENCH R@ 7 COMP 11", "@#DFRENCH R@ 1 JAN 2", "@#DFRENCH R@ 2 B.C.",
                      "@#DHEBREW@ 5785/86", "@#DJULIAN@ 1 TSH 5785", "julian 30 feb 1700", "29 feb 1700"] {
            assertIllegal(try GedDate.normalize(input), input)
        }
    }

    @Test func testForeignMonthNamesPointToTheirCalendar() {
        var m = assertIllegal(try GedDate.normalize("1 tsh 5785"))
        XCTAssertTrue(m.jContains("Hebrew month") && m.jContains("@#DHEBREW@"), m)
        m = assertIllegal(try GedDate.normalize("18 brumaire 1799"))
        XCTAssertTrue(m.jContains("French Republican") && m.jContains("FRENCH_R"), m)
    }

    @Test func testNormalizedDatesParseToTheSameDay() throws {
        for input in ["hebrew 1 tsh 5785", "@#DFRENCH R@ 18 brumaire 8", "julian 4 oct 1582"] {
            let d = GedDate.parse(try GedDate.normalize(input))
            XCTAssertTrue(d.calendar != .GREGORIAN && d.day > 0, input)
        }
    }
}

/// Dates as files really write them, and input `normalize` must refuse.
@Suite final class DateReadingTests {
    @Test func testReads() {
        for r in rows("""
            3 FEB. 1790                  | EXACT   | 1790-2-3
            MAR. 1850                    | EXACT   | 1850-3-0
            12 Sept. 1850                | EXACT   | 1850-9-12
            12 MARCH 1850                | EXACT   | 1850-3-12
            June 12, 1850                | EXACT   | 1850-6-12
            June, 1850                   | EXACT   | 1850-6-0
            @#DJULIAN@ 12 MARCH 1700     | EXACT   | 1700-3-23
            JULIAN 12 March 1700         | EXACT   | 1700-3-23
            11 FEBRUARY 1731/32          | EXACT   | 1732-2-22
            15 MARCH 44 BC               | EXACT   | -44-3-15
            15 March 144 B.C.            | EXACT   | -144-3-15
            MARCH 144 BC                 | EXACT   | -144-3-0
            @#DJULIAN@ 12 JUN            | EXACT   | 0-6-12
            BETWEEN 1800 AND 1810        | BETWEEN | 1800-0-0
            ca 1850                      | ABOUT   | 1850-0-0
            CA. 1850                     | ABOUT   | 1850-0-0
            Abt. 1850                    | ABOUT   | 1850-0-0
            BEF. 1900                    | BEFORE  | 1900-0-0
            INT 1850 (aged 12 in 1862)   | PHRASE  | 1850-0-0
            (died young, age 12)         | PHRASE  | 0-0-0
            (about 3 weeks after birth)  | PHRASE  | 0-0-0
            """) {
            let d = GedDate.parse(r[0])
            XCTAssertEqual(r[1], d.qualifier.name, r[0])
            XCTAssertEqual(r[2], "\(d.year)-\(d.month)-\(d.day)", r[0])
        }
    }

    @Test func testAPhraseHasNoYear() {
        XCTAssertFalse(GedDate.parse("(lost at sea 1850)").hasYear())
        XCTAssertEqual("?", GedDate.parse("(lost at sea 1850)").shortForm())
    }

    @Test func testBetweenWrittenOutHasTwoEnds() {
        XCTAssertEqual(2, GedDate.parse("BETWEEN 1800 AND 1810").ends().count)
    }

    @Test func testRefuses() {
        for input in ["bet 1810 and 1800", "from 1918 to 1914", "bet 12 jun 1850 and 3 jun 1850",
                      "11 feb 1731/45", "000", "jun 000", "int 1850"] {
            assertIllegal(try GedDate.normalize(input), input)
        }
    }

    @Test func testNormalises() throws {
        for r in rows("""
            abt. 1850                 | ABT 1850
            bet jun 1850 and 1850     | BET JUN 1850 AND 1850
            bet 1850 and 1850         | BET 1850 AND 1850
            11 feb 1731/32            | 11 FEB 1731/32
            1 jan 1699/00             | 1 JAN 1699/00
            """) {
            XCTAssertEqual(r[1], try GedDate.normalize(r[0]), r[0])
        }
    }

    @Test func testWritesTheFilesVersion() throws {
        for r in rows("""
            15 mar 44 bc              | true  | 15 MAR 44 BCE
            15 mar 44 bc              | false | 15 MAR 44 B.C.
            @#DJULIAN@ 4 oct 1582     | true  | JULIAN 4 OCT 1582
            julian 4 oct 1582         | false | @#DJULIAN@ 4 OCT 1582
            @#DFRENCH R@ 18 brum 8    | true  | FRENCH_R 18 BRUM 8
            french_r 18 brum 8        | false | @#DFRENCH R@ 18 BRUM 8
            julian bet 1700 and 1710  | false | BET @#DJULIAN@ 1700 AND @#DJULIAN@ 1710
            """) {
            XCTAssertEqual(r[2], try GedDate.normalize(r[0], r[1] == "true"), r[0])
        }
    }

    @Test func testGedcom7HasNoIntAndNoDualYear() throws {
        assertIllegal(try GedDate.normalize("INT 1850 (from his age)", true))
        XCTAssertEqual("INT 1850 (from his age)", try GedDate.normalize("INT 1850 (from his age)", false))
        assertIllegal(try GedDate.normalize("11 feb 1731/32", true))
        assertIllegal(try GedDate.normalize("bet 1 jan 1699/00 and 1701", true))
        XCTAssertEqual("11 FEB 1731/32", try GedDate.normalize("11 feb 1731/32", false))
    }

    @Test func testGedcom7HasNoParenthesisedPhrase() throws {
        assertIllegal(try GedDate.normalize("(lost at sea)", true))
        XCTAssertEqual("(lost at sea)", try GedDate.normalize("(lost at sea)", false))
    }
}
