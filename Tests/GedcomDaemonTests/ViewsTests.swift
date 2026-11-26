import GedcomCore
@testable import GedcomDaemon
import GedcomJSON
import Testing

/// Port of `ViewsTest`.
@Suite final class ViewsTests {
    /// `TAG:date` (or `TAG:type:date`) for each event.
    private static func events(_ specs: String...) -> [Event] {
        specs.map { s in
            let p = s.jSplit(":", limit: -1)
            let type = p.count == 3 ? p[1] : ""
            let tag = p[0]
            return Event(tag, type, GedDate.parse(p[p.count - 1]), "", "", Node.record(nil, tag))
        }
    }

    private static func order(_ events: [Event]) -> [String] {
        Views.chronological(events).map { e in
            e.type.isEmpty ? e.tag + ":" + e.date.description : e.tag + ":" + e.type + ":" + e.date.description
        }
    }

    @Test func residencesGroupedFirstAreSpreadThroughTheLife() {
        // as a file grouped by kind lists them (the timeline in the bug report)
        let input = ViewsTests.events("BIRT:14 MAR 1979", "RESI:1979", "RESI:1981", "RESI:2005",
                                      "GRAD:Técnico:", "BAPM:APR 1980", "EVEN:First communion:OCT 1988", "NATU:8 APR 2025")
        XCTAssertEqual(["BIRT:14 MAR 1979", "RESI:1979", "BAPM:APR 1980", "RESI:1981",
                        "EVEN:First communion:OCT 1988", "RESI:2005", "GRAD:Técnico:", "NATU:8 APR 2025"], ViewsTests.order(input))
    }

    @Test func lessPreciseDatesKeepTheirPlace() {
        XCTAssertEqual(["RESI:1979", "BIRT:14 MAR 1979"], ViewsTests.order(ViewsTests.events("RESI:1979", "BIRT:14 MAR 1979")))
        XCTAssertEqual(["BIRT:14 MAR 1979", "RESI:MAR 1979"], ViewsTests.order(ViewsTests.events("BIRT:14 MAR 1979", "RESI:MAR 1979")))
        XCTAssertEqual(["RESI:2 MAR 1979", "BIRT:14 MAR 1979"], ViewsTests.order(ViewsTests.events("BIRT:14 MAR 1979", "RESI:2 MAR 1979")))
    }

    @Test func undatedEventsFollowTheirNeighbourAndAnUndatedBirthLeads() {
        XCTAssertEqual(["BIRT:", "RESI:1900", "OCCU:", "DEAT:1950", "BURI:"],
                       ViewsTests.order(ViewsTests.events("DEAT:1950", "BURI:", "RESI:1900", "OCCU:", "BIRT:")))
    }

    @Test func emptyRareEventsArePresentSoFormsShowThem() throws {
        let g = Genealogy.of("""
            0 HEAD
            0 @I1@ INDI
            1 NAME Tomás /Fábregas/
            1 BIRT
            2 DATE 14 MAR 1979
            1 GRAD
            2 TYPE Técnico Químico
            1 OCCU Engineer
            0 TRLR

            """)
        let p = try Views(g, "/api/v1/files/x", { $0 }).person(g.person("@I1@")!)
        XCTAssertEqual(p["present"], .object(["birth": "", "graduation": "Técnico Químico", "occupation": ""]))
    }
}
