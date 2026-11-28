import Foundation
import Testing
@testable import GedcomCore
@testable import GedcomShell

/// Rewrites a form's `field:` line.
func setField(_ field: String, _ value: String) -> (String) -> String? {
    { form in form.jReplaceAll("(?m)^" + field.jReplace(".", "\\.") + ":.*$", field + ": " + value) }
}

func then(_ a: @escaping (String) -> String?, _ b: @escaping (String) -> String?) -> (String) -> String? {
    { a($0).flatMap(b) }
}

/// An editor that runs queued steps: each rewrites the form, or returns nil to cancel.
final class FakeEditor: @unchecked Sendable {
    var steps: [(String) -> String?] = []
    var formsShown: [String] = []

    var editor: Editor {
        Editor { file in
            let text = readFile(file)
            self.formsShown.append(text)
            guard let edited = self.steps.removeFirst()(text) else { return false }
            writeFile(file, edited)
            return true
        }
    }
}

@Suite final class EditShellTests {
    let dir = tempDir()
    let out = OutputBuffer()
    let err = OutputBuffer()
    let fake = FakeEditor()
    var g: Genealogy!
    var shell: Shell!

    private func load(_ genealogy: Genealogy) {
        g = genealogy
        shell = makeShell(g, "I9", out, err, editor: fake.editor)
    }

    @discardableResult
    private func run(_ line: String) -> String {
        out.reset()
        err.reset()
        shell.execute(line)
        return out.string() + err.string()
    }

    @Test func testAssignmentsEditAndRefreshTheView() {
        load(Fixtures.cousins())
        let r = run("edit sex=M given=Elio birthplace=\"Roma, Italia\"")
        XCTAssertTrue(r.jContains("Elio Rossi  I9  3 changes"), r)
        XCTAssertTrue(r.jContains("sex          F → M"), r)
        XCTAssertTrue(r.jContains("birth.place  (empty) → Roma, Italia"), r)
        XCTAssertTrue(r.jContains("unsaved"), r)
        XCTAssertTrue(shell.prompt().jStartsWith("Elio Rossi I9 *"), shell.prompt())
        XCTAssertTrue(run("show").jContains("Born            7 JAN 1910, Roma, Italia"))
        XCTAssertTrue(run("cd father; ls").jContains("son"), "relatives see the new sex")
        XCTAssertTrue(run("find elio").jContains("1 match"))
    }

    @Test func testEditorFlowAppliesTheForm() {
        load(Fixtures.cousins())
        fake.steps.append(then(setField("death.place", "Milano"), setField("surname", "Rossi-Verdi")))
        let r = run("edit")
        XCTAssertTrue(fake.formsShown[0].jContains("given:           Elena"), fake.formsShown[0])
        XCTAssertTrue(r.jContains("Elena Rossi-Verdi  I9  2 changes"), r)
        XCTAssertEqual("Milano", g.person("I9")!.event("DEAT")!.place)
    }

    @Test func testInvalidInputReopensFormWithError() {
        load(Fixtures.cousins())
        fake.steps.append(setField("birth.date", "31 FEB 1910"))
        fake.steps.append(setField("birth.date", "1910-01-08"))
        let r = run("edit")
        XCTAssertEqual(2, fake.formsShown.count)
        XCTAssertTrue(fake.formsShown[1].jStartsWith("# ERROR: birth.date: day 31 is out of range for FEB"), fake.formsShown[1])
        XCTAssertTrue(r.jContains("birth.date   7 JAN 1910 → 8 JAN 1910"), r)
    }

    @Test func testReopenedFormKeepsWhatWasTyped() {
        load(Fixtures.cousins())
        fake.steps.append(then(setField("surname", "Rossi-Verdi"), setField("birth.date", "31 FEB 1910")))
        fake.steps.append(setField("birth.date", "31 APR 1910")) // wrong again: the banner is replaced, not stacked
        fake.steps.append(setField("birth.date", "8 JAN 1910"))
        let r = run("edit")
        XCTAssertEqual(3, fake.formsShown.count)
        XCTAssertTrue(fake.formsShown[1].jContains("surname: Rossi-Verdi"), fake.formsShown[1])
        XCTAssertTrue(fake.formsShown[1].jContains("birth.date: 31 FEB 1910"), fake.formsShown[1])
        XCTAssertTrue(fake.formsShown[2].jStartsWith("# ERROR: birth.date: day 31 is out of range for APR"), fake.formsShown[2])
        XCTAssertEqual(1, fake.formsShown[2].jSplit("# ERROR:", limit: -1).count - 1, fake.formsShown[2])
        XCTAssertTrue(r.jContains("Elena Rossi-Verdi  I9  2 changes"), r)
    }

