import Foundation
import Testing
@testable import GedcomCore
@testable import GedcomShell

/// The second and later events and facts of a kind, as numbered fields:
/// `residence.2.place`, `occupation.2`. Port of Java's `NumberedEventsTest`.
@Suite final class NumberedEventsTests {
    static let TREE = """
        0 HEAD
        1 GEDC
        2 VERS 5.5.1
        0 @I1@ INDI
        1 NAME Ada /Byron/
        1 SEX F
        1 BIRT
        2 DATE 10 DEC 1815
        1 OCCU Mathematician
        1 OCCU Writer
        2 DATE 1843
        1 RESI
        2 DATE 1820
        2 PLAC London
        1 RESI
        2 DATE 1835
        2 PLAC Ockham
        1 RESI
        2 PLAC Horsley
        2 SOUR @S1@
        1 CENS
        2 DATE 1841
        1 NOTE Analyst.
        0 @S1@ SOUR
        1 TITL Letters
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

    /// The person's record below level 0, one `TAG value` per line, indented by level.
    private func record() -> String {
        var sb = ""
        Self.dump(g.person("I1")!.node, 0, &sb)
        return sb
    }

    private static func dump(_ n: Node, _ depth: Int, _ sb: inout String) {
        for c in n.children() where c.tag != "CHAN" {
            sb += String(repeating: "  ", count: depth) + c.tag + (c.value.isEmpty ? "" : " " + c.value) + "\n"
            dump(c, depth + 1, &sb)
        }
    }

    @Test func testFormNumbersTheLaterRecordsOfAKind() {
        fake.steps.append { _ in nil }
        run("edit")
        let form = fake.formsShown[0]
        XCTAssertTrue(form.jContains("""
            occupation:        Mathematician
            occupation.2:      Writer

            """), form)
        XCTAssertTrue(form.jContains("""
            residence.date:    1820
            residence.place:   London
            residence.2.date:  1835
            residence.2.place: Ockham
            residence.3.date:
            residence.3.place: Horsley

