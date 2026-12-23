import Foundation
import Testing
@testable import GedcomCore
@testable import GedcomShell

/// GEDCOM's generic events and facts (`EVEN`, `FACT`), which name
/// themselves in a `TYPE`: `event.type`, `event.date`, `fact.type`, `fact`.
/// Port of Java's `TypedEventsTest`.
@Suite final class TypedEventsTests {
    static let TREE = """
        0 HEAD
        1 GEDC
        2 VERS 5.5.1
        0 @I1@ INDI
        1 NAME Ada /Byron/
        1 SEX F
        1 BIRT
        2 DATE 10 DEC 1815
        1 EVEN
        2 TYPE First communion
        2 DATE 1827
        1 EVEN
        2 TYPE Presentation at court
        2 DATE 1833
        2 SOUR @S1@
        1 DEAT
        2 DATE 27 NOV 1852
        1 FACT Grey
        2 TYPE Eye colour
        1 FAMS @F1@
        0 @I2@ INDI
        1 NAME William /King/
        1 SEX M
        1 FAMS @F1@
        0 @F1@ FAM
        1 HUSB @I2@
        1 WIFE @I1@
        1 MARR
        2 DATE 8 JUL 1835
        0 @S1@ SOUR
        1 TITL Court circular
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

    /// The record below level 0, one `TAG value` per line, indented by level.
    private func record(_ id: String) -> String {
        var sb = ""
        Self.dump(id.hasPrefix("F") ? g.family(id)!.node : g.person(id)!.node, 0, &sb)
        return sb
    }

    private static func dump(_ n: Node, _ depth: Int, _ sb: inout String) {
        for c in n.children() where c.tag != "CHAN" {
            sb += String(repeating: "  ", count: depth) + c.tag + (c.value.isEmpty ? "" : " " + c.value) + "\n"
            dump(c, depth + 1, &sb)
        }
    }

    @Test func testFormShowsTypedEventsAndFactsNumbered() {
        fake.steps.append { _ in nil }
        run("edit")
        let form = fake.formsShown[0]
        XCTAssertTrue(form.jContains("""
                event.type:      First communion
                event.date:      1827
                event.place:
                event.2.type:    Presentation at court
                event.2.date:    1833
                event.2.place:

                """), form)
        XCTAssertTrue(form.jContains("""
                fact.type:       Eye colour
                fact:            Grey

                """), form)
        XCTAssertFalse(form.jContains("for any other event"), form)
        XCTAssertFalse(form.jContains("for any other fact"), form)
        XCTAssertFalse(form.jContains("lines for any of\n#             event"), form)
    }

    @Test func testFormSaysHowToAddTheFirst() {
        fake.steps.append { _ in nil }
        run("edit @I2@")
        let form = fake.formsShown[0]
        XCTAssertTrue(form.jContains("#   for any other event, add event.type:, event.date: and event.place: lines\n"
                + "#   for any other fact, add fact.type: and fact: lines\n"), form)
        XCTAssertFalse(form.jContains("\nevent.date:"), form)
        XCTAssertTrue(form.jContains("title, nationality\n#   for any other event"), "not in the lists: " + form)
    }

    @Test func testAssignmentsEditAndAdd() {
        let r = run("edit event.2.place=London fact.2.type=Height fact.2=\"5 ft 6\" event.3.type=Marriage event.3=1835")
        XCTAssertTrue(r.jContains("event.2.place  (empty) → London"), r)
        XCTAssertTrue(r.jContains("fact.2         (empty) → 5 ft 6"), r)
        XCTAssertTrue(r.jContains("event.3.type   (empty) → Marriage"), r)
        let rec = record("I1")
        XCTAssertTrue(rec.jContains("""
                EVEN
                  TYPE Presentation at court
                  DATE 1833
                  PLAC London
                  SOUR @S1@
                EVEN
                  TYPE Marriage
                  DATE 1835
                DEAT

                """), rec)
        XCTAssertTrue(rec.jContains("FACT Grey\n  TYPE Eye colour\nFACT 5 ft 6\n  TYPE Height\nFAMS @F1@\n"), rec)
    }

    @Test func testTheFirstOfAKindIsAddedFromPlainFields() {
        let r = run("edit @I2@ event.type=Knighthood even=1838 fact.type=Seat fact=\"Ockham Park\"")
        XCTAssertTrue(r.jContains("4 changes"), r)
        let rec = record("I2")
        XCTAssertTrue(rec.jContains("EVEN\n  TYPE Knighthood\n  DATE 1838\n"), rec)
        XCTAssertTrue(rec.jContains("FACT Ockham Park\n  TYPE Seat\n"), rec)
    }

    @Test func testATypeIsNeeded() {
        XCTAssertTrue(run("edit @I2@ event.date=1838").jContains("event: an event needs a type, such as 'First communion'; set event.type"), out.string())
        XCTAssertTrue(run("edit @I2@ fact=Tall").jContains("fact: a fact needs a type, such as 'Eye colour'; set fact.type"), out.string())
        XCTAssertTrue(run("edit event.3.date=1840").jContains("event.3: an event needs a type"), out.string())
        XCTAssertTrue(run("edit event.type=").jContains("event: an event needs a type"), out.string())
        XCTAssertTrue(run("edit fact=").jContains("fact: a fact needs a value as well as a type; to remove it, empty fact.type too"), out.string())
        XCTAssertTrue(run("edit @I2@ event.2.type=Knighthood").jContains("there is no event yet; set event.type and event.date first"), out.string())
        XCTAssertFalse(record("I2").jContains("EVEN"), record("I2"))
    }

    @Test func testEmptyingAllOfOneRemovesIt() {
        let r = run("edit event.type= event.date= fact.type= fact=")
        XCTAssertTrue(r.jContains("event.type   First communion → (removed)"), r)
        let rec = record("I1")
        XCTAssertFalse(rec.jContains("First communion"), rec)
        XCTAssertFalse(rec.jContains("FACT"), rec)
        XCTAssertTrue(rec.jContains("Presentation at court"), rec)
        XCTAssertTrue(run("edit event.type= event.date=").jContains("can't remove the event: it has sources or notes"), out.string())
    }

    @Test func testFamiliesHaveThemToo() {
        let r = run("edit @F1@ event.type=\"Separation\" event.date=1850 fact.type=Settlement fact=Generous")
        XCTAssertTrue(r.jContains("4 changes"), r)
        XCTAssertTrue(record("F1").jContains("MARR\n  DATE 8 JUL 1835\nEVEN\n  TYPE Separation\n  DATE 1850\nFACT Generous\n  TYPE Settlement\n"), record("F1"))
        XCTAssertTrue(run("edit @F1@ event.2.type=Reunion event.2.date=1851").jContains("event.2.date  (empty) → 1851"), out.string())
        fake.steps.append { _ in nil }
        run("edit @F1@")
        XCTAssertTrue(fake.formsShown.last!.jContains("""
                event.type:      Separation
                event.date:      1850
                event.place:
                event.2.type:    Reunion
                event.2.date:    1851
                event.2.place:
                fact.type:       Settlement
                fact:            Generous

                """), fake.formsShown.last!)
    }

    @Test func testEditorFormAddsOneAsNewLines() {
        fake.steps.append(then(Self.set("event.type", "Knighthood"), Self.set("event.date", "1838")))
        let r = run("edit @I2@")
        XCTAssertTrue(r.jContains("2 changes"), r)
        XCTAssertTrue(record("I2").jContains("EVEN\n  TYPE Knighthood\n  DATE 1838\n"), record("I2"))
    }
}