    @Test func testSaveDoesNotReplaceAnotherFileUnasked() throws {
        let file = dir + "/tree.ged"
        writeFile(file, Fixtures.COUSINS)
        let other = dir + "/notes.txt"
        writeFile(other, "precious")
        load(try Genealogy.load(file))
        XCTAssertTrue(run("save " + other).jContains("already exists"))
        XCTAssertEqual("precious", readFile(other))
        XCTAssertTrue(run("save -f " + other).jContains("saved"))
        XCTAssertEqual(Fixtures.COUSINS, readFile(other))
        XCTAssertTrue(run("save " + file).jContains("saved"), "the file it was opened from is not 'another file'")
    }

    @Test func testFirstPersonInAnEmptyFileGetsHeaderAndTrailer() throws {
        let file = dir + "/new.ged"
        writeFile(file, "")
        g = try Genealogy.load(file)
        shell = makeShell(g, nil, out, err)
        XCTAssertTrue(run("add person \"Ana /Ruiz/\"; save").jContains("saved"))
        let text = readFile(file)
        XCTAssertTrue(text.jStartsWith("0 HEAD\n1 GEDC\n2 VERS 5.5.1\n2 FORM LINEAGE-LINKED\n1 CHAR UTF-8\n0 @I1@ INDI\n"), text)
        XCTAssertTrue(text.jEndsWith("1 SEX U\n0 TRLR\n"), text)
        let again = try Genealogy.load(file)
        XCTAssertEqual(1, again.people().count)
        XCTAssertTrue(again.warnings().isEmpty, "\(again.warnings())")
        XCTAssertEqual("5.5.1", again.gedcomVersion())
    }

    @Test func testCancellingChangesNothing() {
        load(Fixtures.cousins())
        fake.steps.append { _ in nil }   // :cq
        XCTAssertTrue(run("edit").jContains("cancelled"))
        fake.steps.append { $0 }         // :wq without changes
        XCTAssertTrue(run("edit mother").jContains("cancelled"))
        XCTAssertFalse(g.isDirty())
    }

    @Test func testErrorsAndLimits() {
        load(Fixtures.cousins())
        XCTAssertTrue(run("edit children").jContains("only people and families can be edited"))
        XCTAssertTrue(run("edit colour=red").jContains("unknown field 'colour'"))
        XCTAssertTrue(run("edit born=yesterday").jContains("is not a GEDCOM date"))
        XCTAssertTrue(run("edit sex=F").jContains("no changes"))
        XCTAssertTrue(run("save").jContains("no file to save to"), "in-memory trees have no source file")
    }

    @Test func testExitGuardsUnsavedEdits() throws {
        let file = dir + "/t.ged"
        writeFile(file, Fixtures.COUSINS)
        load(try Genealogy.load(file))
        run("edit died=1990")
        XCTAssertTrue(run("exit").jContains("unsaved record(s)"))
        XCTAssertTrue(run("save").jContains("saved"))
        XCTAssertFalse(g.isDirty())
        XCTAssertTrue(readFile(file).jContains("1 DEAT\n2 DATE 1990\n"))
    }

    // ---- the rarer events and attributes ----------------------------------

    @Test func testRarerEventsByAssignment() {
        load(Fixtures.cousins())
        var r = run("edit census.date=1881 census.place=London emigrated=1890 religion=Methodist")
        XCTAssertTrue(r.jContains("Elena Rossi  I9  4 changes"), r)
        XCTAssertTrue(r.jContains("census.place     (empty) → London"), r)
        XCTAssertTrue(r.jContains("emigration.date  (empty) → 1890"), r)
        let show = run("show")
        XCTAssertTrue(show.jContains("Census          1881, London"), show)
        XCTAssertTrue(show.jContains("Religion        Methodist"), show)
        r = run("edit cremated=1990")
        XCTAssertTrue(r.jContains("cremation.date  (empty) → 1990"), r)
        XCTAssertTrue(run("edit deceased=no").jContains("cremation date or place is given"))
    }

    @Test func testRarerEventsInTheEditor() {
        load(Fixtures.cousins())
        fake.steps.append { $0 + "naturalisation.date: 1 mar 1935\nnationality: Italian\n" }
        let r = run("edit")
        XCTAssertFalse(fake.formsShown[0].jContains("\nnaturalisation.date:"), fake.formsShown[0])
        XCTAssertTrue(fake.formsShown[0].jContains("naturalisation"), "offered in a comment")
        XCTAssertTrue(r.jContains("naturalisation.date  (empty) → 1 MAR 1935"), r)

        fake.steps.append(setField("naturalisation.place", "Roma"))
        run("edit")
        XCTAssertTrue(fake.formsShown[1].jContains("\nnaturalisation.date:  1 MAR 1935\n"), fake.formsShown[1])
        XCTAssertTrue(fake.formsShown[1].jContains("\nnationality:          Italian\n"), fake.formsShown[1])
        XCTAssertTrue(g.render().jContains("1 NATU\n2 DATE 1 MAR 1935\n2 PLAC Roma\n"), g.render())
    }

