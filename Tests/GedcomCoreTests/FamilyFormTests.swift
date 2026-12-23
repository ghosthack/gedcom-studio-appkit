import Foundation
import Testing
@testable import GedcomCore

/// Port of `FamilyFormTest`: the family form's `hidden` field, `1 _HIDE Y` on the FAM record.
@Suite final class FamilyFormTests {
    typealias Field = FamilyForm.Field

    private var dir: String!

    init() { dir = tempDir() }
    deinit { try? FileManager.default.removeItem(atPath: dir) }

    private static let HIDE_DECL = "2 TAG _HIDE https://github.com/ghosthack/gedcom-studio#hidden-families"

    @discardableResult
    private func hide(_ g: Genealogy, _ id: String, _ value: String) throws -> [FamilyForm.Change] {
        let f = g.family(id)!
        let changes = try FamilyForm.diff(f, [.HIDDEN: value], g.isGedcom7())
        if !changes.isEmpty { FamilyForm.apply(g, f, changes) }
        return changes
    }

    private func record(_ g: Genealogy, _ id: String) -> String { g.family(id)!.node.toString() }

    private func count(_ text: String, _ line: String) -> Int {
        text.components(separatedBy: "\n").filter { $0 == line }.count
    }

    private func hidden(_ g: Genealogy, _ id: String) -> String { FamilyForm.values(g.family(id)!)[.HIDDEN]! }

    @Test func testValuesReadTheHideLine() {
        let g = Genealogy.of("""
            0 HEAD
            1 GEDC
            2 VERS 5.5.1
            0 @F1@ FAM
            0 @F2@ FAM
            1 _HIDE Y
            0 @F3@ FAM
            1 _HIDE y
            0 @F4@ FAM
            1 _HIDE N
            0 TRLR

            """)
        XCTAssertEqual("no", hidden(g, "F1"))
        XCTAssertEqual("yes", hidden(g, "F2"))
        XCTAssertEqual("yes", hidden(g, "F3"), "any case")
        XCTAssertEqual("no", hidden(g, "F4"))
        XCTAssertEqual(["marriage.date", "marriage.place", "divorce.date", "divorce.place", "divorced", "hidden"],
                       FamilyForm.values(g.family("F1")!).filter { !$0.0.isExtra() }.map { $0.0.key })
    }

    @Test func testParseAcceptsAliases() {
        for name in ["hidden", "HIDDEN", "hide", "_hide"] {
            XCTAssertEqual(Field.HIDDEN, FamilyForm.Field.parse(name), name)
        }
    }

    @Test func testDiffValidatesYesOrNo() throws {
        let g = Fixtures.cousins()
        let f = g.family("F2")!
        XCTAssertThrowsError(try FamilyForm.diff(f, [.HIDDEN: "maybe"], false)) { e in
            XCTAssertEqual("hidden must be yes or no, not 'maybe'", (e as! IllegalArgumentException).message)
        }
        XCTAssertEqual([FamilyForm.Change(.HIDDEN, "no", "yes")], try FamilyForm.diff(f, [.HIDDEN: "Y"], false))
        XCTAssertTrue(try FamilyForm.diff(f, [.HIDDEN: "no"], false).isEmpty)
    }

    @Test func testApplyWritesTheLineLastAndRemovesIt() throws {
        let g = Fixtures.cousins()
        try hide(g, "F2", "yes")
        let rec = record(g, "F2")
        XCTAssertTrue(rec.hasSuffix("1 _HIDE Y\n"), rec)
        XCTAssertTrue(g.family("F2")!.hidden())
        XCTAssertTrue(try hide(g, "F2", "yes").isEmpty, "already hidden")
        XCTAssertEqual(1, count(record(g, "F2"), "1 _HIDE Y"))
        try hide(g, "F2", "no")
        XCTAssertFalse(record(g, "F2").contains("_HIDE"))
        XCTAssertFalse(g.render().contains("SCHMA"), "a 5.5.1 header is left alone")
    }

    @Test func testTheLineGoesBeforeChanAndEveryOneIsRemoved() throws {
        let g = Genealogy.of("""
            0 HEAD
            1 GEDC
            2 VERS 5.5.1
            0 @F1@ FAM
            1 NOTE x
            1 CHAN
            2 DATE 1 JAN 2000
            0 @F2@ FAM
            1 _HIDE N
            1 NOTE y
            1 _HIDE Y
            0 @F3@ FAM
            1 _HIDE n
            1 NOTE z
            0 TRLR

            """)
        try hide(g, "F1", "yes")
        XCTAssertTrue(record(g, "F1").hasPrefix("0 @F1@ FAM\n1 NOTE x\n1 _HIDE Y\n1 CHAN\n2 DATE "), record(g, "F1"))
        try hide(g, "F2", "no")
        XCTAssertEqual("0 @F2@ FAM\n1 NOTE y\n", record(g, "F2"))
        try hide(g, "F3", "yes")
        XCTAssertEqual("0 @F3@ FAM\n1 _HIDE Y\n1 NOTE z\n", record(g, "F3"), "the line there is set, not another added")
    }