            """), form)
        XCTAssertFalse(form.jContains("census.2"), "a single census has no number")
        XCTAssertFalse(form.jContains("birth.2"), form)
    }

    @Test func testAssignmentsChangeTheSecondAndThird() {
        let r = run("edit residence.2.place=Paris residence.3.date=\"abt 1850\" occupation.2=Poet")
        XCTAssertTrue(r.jContains("Ada Byron  I1  3 changes"), r)
        XCTAssertTrue(r.jContains("residence.2.place  Ockham → Paris"), r)
        XCTAssertTrue(r.jContains("residence.3.date   (empty) → ABT 1850"), r)
        XCTAssertTrue(r.jContains("occupation.2       Writer → Poet"), r)
        let rec = record()
        XCTAssertTrue(rec.jContains("RESI\n  DATE 1835\n  PLAC Paris\nRESI\n  DATE ABT 1850\n  PLAC Horsley\n  SOUR @S1@\n"), rec)
        XCTAssertTrue(rec.jContains("OCCU Poet\n  DATE 1843\n"), rec)
        XCTAssertTrue(rec.jContains("RESI\n  DATE 1820\n  PLAC London\n"), "the first is untouched: " + rec)
    }

    @Test func testNumberOneIsThePlainField() {
        XCTAssertTrue(run("edit residence.1.place=Westminster").jContains("residence.place  London → Westminster"), out.string())
        XCTAssertTrue(run("edit residence.1.place=X residence.place=Y").jContains("given twice"), out.string())
    }

    @Test func testTheNextNumberAddsOneAfterTheOthers() {
        let r = run("edit census.2=1851 census.2.place=Ockham occupation.3=Translator")
        XCTAssertTrue(r.jContains("census.2.date   (empty) → 1851"), r)
        XCTAssertTrue(r.jContains("occupation.3    (empty) → Translator"), r)
        let rec = record()
        XCTAssertTrue(rec.jContains("CENS\n  DATE 1841\nCENS\n  DATE 1851\n  PLAC Ockham\n"), rec)
        XCTAssertTrue(rec.jContains("OCCU Writer\n  DATE 1843\nOCCU Translator\n"), rec)
    }

    @Test func testAGapInTheNumbersIsRefused() {
        let r = run("edit residence.5.place=Rome")
        XCTAssertTrue(r.jContains("residence.5: 3 recorded, so the next one is residence.4"), r)
        XCTAssertTrue(run("edit emigration.2=1850").jContains(
            "emigration.2: there is no emigration yet; set emigration.date or emigration.place first"), out.string())
        XCTAssertEqual(0, g.dirtyCount())
    }

    @Test func testAFirstAndASecondCanBeAddedTogether() {
        let r = run("edit emigration=1850 emigration.2=1860")
        XCTAssertTrue(r.jContains("2 changes"), r)
        let rec = record()
        XCTAssertTrue(rec.jContains("EMIG\n  DATE 1850\nEMIG\n  DATE 1860\n"), rec)
    }

    @Test func testEmptyingRemovesUnlessThereIsMoreToLose() {
        let r = run("edit residence.2.date= residence.2.place=")
        XCTAssertTrue(r.jContains("residence.2.date   1835 → (removed)"), r)
        var rec = record()
        XCTAssertFalse(rec.jContains("Ockham"), rec)
        XCTAssertTrue(rec.jContains("RESI\n  PLAC Horsley\n  SOUR @S1@\n"), "the third is now the second: " + rec)

        // its source is kept: the residence stays as RESI Y
        run("edit residence.2.place=")
        rec = record()
        XCTAssertTrue(rec.jContains("RESI Y\n  SOUR @S1@\n"), rec)

        // a fact with a date can be changed but not removed
        XCTAssertTrue(run("edit occupation.2=").jContains(
            "can't remove the occupation.2: it has a date, place, sources or notes"), out.string())
    }

    @Test func testEditorFormChangesAddsAndRemoves() {
        fake.steps.append(then(then(Self.set("residence.2.place", "Paris"), Self.set("residence.3.place", "")),
                               Self.set("occupation.3", "Translator")))
        let r = run("edit")
        XCTAssertTrue(r.jContains("3 changes"), r)
        let rec = record()
        XCTAssertTrue(rec.jContains("PLAC Paris"), rec)
        XCTAssertTrue(rec.jContains("RESI Y\n  SOUR @S1@\n"), rec)
        XCTAssertTrue(rec.jContains("OCCU Translator"), rec)
    }

    @Test func testUntouchedNumberedLinesChangeNothing() {
        fake.steps.append(Self.set("given", "Augusta Ada"))
        let r = run("edit")
        XCTAssertTrue(r.jContains("1 change"), r)
    }

    @Test func testAChangeMadeElsewhereWhileTheFormIsOutIsAConflict() {
        let g = self.g!
        fake.steps.append { form in
            // another front end moves the second residence meanwhile
            g.person("I1")!.node.children().filter { $0.tag == "RESI" }[1].first("PLAC")!.setValue("Bath")
            return Self.set("residence.2.place", "Paris")(form)
        }
        fake.steps.append { $0 } // saved again as it is: the user's value wins
        let r = run("edit")
        XCTAssertTrue(fake.formsShown[1].jContains("residence.2.place is now 'Bath' (was 'Ockham')"), fake.formsShown[1])
        XCTAssertTrue(r.jContains("residence.2.place  Bath → Paris"), r)
    }

    @Test func testBadDatesNameTheNumberedField() {
        XCTAssertTrue(run("edit residence.2.date=\"31 feb 1835\"").jContains("residence.2.date: day 31 is out of range for FEB"),
                      out.string())
    }

    @Test func testHelpExplainsTheNumbers() {
        XCTAssertTrue(run("help edit").jContains("residence.2.date the second's"), out.string())
    }
}