    @Test func testAddTakesTheRarerFieldsToo() {
        load(Fixtures.cousins())
        let r = run("add child \"Bea Rossi\" emigrated=1960 religion=Catholic")
        XCTAssertTrue(r.jContains("emigration.date: 1960 · religion: Catholic"), r)
        XCTAssertTrue(run("help edit").jContains("More events, each as NAME.date and NAME.place"))
    }

    @Test func testAliasesForVimFingers() {
        load(Fixtures.cousins())
        XCTAssertTrue(run("vi sex=M").jContains("1 change"))
        XCTAssertTrue(run("help edit").jStartsWith("edit [PATH]"))
    }

    // ---- families ---------------------------------------------------------

    @Test func testFamilyMarriageByAssignment() {
        load(Fixtures.cousins())
        let r = run("edit @F4@ married=\"12 jun 1935\" marriage.place=Roma")
        XCTAssertTrue(r.jContains("Luca Rossi & Sofia Verdi  F4  2 changes"), r)
        XCTAssertTrue(r.jContains("marriage.date   (empty) → 12 JUN 1935"), r)
        XCTAssertTrue(g.render().jContains("1 WIFE @I8@\n1 MARR\n2 DATE 12 JUN 1935\n2 PLAC Roma\n1 CHIL @I9@\n"), g.render())
        XCTAssertTrue(shell.prompt().jContains("*"))
        run("edit @F4@ married= marriage.place=")
        XCTAssertFalse(g.render().jContains("@F4@ FAM\n1 HUSB @I7@\n1 WIFE @I8@\n1 MARR"), "an emptied marriage is removed")
    }

    @Test func testDivorceIsKeptConsistent() {
        load(Fixtures.cousins())
        run("edit @F1@ divorce=1860")
        XCTAssertTrue(g.render().jContains("1 MARR\n2 DATE 1848\n1 DIV\n2 DATE 1860\n"), g.render())
        XCTAssertTrue(run("edit @F1@ divorced=no divorce.date=1861").jContains("divorced is 'no' but a divorce date"))
        XCTAssertTrue(run("edit @F1@ divorced=no").jContains("clear them too: divorce.date="), "dates aren't dropped silently")
        run("edit @F1@ divorced=no divorce.date=")
        XCTAssertFalse(g.render().jContains("1 DIV"))
        run("edit @F1@ divorced=yes")
        XCTAssertTrue(g.render().jContains("1 DIV Y\n"), "divorced, details unknown")
    }

    @Test func testHiddenFamily() {
        load(Fixtures.cousins())
        let r = run("edit @F2@ hidden=yes")
        XCTAssertTrue(r.jContains("hidden") && r.jContains("no → yes"), r)
        XCTAssertTrue(g.render().jContains("1 CHIL @I7@\n1 _HIDE Y\n0 @F3@ FAM"), g.render())
        XCTAssertTrue(run("edit @F2@ hide=y").jContains("no changes"))
        XCTAssertTrue(run("edit @F2@ hidden=sometimes").jContains("hidden must be yes or no, not 'sometimes'"))
        XCTAssertTrue(run("ls /families").jContains("F2"), "still listed")
        run("edit @F2@ hidden=no")
        XCTAssertFalse(g.render().jContains("_HIDE"))
        let help = run("help edit")
        XCTAssertTrue(help.jContains("  edit @F2@ divorced=yes hidden=yes\n"), help)
        XCTAssertTrue(help.jContains("divorce, divorceplace, hide\n"), help)
    }

    @Test func testFamilyFormInTheEditor() {
        load(Fixtures.cousins())
        fake.steps.append(then(setField("marriage.date", "1934-05-02"), setField("marriage.place", "Genova")))
        let r = run("cd father; edit families/F4")
        let form = fake.formsShown[0]
        XCTAssertTrue(form.jContains("#   husband   I7  Luca Rossi"), form)
        XCTAssertTrue(form.jContains("#   child     I9  Elena Rossi"), form)
        XCTAssertTrue(form.jContains("\nmarriage.date:\n"), form)
        XCTAssertTrue(r.jContains("marriage.date   (empty) → 2 MAY 1934"), r)
        XCTAssertEqual("Genova", g.family("F4")!.event("MARR")!.place)
    }