    @Test func testALowercaseYIsKeptUntilTheValueChanges() throws {
        let g = Genealogy.of("""
            0 HEAD
            1 GEDC
            2 VERS 5.5.1
            0 @F1@ FAM
            1 _HIDE y
            0 TRLR

            """)
        XCTAssertTrue(try hide(g, "F1", "yes").isEmpty)
        XCTAssertFalse(g.isDirty())
        XCTAssertTrue(g.render().contains("1 _HIDE y\n"))
    }

    @Test func testRenderShowsTheField() throws {
        let g = Fixtures.cousins()
        let form = FamilyForm.render(g, g.family("F2")!, nil)
        XCTAssertTrue(form.contains("""
            #   divorced  yes or no; a divorce date or place implies yes
            #   hidden    yes or no; yes hides the family on person pages (saved as _HIDE Y)

            """), form)
        XCTAssertTrue(form.hasSuffix("divorced:        no\nhidden:          no\n"), form)
        try hide(g, "F2", "yes")
        XCTAssertTrue(FamilyForm.render(g, g.family("F2")!, nil).hasSuffix("hidden:          yes\n"))
    }

    @Test func testTheEditedFormHidesTheFamily() throws {
        let g = Fixtures.cousins()
        let f = g.family("F2")!
        let form = FamilyForm.render(g, f, nil).replacingOccurrences(of: "hidden:          no", with: "hidden: yes")
        let changes = try FamilyForm.diffForm(f, form, false)
        XCTAssertEqual([FamilyForm.Change(.HIDDEN, "no", "yes")], changes)
        FamilyForm.apply(g, f, changes)
        XCTAssertTrue(g.family("F2")!.hidden())
    }

    @Test func testASaveRoundTrips() throws {
        let file = dir + "/t.ged"
        writeFile(file, Fixtures.COUSINS)
        let g = try Genealogy.load(file)
        try hide(g, "F2", "yes")
        try g.save(file)
        let before = Fixtures.COUSINS.components(separatedBy: "\n").filter { !$0.isEmpty }
        let after = readFile(file).components(separatedBy: "\n").filter { !$0.isEmpty }
        var added = after
        for line in before { if let i = added.firstIndex(of: line) { added.remove(at: i) } }
        XCTAssertEqual(["1 _HIDE Y"], added)
        XCTAssertEqual(before.count + 1, after.count)

        let again = try Genealogy.load(file)
        XCTAssertTrue(again.family("F2")!.hidden())
        XCTAssertFalse(again.family("F1")!.hidden())
        try hide(again, "F2", "no")
        try again.save(file)
        XCTAssertEqual(Fixtures.COUSINS, readFile(file))
    }

    @Test func testGedcom7DeclaresTheTagOnce() throws {
        let file = dir + "/g7.ged"
        writeBytes(file, Fixtures.bytes("gedcom7.ged"))
        let g = try Genealogy.load(file)
        try hide(g, "F1", "yes")
        try hide(g, "F2", "yes")
        try hide(g, "F1", "no")
        try hide(g, "F1", "yes")
        try g.save(file)
        let text = readFile(file)
        XCTAssertTrue(text.hasPrefix("0 HEAD\n1 GEDC\n2 VERS 7.0\n1 SCHMA\n" + FamilyFormTests.HIDE_DECL + "\n1 SOUR"), text)
        XCTAssertEqual(1, count(text, FamilyFormTests.HIDE_DECL))
        XCTAssertEqual(2, count(text, "1 _HIDE Y"))
        let again = try Genealogy.load(file)
        try hide(again, "F2", "no")
        try hide(again, "F2", "yes")
        try again.save(file)
        XCTAssertEqual(1, count(readFile(file), FamilyFormTests.HIDE_DECL), "not declared again")
    }

    @Test func testGedcom7AddsToAnExistingSchema() throws {
        let g = Genealogy.of("""
            0 HEAD
            1 GEDC
            2 VERS 7.0
            1 SCHMA
            2 TAG _FOO https://example.com/foo
            1 SOUR x
            0 @F1@ FAM
            0 @F2@ FAM
            0 TRLR

            """)
        try hide(g, "F1", "yes")
        XCTAssertTrue(g.render().hasPrefix("""
            0 HEAD
            1 GEDC
            2 VERS 7.0
            1 SCHMA
            2 TAG _FOO https://example.com/foo
            \(FamilyFormTests.HIDE_DECL)
            1 SOUR x

            """), g.render())

        let declared = Genealogy.of("""
            0 HEAD
            1 GEDC
            2 VERS 7.0
            1 SCHMA
            2 TAG _HIDE https://example.com/elsewhere
            0 @F1@ FAM
            0 TRLR

            """)
        try hide(declared, "F1", "yes")
        XCTAssertEqual(1, declared.render().components(separatedBy: "\n").filter { $0.hasPrefix("2 TAG _HIDE") }.count,
                       "never declared twice")
        XCTAssertTrue(declared.render().contains("1 _HIDE Y\n"))
    }
}
