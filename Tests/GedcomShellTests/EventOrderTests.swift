import Foundation
import Testing
@testable import GedcomCore
@testable import GedcomShell

/// `show` lists events in date order, the order the web and desktop apps
/// use (`Event.chronological`, whose rules `ViewsTests` covers). Tomás's
/// facts were typed in backwards; his occupation, undated, follows the
/// residence it was written after. Port of Java's `EventOrderTest`.
@Suite final class EventOrderTests {
    static let GED = """
        0 HEAD
        0 @I1@ INDI
        1 NAME Tomás Iker /Fábregas/
        1 SEX M
        1 DEAT
        2 DATE 1900
        1 RESI
        2 DATE 1880
        2 PLAC Segovia
        1 OCCU Carpenter
        1 BIRT
        2 DATE 3 JUN 1850
        1 FAMS @F1@
        0 @I2@ INDI
        1 NAME Elvira /Cuenca/
        1 SEX F
        1 FAMS @F1@
        0 @F1@ FAM
        1 HUSB @I1@
        1 WIFE @I2@
        1 DIV
        2 DATE 1890
        1 MARR
        2 DATE 1875
        1 ENGA
        2 DATE 1874
        0 TRLR

        """

    let out = OutputBuffer()
    let shell: Shell

    init() {
        let g = Genealogy.of(Self.GED)
        shell = makeShell(g, "I1", out)
    }

    private func run(_ line: String) -> String {
        out.reset()
        shell.execute(line)
        return out.string()
    }

    /// The labels, in the order their lines appear in `text`.
    private func assertOrder(_ labels: [String], _ text: String) {
        var found: [String] = []
        for line in text.jLines() {
            let l = line.jStrip()
            for lab in labels where l.jStartsWith(lab + " ") { found.append(lab) }
        }
        XCTAssertEqual(labels, found, text)
    }

    @Test func testPersonEventsByDate() {
        assertOrder(["Born", "Residence", "Occupation", "Died"], run("show"))
    }

    @Test func testFamilyEventsByDateOnTheFamilyAndOnEachSpouse() {
        let expected = ["Engaged", "Married", "Divorced"]
        assertOrder(expected, run("show /families/F1"))
        assertOrder(expected, run("show"))
        assertOrder(expected, run("show /people/I2"))
    }

    @Test func testRawKeepsTheFileOrder() {
        let r = run("show -r")
        XCTAssertTrue(r.jIndexOf("1 DEAT") < r.jIndexOf("1 BIRT"), r)
    }
}