    @Test func testFieldsOnTheWrongKindOfRecordPointTheWay() {
        load(Fixtures.cousins())
        XCTAssertTrue(run("edit married=1930").jContains("married is a family field: and Elena Rossi has no family as a partner"))
        XCTAssertTrue(run("cd father; edit married=1930").jContains("married is a family field: edit families/F4 married=…"))
        XCTAssertTrue(run("edit @F4@ born=1900").jContains("born is a person field"))
        XCTAssertFalse(g.isDirty())
    }

    @Test func testFamilyEditSavesOnlyItsOwnLines() throws {
        let file = dir + "/t.ged"
        writeFile(file, Fixtures.COUSINS)
        load(try Genealogy.load(file))
        run("edit @F2@ wed=1840; save")
        let before = Fixtures.COUSINS.jLines()
        let after = readFile(file).jLines()
        var added = after
        for l in before { if let i = added.firstIndex(of: l) { added.remove(at: i) } }
        XCTAssertEqual(["1 MARR", "2 DATE 1840"], added)
        XCTAssertEqual(before.count + 2, after.count)
    }
}

/// The `CHAN` stamp an edit leaves, and what a file with a repeated id is told.
@Suite final class ChangeStampTests {
    private static func file(_ version: String) -> String {
        "0 HEAD\n1 GEDC\n2 VERS " + version + "\n0 @I1@ INDI\n1 NAME Ana /Paz/\n1 CHAN\n2 DATE 1 JAN 2000\n3 TIME 10:00:00\n0 TRLR\n"
    }

    private static func stampAfterEdit(_ version: String) -> String {
        let g = Genealogy.of(file(version))
        makeShell(g, "I1", OutputBuffer()).execute("edit sex=F")
        return g.person("I1")!.node.first("CHAN")!.toString()
    }

    @Test func testGedcom7StampsAreUtcAndSaySo() {
        let chan = ChangeStampTests.stampAfterEdit("7.0")
        XCTAssertTrue(chan.jMatches("1 CHAN\n2 DATE \\d{1,2} [A-Z]{3} \\d{4}\n3 TIME \\d\\d:\\d\\d:\\d\\dZ\n"), chan)
        let hour = Int(chan.jReplaceFirst("(?s).*TIME (\\d\\d).*", "$1"))!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let utc = cal.component(.hour, from: Date())
        XCTAssertTrue(hour == utc || hour == (utc + 23) % 24, "UTC hour, allowing for the hour turning: " + chan)
    }

    @Test func testOlderFilesKeepLocalTimeWithNoMark() {
        let chan = ChangeStampTests.stampAfterEdit("5.5.1")
        XCTAssertTrue(chan.jMatches("1 CHAN\n2 DATE \\d{1,2} [A-Z]{3} \\d{4}\n3 TIME \\d\\d:\\d\\d:\\d\\d\n"), chan)
    }

    private static let REPEATED = """
        0 HEAD
        0 @I1@ INDI
        1 NAME A /One/
        1 FAMS @F1@

        0 @I1@ INDI
        1 NAME B /Two/
        1 SEX F
        0 @I2@ INDI
        1 NAME C /Three/
        0 @F1@ FAM
        1 HUSB @I1@
        0 @F1@ FAM
        1 WIFE @I2@
        0 @N1@ NOTE first
        0 @N1@ NOTE second
        0 TRLR

        """

    @Test func testARepeatedIdIsReadUnderTheNextFreeOne() {
        let g = Genealogy.of(ChangeStampTests.REPEATED)
        XCTAssertEqual([
            "duplicate id @I1@: the record at line 6 is read as @I3@ (the first is at line 2) and is saved under that id once edited",
            "duplicate id @F1@: the record at line 13 is read as @F2@ (the first is at line 11) and is saved under that id once edited",
            "duplicate id @N1@: the record at line 16 is read as @N2@ (the first is at line 15)"], g.warnings())
        XCTAssertEqual("A One", g.person("I1")!.name.full())
        XCTAssertEqual("B Two", g.person("I3")!.name.full())
        XCTAssertEqual("@I2@", g.family("F2")!.wife)
        XCTAssertEqual(ChangeStampTests.REPEATED, g.render(), "nothing changes in the file until it is edited")
    }

