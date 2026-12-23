import Foundation
import Testing
@testable import GedcomCore
@testable import GedcomShell

/// A family's events beyond marriage and divorce (engagement, banns,
/// annulment, census…) and its numbered events (`marriage.2.date`).
/// Port of Java's `FamilyEventsTest`.
@Suite final class FamilyEventsTests {
    static let TREE = """
        0 HEAD
        1 GEDC
        2 VERS 5.5.1
        0 @I1@ INDI
        1 NAME Giuseppe /Verdi/
        1 SEX M
        1 FAMS @F1@
        1 FAMS @F2@
        0 @I2@ INDI
        1 NAME Margherita /Barezzi/
        1 SEX F
        1 FAMS @F1@
        0 @I3@ INDI
        1 NAME Giuseppina /Strepponi/
        1 SEX F
        1 FAMS @F2@
        0 @F1@ FAM
        1 HUSB @I1@
        1 WIFE @I2@
        1 ENGA
        2 DATE 1835
        1 MARR
        2 DATE 4 MAY 1836
        2 PLAC Busseto
        1 CENS
        2 DATE 1838
        0 @F2@ FAM
        1 HUSB @I1@
        1 WIFE @I3@
        1 MARR
        2 DATE 29 AUG 1859
        2 PLAC Collonges
        1 MARR
        2 DATE 1860
        2 SOUR @S1@
        0 @S1@ SOUR
        1 TITL Registers
        0 TRLR

        """

    let out = OutputBuffer()
    let fake = FakeEditor()
    var g: Genealogy!
    var shell: Shell!

    init() {
        g = Genealogy.of(Self.TREE)
        shell = makeShell(g, "I1", out, editor: fake.editor)
    }

    @discardableResult
    private func run(_ line: String) -> String {
        out.reset()
        shell.execute(line)
        return out.string()
    }

    /// Rewrites a form's `field:` line, or adds it.
    private static func set(_ field: String, _ value: String) -> (String) -> String? {
        { form in
            let line = "(?m)^" + field.jReplace(".", "\\.") + ":.*$"
            return JRegex(line).find(form) != nil
                ? form.jReplaceAll(line, field + ": " + value)
                : form + field + ": " + value + "\n"
        }
    }

    /// The family's record below level 0, one `TAG value` per line, indented by level.
    private func record(_ id: String) -> String {
        var sb = ""
        Self.dump(g.family(id)!.node, 0, &sb)
        return sb
    }

    private static func dump(_ n: Node, _ depth: Int, _ sb: inout String) {
        for c in n.children() where c.tag != "CHAN" {
            sb += String(repeating: "  ", count: depth) + c.tag + (c.value.isEmpty ? "" : " " + c.value) + "\n"
            dump(c, depth + 1, &sb)
        }
    }

    @Test func testFormShowsRecordedEventsAndOffersTheOthers() {
        fake.steps.append { _ in nil }
        run("edit @F1@")
        let form = fake.formsShown[0]
        XCTAssertTrue(form.jContains("""
            engagement.date:  1835
            engagement.place:
            marriage.date:    4 MAY 1836
            marriage.place:   Busseto

            divorce.date:
            divorce.place:
            divorced:         no

            census.date:      1838
            census.place:

            hidden:           no

            """), form)
        XCTAssertTrue(form.jContains("#   to add an event, add NAME.date: and NAME.place: lines for any of\n"
            + "#             banns, contract, licence, settlement, filing, annulment,\n"
            + "#             residence\n"), form)
    }

    @Test func testAPlainFamilyLooksAsBefore() {
        fake.steps.append { _ in nil }
        run("edit @F2@")
        let form = fake.formsShown[0]
        XCTAssertTrue(form.jContains("""
            marriage.date:    29 AUG 1859
            marriage.place:   Collonges
            marriage.2.date:  1860
            marriage.2.place:

            divorce.date:
            divorce.place:
            divorced:         no
            hidden:           no

            """), form)
    }

    @Test func testRarerEventsByAssignmentGoWhereProgramsPutThem() {
        let r = run("edit @F1@ banns=\"apr 1836\" banns.place=Busseto annulled=1840 residence=Milano")
        XCTAssertTrue(r.jContains("4 changes"), r)
        XCTAssertTrue(r.jContains("banns.date       (empty) → APR 1836"), r)
        XCTAssertTrue(r.jContains("residence.place  (empty) → Milano"), r)
        let rec = record("F1")
        XCTAssertTrue(rec.jStartsWith("HUSB @I1@\nWIFE @I2@\nENGA\n  DATE 1835\nMARB\n  DATE APR 1836\n  PLAC Busseto\nMARR\n"), rec)
        XCTAssertTrue(rec.jContains("ANUL\n  DATE 1840\n"), rec)
        XCTAssertTrue(rec.jContains("RESI\n  PLAC Milano\n"), rec)
    }

    @Test func testNumberedMarriagesChangeAndAdd() {
        let r = run("edit @F2@ marriage.2.place=Busseto marriage.3=1870")
        XCTAssertTrue(r.jContains("marriage.2.place  (empty) → Busseto"), r)
        XCTAssertTrue(r.jContains("marriage.3.date   (empty) → 1870"), r)
        let rec = record("F2")
        XCTAssertTrue(rec.jContains("MARR\n  DATE 1860\n  PLAC Busseto\n  SOUR @S1@\nMARR\n  DATE 1870\n"), rec)
        XCTAssertTrue(run("edit @F2@ marriage.5=1880").jContains("marriage.5: 3 recorded, so the next one is marriage.4"), out.string())
    }

    @Test func testAnEmptiedEventIsRemoved() {
        XCTAssertTrue(run("edit @F1@ census.date=").jContains("census.date  1838 → (removed)"), out.string())
        XCTAssertFalse(record("F1").jContains("CENS"), record("F1"))
        XCTAssertTrue(run("edit @F2@ marriage.2.date=").jContains("1 change"), out.string())
        XCTAssertTrue(record("F2").jContains("MARR Y\n  SOUR @S1@\n"), "its source is kept: " + record("F2"))
    }

    @Test func testEditorFormAddsAnEventAsANewLine() {
        fake.steps.append(then(Self.set("settlement.date", "1836"), Self.set("engagement.place", "Busseto")))
        let r = run("edit @F1@")
        XCTAssertTrue(r.jContains("2 changes"), r)
        let rec = record("F1")
        XCTAssertTrue(rec.jContains("ENGA\n  DATE 1835\n  PLAC Busseto\nMARS\n  DATE 1836\nMARR\n"), rec)
    }

    @Test func testFieldsOnTheWrongRecordPointTheWay() {
        XCTAssertTrue(run("edit @F1@ given=Peppino").jContains("given is a person field"), out.string())
        XCTAssertTrue(run("edit @I1@ engaged=1835").jContains("engaged is a family field: use: edit families/F… engaged=… (one of: F1, F2)"),
                      out.string())
        XCTAssertTrue(run("edit @I2@ banns.2.date=1836").jContains("banns.2.date is a family field: edit families/F1 banns.2.date=…"),
                      out.string())
        XCTAssertEqual(0, g.dirtyCount())
    }

    @Test func testTheHelpListsTheFamilyEvents() {
        let help = run("help edit")
        XCTAssertTrue(help.jContains("engagement, banns, contract, licence, settlement, filing, annulment,"), help)
    }
}