    @Test func testEditingItWritesItUnderItsNewId() {
        let g = Genealogy.of(ChangeStampTests.REPEATED)
        let shell = makeShell(g, "I1", OutputBuffer())
        XCTAssertTrue(shell.execute("cd two; edit born=1900; link I3 /families/F2/children"))
        XCTAssertEqual(ChangeStampTests.REPEATED
            .jReplace("0 @I1@ INDI\n1 NAME B /Two/\n1 SEX F\n", "0 @I3@ INDI\n1 NAME B /Two/\n1 SEX F\n1 BIRT\n2 DATE 1900\n1 FAMC @F2@\n")
            .jReplace("0 @F1@ FAM\n1 WIFE @I2@\n", "0 @F2@ FAM\n1 WIFE @I2@\n1 CHIL @I3@\n"), g.render())
        let again = Genealogy.of(g.render())
        XCTAssertEqual(["duplicate id @N1@: the record at line 20 is read as @N2@ (the first is at line 19)"], again.warnings())
        XCTAssertTrue(shell.execute("add person \"D /Four/\""))
        XCTAssertNotNil(g.person("I4"), "new ids steer clear of the ones handed out on reading")
    }
}

/// Shells sharing a [Store] with other front ends: what the web or desktop
/// app changes meanwhile is seen, and never silently undone.
@Suite final class SharedStoreTests {
    let g = Fixtures.cousins()
    lazy var store = Store(g)
    let out = OutputBuffer()
    let fake = FakeEditor()

    private func shell(_ home: String) -> Shell { makeShell(g, home, out, editor: fake.editor, store: store) }

    private func run(_ shell: Shell, _ line: String) -> String {
        out.reset()
        shell.execute(line)
        return out.string()
    }

    /// What the web app does: an edit through the store.
    private func elsewhere(_ id: String, _ field: PersonForm.Field, _ value: String) {
        store.write { x in
            let p = x.person(id)!
            PersonForm.apply(x, p, try! PersonForm.diff(p, [field: value]))
        }
    }

    @Test func testAFieldChangedElsewhereWhileTheFormIsOutReopensIt() {
        let shell = shell("I3")
        fake.steps.append { form in
            self.elsewhere("I3", .OCCUPATION, "Captain") // the web app, meanwhile
            return setField("occupation", "Admiral")(form)
        }
        fake.steps.append { $0 } // saved again as reopened: the person has now seen the change
        let r = run(shell, "edit")
        XCTAssertTrue(fake.formsShown[1].jContains("changed elsewhere meanwhile: occupation is now 'Captain' (was 'Sailor')"), fake.formsShown[1])
        XCTAssertTrue(fake.formsShown[1].jContains("occupation:      Admiral") || fake.formsShown[1].jContains("occupation: Admiral"), "their typing is kept")
        XCTAssertTrue(r.jContains("occupation   Captain → Admiral"), r)
        XCTAssertEqual("Admiral", PersonForm.values(g.person("I3")!)[.OCCUPATION])
    }

    @Test func testOtherFieldsChangedElsewhereAreKept() {
        let shell = shell("I3")
        fake.steps.append { form in
            self.elsewhere("I3", .BIRTH_PLACE, "Livorno")
            return setField("occupation", "Admiral")(form)
        }
        let r = run(shell, "edit")
        XCTAssertTrue(r.jContains("1 change"), r)
        let now = PersonForm.values(g.person("I3")!)
        XCTAssertEqual("Admiral", now[.OCCUPATION])
        XCTAssertEqual("Livorno", now[.BIRTH_PLACE], "the form's old birth place did not undo it")
    }

    @Test func testAShellSeesEditsMadeElsewhere() {
        let a = shell("I9")
        let b = shell("I9")
        _ = run(a, "edit given=Elio")
        XCTAssertTrue(b.prompt().jStartsWith("Elio Rossi"), b.prompt())
        XCTAssertTrue(run(b, "show").jContains("Elio Rossi"))
        elsewhere("I9", .GIVEN, "Eleonora")
        XCTAssertTrue(run(a, "pwd; show").jContains("Eleonora Rossi"))
    }

    @Test func testAPersonDeletedElsewhereEndsTheEdit() {
        let shell = shell("I9")
        _ = run(shell, "add child \"Nina Rossi\"")
        let nina = g.people().last!
        fake.steps.append { form in
            self.store.write { x in x.removePerson(x.person(nina.id)!) }
            return setField("given", "Nora")(form)
        }
        let r = run(shell, "edit " + nina.key())
        XCTAssertTrue(r.jContains("was deleted meanwhile; nothing was changed"), r)
    }

    @Test func testAttachedShellsLeaveWithoutWarning() {
        let shell = shell("I9")
        shell.attached(true)
        _ = run(shell, "edit given=Elio")
        let r = run(shell, "exit")
        XCTAssertTrue(shell.exited())
        XCTAssertEqual("", r)
    }
}
