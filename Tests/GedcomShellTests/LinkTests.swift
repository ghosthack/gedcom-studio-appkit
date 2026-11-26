import Foundation
import Testing
@testable import GedcomCore
@testable import GedcomShell

/// Runs lines on a shell over `g`, both streams into one buffer.
class ShellHarness {
    let out = OutputBuffer()
    var g: Genealogy!
    var shell: Shell!

    func load(_ genealogy: Genealogy, _ home: String? = "I9", editor: Editor = Editor { _ in false }) {
        g = genealogy
        shell = makeShell(g, home, out, editor: editor)
    }

    @discardableResult
    func run(_ line: String) -> String {
        out.reset()
        shell.execute(line)
        return out.string()
    }

    func p(_ key: String) -> Person { g.person(key)! }
    func keys(_ people: [Person]) -> [String] { people.map { $0.key() } }
}

/// `add` on the cousins fixture (I1–I9, F1–F4), standing at Elena Rossi
/// (I9), child of Luca (I7) and Sofia (I8) in F4.
@Suite final class AddShellTests: ShellHarness {
    let dir = tempDir()

    override init() {
        super.init()
        load(Fixtures.cousins())
    }

    @Test func testChildWithDetails() {
        let r = run("add child \"Maria Rossi\" sex=F born=\"12 jun 1950\" birthplace=Roma")
        XCTAssertTrue(r.jContains("added Maria Rossi I10  given: Maria · surname: Rossi · sex: F · birth.date: 12 JUN 1950 · birth.place: Roma"), r)
        XCTAssertTrue(r.jContains("Maria Rossi I10 is now a child of Elena Rossi in F5"), r)
        XCTAssertTrue(g.render().jContains("0 @I10@ INDI\n1 NAME Maria /Rossi/\n1 SEX F\n1 BIRT\n2 DATE 12 JUN 1950\n2 PLAC Roma\n1 FAMC @F5@\n"), g.render())
        XCTAssertEqual(["I10"], keys(g.children(p("I9"))))
    }

    @Test func testParentsAreSexedAndNamesSplit() {
        run("cd I6; add father \"Pietro /De Luca/\"")     // Paolo Verdi has no parents yet
        let father = g.father(p("I6"))!
        XCTAssertEqual("De Luca", father.name.surname)
        XCTAssertEqual(.MALE, father.sex)
        run("add mother Chiara")
        let mother = g.mother(p("I6"))!
        XCTAssertEqual("Chiara", mother.name.given)
        XCTAssertEqual("", mother.name.surname)
        XCTAssertEqual(.FEMALE, mother.sex)
        XCTAssertEqual(1, g.familiesAsChild(p("I6")).count, "the second parent joins the first one's family")
    }

    @Test func testSpousesSiblingsAndLoners() {
        XCTAssertTrue(run("add spouse \"Juan /Pérez García/\" sex=M").jContains("are now partners in F5"))
        XCTAssertEqual("Pérez García", g.spouses(p("I9"))[0].name.surname)
        XCTAssertTrue(run("add sibling \"Paolo Rossi\"").jContains("is now a sibling of Elena Rossi in F4"))
        let r = run("add person \"Ana Ruiz\"")
        XCTAssertTrue(r.jContains("added Ana Ruiz I12"), r)
        XCTAssertFalse(r.jContains("is now"), "not linked to anyone")
        XCTAssertTrue(run("add /families/F2/children Bea").jContains("is now a child in F2"))
    }

    @Test func testRefusalsAddNothing() {
        let before = g.people().count
        XCTAssertTrue(run("add father \"Bruno Neri\"").jContains("already has a father"))
        XCTAssertTrue(run("add child Maria born=yesterday").jContains("is not a GEDCOM date"))
        XCTAssertTrue(run("add mother Bruno sex=M").jContains("recorded as male"))
        XCTAssertTrue(run("add cousin Maria").jContains("not found"))
        XCTAssertTrue(run("add child \"Maria /Rossi\"").jContains("unbalanced '/'"))
        XCTAssertTrue(run("add child Maria colour=red").jContains("unknown field 'colour'"))
        XCTAssertTrue(run("add child").jContains("usage: add RELATION NAME"))
        XCTAssertEqual(before, g.people().count)
        XCTAssertFalse(g.isDirty())
        XCTAssertFalse(g.render().jContains("@I10@"))
        XCTAssertTrue(run("add child Maria").jContains("added Maria I10"), "and the next id is still free")
    }

    @Test func testIdsFollowTheFilesStyle() {
        let text = Fixtures.COUSINS.jReplaceAll("@I(\\d+)@", "@P$1@").jReplaceAll("@F(\\d+)@", "@FAM$1@")
        load(Genealogy.of(text), "P9")
        let r = run("cd P9; add child Maria")
        XCTAssertTrue(r.jContains("added Maria P10"), r)
        XCTAssertTrue(r.jContains("FAM5"), r)
    }

    @Test func testAddedPeopleSaveAndReload() throws {
        let file = dir + "/t.ged"
        writeFile(file, Fixtures.COUSINS)
        load(try Genealogy.load(file))
        run("add spouse \"Juan /Pérez/\" sex=M; add child \"Rosa Pérez\" sex=F; save")
        let again = try Genealogy.load(file)
        XCTAssertTrue(again.warnings().isEmpty, "\(again.warnings())")
        let rosa = again.person("I11")!
        XCTAssertEqual("Rosa Pérez", rosa.name.display())
        XCTAssertEqual(["I10", "I9"], again.parents(rosa).map { $0.key() })
        XCTAssertTrue(readFile(file).jEndsWith("0 @I10@ INDI\n1 NAME Juan /Pérez/\n1 SEX M\n1 FAMS @F5@\n"
            + "0 @F5@ FAM\n1 HUSB @I10@\n1 WIFE @I9@\n1 CHIL @I11@\n"
            + "0 @I11@ INDI\n1 NAME Rosa /Pérez/\n1 SEX F\n1 FAMC @F5@\n0 TRLR\n"), "new records go before the trailer, in order")
    }

    @Test func testCompletionOffersTheRelations() {
        let c = shell.completer()
        let line = "add ch"
        XCTAssertEqual(["child", "children"], c.complete(line, line.jLength).candidates.map { $0.text })
    }
}

/// `link` and `unlink` on the cousins fixture plus two unattached people,
/// Marta Neri (I10, F) and Bruno Neri (I11, M). Home is Elena Rossi (I9),
/// child of Luca (I7) and Sofia (I8) in F4.
@Suite final class LinkShellTests: ShellHarness {
    static let EXTRA = "0 @I10@ INDI\n1 NAME Marta /Neri/\n1 SEX F\n0 @I11@ INDI\n1 NAME Bruno /Neri/\n1 SEX M\n0 TRLR\n"
    let dir = tempDir()

    override init() {
        super.init()
        load(Genealogy.of(Fixtures.COUSINS.jReplace("0 TRLR\n", LinkShellTests.EXTRA)))
    }

    // ---- link -------------------------------------------------------------

    @Test func testFirstChildStartsAFamily() {
        let r = run("link I10 children")
        XCTAssertTrue(r.jContains("Marta Neri I10 is now a child of Elena Rossi in F5 Elena Rossi (new family)"), r)
        XCTAssertTrue(g.render().jContains("0 @F5@ FAM\n1 WIFE @I9@\n1 CHIL @I10@\n0 TRLR\n"), g.render())
        XCTAssertTrue(g.render().jContains("1 FAMC @F4@\n1 FAMS @F5@\n"), "Elena's FAMS follows her FAMC")
        XCTAssertTrue(g.render().jContains("1 SEX F\n1 FAMC @F5@\n"), "and Marta points back")
        XCTAssertEqual(["I10"], keys(g.children(p("I9"))))
        XCTAssertTrue(run("ls").jContains("children/I10"), "the view is refreshed")
    }

    @Test func testPartnersThenChildren() {
        XCTAssertTrue(run("link I11 spouses").jContains("Bruno Neri I11 and Elena Rossi are now partners in F5"))
        XCTAssertTrue(g.render().jContains("0 @F5@ FAM\n1 HUSB @I11@\n1 WIFE @I9@\n"), g.render())
        run("link I10 children")
        XCTAssertEqual(["I11", "I9"], keys(g.parents(p("I10"))), "one family, both parents")
        XCTAssertTrue(run("link I11 spouses").jContains("already a partner"))
    }

    @Test func testASinglePartnersFamilyGetsTheNewPartner() {
        run("link I10 children")                      // F5: Elena + Marta
        XCTAssertTrue(run("link I11 spouses").jContains("are now partners in F5"))
        XCTAssertNil(g.family("F6"))
    }

    @Test func testParents() {
        XCTAssertTrue(run("cd I10; link I11 father").jContains("Bruno Neri I11 is now the father of Marta Neri (F5, new family)"))
        XCTAssertTrue(run("link I9 mother").jContains("is now the mother of Marta Neri (F5)"))
        XCTAssertEqual(["I11", "I9"], keys(g.parents(p("I10"))))
        XCTAssertTrue(run("cd ~; link I11 father").jContains("Elena Rossi already has a father: I7  Luca Rossi"))
        XCTAssertTrue(run("cd I10; unlink mother; link I11 mother").jContains("recorded as male; link as father"))
    }

    @Test func testSiblingsAndExplicitFamilies() {
        XCTAssertTrue(run("link I10 siblings").jContains("is now a sibling of Elena Rossi in F4"))
        XCTAssertEqual(["I10"], keys(g.siblings(p("I9"))))
        XCTAssertTrue(run("link I11 /families/F2/children").jContains("is now a child in F2"))
        XCTAssertTrue(run("link I11 /families/F2/children").jContains("already a child in F2"))
        XCTAssertTrue(run("link I10 /families/F3/husband").jContains("F3 already has a husband"))
    }

    @Test func testSeveralFamiliesMustBeNamed() {
        run("cd father; link I10 spouses")             // Luca: F4 with Sofia, F5 with Marta
        let r = run("link I11 children")
        XCTAssertTrue(r.jContains("Luca Rossi has 2 families; say which, e.g. families/F4/children"), r)
        XCTAssertTrue(run("link I11 families/F5/children").jContains("is now a child in F5"))
    }

    @Test func testBadTargets() {
        XCTAssertTrue(run("link I10 /people").jContains("can't link to people"))
        XCTAssertTrue(run("link /families/F1 children").jContains("is not a person"))
        XCTAssertTrue(run("link I10").jContains("usage: link PERSON WHERE"))
        XCTAssertFalse(g.isDirty())
    }

    // ---- unlink -----------------------------------------------------------

    @Test func testParentLeavesTheFamily() {
        var r = run("unlink father")
        XCTAssertTrue(r.jContains("Luca Rossi I7 left F4 (was a partner; Sofia Verdi and 1 child remain)"), r)
        XCTAssertNil(g.father(p("I9")))
        XCTAssertEqual(["I8"], keys(g.parents(p("I9"))))
        XCTAssertFalse(g.render().jContains("1 FAMS @F4@\n0 @I8@"), "Luca's FAMS line is gone too")
        XCTAssertTrue(g.familiesAsSpouse(p("I7")).isEmpty)
        r = run("unlink mother")
        XCTAssertTrue(r.jContains("(was a partner; 1 child remains)"), r)
        XCTAssertTrue(r.jContains("F4 no longer connected anyone"), "only Elena was left")
    }

    @Test func testChildLeavesFromTheParentsSide() {
        run("cd father; unlink children/I9")
        XCTAssertTrue(g.parents(p("I9")).isEmpty)
        XCTAssertTrue(g.familiesAsChild(p("I9")).isEmpty)
        XCTAssertNotNil(g.family("F4"), "Luca and Sofia's family stays")
    }

    @Test func testOtherRelations() {
        run("cd father; unlink spouses/I8")
        XCTAssertTrue(g.spouses(p("I7")).isEmpty)
        XCTAssertEqual(["I9"], keys(g.children(p("I7"))), "the children stay with Luca")
        load(Genealogy.of(Fixtures.COUSINS.jReplace("0 TRLR\n", LinkShellTests.EXTRA)))
        run("cd /people/I3; unlink siblings/I4")
        XCTAssertTrue(g.siblings(p("I3")).isEmpty)
        run("cd ~; unlink families/F4")
        XCTAssertTrue(g.parents(p("I9")).isEmpty)
        run("unlink /families/F3/wife")
        XCTAssertTrue(g.familiesAsSpouse(p("I4")).isEmpty)
    }

    @Test func testAnEmptiedFamilyIsDeleted() {
        run("link I10 children")                       // F5, new: Elena and Marta
        let r = run("unlink children/I10")
        XCTAssertTrue(r.jContains("F5 no longer connected anyone and was deleted"), r)
        XCTAssertFalse(g.render().jContains("@F5@"), "neither the record nor Elena's FAMS remain")
        // F2 (Marco, José, Luca): an original record, so deleting it counts as a change
        run("unlink /families/F2/husband")
        XCTAssertNotNil(g.family("F2"), "José and Luca are still mother and son")
        XCTAssertTrue(run("unlink /families/F2/wife").jContains("F2 no longer connected anyone"))
        XCTAssertFalse(g.render().jContains("@F2@"), "no dangling pointers")
        XCTAssertTrue(g.parents(p("I7")).isEmpty)
    }

    @Test func testFamiliesWithEventsAreKept() {
        run("unlink /families/F1/husband; unlink /families/F1/wife; unlink /families/F1/children/I3")
        XCTAssertFalse(run("unlink /families/F1/children/I4").jContains("deleted"))
        XCTAssertTrue(g.render().jContains("0 @F1@ FAM\n1 MARR\n2 DATE 1848\n"), "the marriage date is kept")
    }

    @Test func testNotARelationship() {
        XCTAssertTrue(run("unlink I10").jContains("is not a relationship"))
        XCTAssertTrue(run("unlink /families/F4").jContains("is not a relationship"))
        XCTAssertTrue(run("unlink children/I3").jContains("not found"))
    }

    @Test func testLinksSaveAndReload() throws {
        let file = dir + "/t.ged"
        writeFile(file, Fixtures.COUSINS.jReplace("0 TRLR\n", LinkShellTests.EXTRA))
        load(try Genealogy.load(file))
        run("link I11 spouses; link I10 children; cd father; unlink children/I9; save")
        XCTAssertFalse(g.isDirty())
        let again = try Genealogy.load(file)
        XCTAssertTrue(again.warnings().isEmpty, "\(again.warnings())")
        XCTAssertEqual(["I11", "I9"], again.parents(again.person("I10")!).map { $0.key() })
        XCTAssertTrue(again.parents(again.person("I9")!).isEmpty)
        XCTAssertTrue(readFile(file).jEndsWith("0 @F5@ FAM\n1 HUSB @I11@\n1 WIFE @I9@\n1 CHIL @I10@\n0 TRLR\n"))
    }
}

/// Links stay two-sided and act on the family the user means, whatever
/// route led to the current directory. The John Doe fixture has John (I0)
/// and a sibling, children of John Senior (I2) and Jane (I3) in F0; Jane is
/// a child of Robert (I4) and Elizabeth (I5) in F1.
@Suite final class LinkIntegrityTests: ShellHarness {
    let file: String

    override init() {
        file = tempDir() + "/doe.ged"
        super.init()
        writeBytes(file, Fixtures.bytes("genealogyJohnDoe.ged"))
        load(try! Genealogy.load(file), "I0")
    }

    @Test func testADeletedFamilyCantBeLinkedInto() {
        run("add person \"A A\" sex=M; add person \"B B\" sex=F; cd I6; link I7 spouses; cd /families/F2")
        XCTAssertTrue(run("unlink wife").jContains("was deleted"))
        XCTAssertEqual("/families\n", run("pwd"), "the deleted family is no place to stay")
        run("link I4 children; save")
        XCTAssertFalse(readFile(file).jContains("@F2@"), "nothing points at the deleted family")
    }

    @Test func testUnlinkUsesTheFamilyThatConnectsNow() {
        // arrive at John Senior as John's father, then give John a new father and make John Senior's child again
        run("cd I0; cd father; add person \"New Dad\" sex=M; unlink /people/I0/father; link I6 /people/I0/father")
        run("link I0 children")
        let said = run("unlink children/I0")
        let john = g.person("I0")!
        XCTAssertEqual(["@F0@"], john.childOf, said)
        XCTAssertEqual("I6", g.father(john)!.key())
    }

    @Test func testRelativeUnlinkKeepsWorkingAfterTheRouteIsCut() {
        run("cd I0; cd father")
        run("unlink children/I0")
        XCTAssertEqual("/people/I2\n", run("pwd"))
        XCTAssertTrue(run("unlink spouses/I3").jContains("left F0"))
        XCTAssertTrue(run("cd ..; pwd").jEndsWith("/people\n"))
    }

    @Test func testHusbandAndWifeOfAPersonArePartnersNotParents() {
        run("cd I4")
        XCTAssertTrue(run("add person \"Zed Zed\" sex=F; link I6 wife").jContains("use spouses"))
        XCTAssertTrue(g.familiesAsChild(g.person("I4")!).isEmpty)
        let said = run("add husband \"Bob Bob\"")
        XCTAssertTrue(said.jContains("are now partners"), said)
        XCTAssertTrue(g.familiesAsChild(g.person("I4")!).isEmpty)
    }

    @Test func testFatherOfAFamilyIsItsHusband() {
        run("add person \"Pa Pa\" sex=M; cd /families/F0; unlink husband")
        let said = run("link I6 /families/F0/father")
        XCTAssertTrue(said.jContains("is now the husband in"), said)
        XCTAssertEqual("@I6@", g.family("F0")!.husband)
    }

    @Test func testAPlaceIsNotARelationship() {
        run("cd I4; cd children/I3")
        for path in [".", "-", "..", "father/.."] {
            XCTAssertTrue(run("unlink " + path).jContains("is not a relationship"), path)
        }
        XCTAssertFalse(g.isDirty())
    }

    @Test func testExitEndsAScript() {
        shell.scripted(true)
        let said = run("edit I0 sex=F; exit; ls /families")
        XCTAssertFalse(said.jContains("HUSBAND"), said)
        out.reset()
        shell.warnIfDirty()
        XCTAssertTrue(out.string().jContains("not saved"))
    }

    @Test func testSaveRefusesUnknownOptions() {
        XCTAssertTrue(run("save -x").jContains("unknown option -x"))
        XCTAssertTrue(run("save --froce").jContains("unknown option"))
    }
}

/// Pietro had Anna and Marco with Lucia (F1), then Giulia with Rosa (F2).
@Suite final class HalfSiblingTests: ShellHarness {
    static let GED = """
        0 HEAD
        0 @I1@ INDI
        1 NAME Pietro /Conti/
        1 SEX M
        1 FAMS @F1@
        1 FAMS @F2@
        0 @I2@ INDI
        1 NAME Lucia /Bassi/
        1 SEX F
        1 FAMS @F1@
        0 @I3@ INDI
        1 NAME Rosa /Galli/
        1 SEX F
        1 FAMS @F2@
        0 @I4@ INDI
        1 NAME Anna /Conti/
        1 SEX F
        1 FAMC @F1@
        0 @I5@ INDI
        1 NAME Marco /Conti/
        1 SEX M
        1 FAMC @F1@
        0 @I6@ INDI
        1 NAME Giulia /Conti/
        1 SEX F
        1 FAMC @F2@
        0 @F1@ FAM
        1 HUSB @I1@
        1 WIFE @I2@
        1 CHIL @I4@
        1 CHIL @I5@
        0 @F2@ FAM
        1 HUSB @I1@
        1 WIFE @I3@
        1 CHIL @I6@
        0 TRLR

        """

    override init() {
        super.init()
        load(Genealogy.of(HalfSiblingTests.GED), "I4")
    }

    @Test func testHalfSiblingsShareOneParentButNotAFamily() {
        XCTAssertEqual(["I5"], keys(g.siblings(p("I4"))))
        XCTAssertEqual(["I6"], keys(g.halfSiblings(p("I4"))))
        XCTAssertEqual(["I4", "I5"], keys(g.halfSiblings(p("I6"))))
        XCTAssertTrue(g.siblings(p("I6")).isEmpty)
        XCTAssertTrue(g.halfSiblings(p("I1")).isEmpty, "no parents, no half-siblings")
    }

    @Test func testLsListsThemAfterFullSiblings() {
        let r = run("ls siblings")
        XCTAssertTrue(r.jContains("brother") && r.jContains("Marco"), r)
        XCTAssertTrue(r.jContains("half-sister") && r.jContains("Giulia"), r)
        XCTAssertTrue(r.jIndexOf("Marco") < r.jIndexOf("Giulia"), r)
        XCTAssertTrue(run("ls").jContains("half-sister"), "and in the person's own listing")
        run("cd siblings/I6")
        XCTAssertTrue(run("pwd -P").jContains("I6"))
    }

    @Test func testShowHasAHalfSiblingsSection() {
        let r = run("show")
        XCTAssertTrue(r.jContains("Half-siblings"), r)
        XCTAssertTrue(r.jContains("half-sister") && r.jContains("Giulia"), r)
        XCTAssertFalse(run("show /people/I1").jContains("Half-siblings"), "only when there are some")
    }

    @Test func testUnlinkingAHalfSiblingRemovesThemFromTheirFamily() {
        run("unlink siblings/I6")
        XCTAssertTrue(g.halfSiblings(p("I4")).isEmpty)
        XCTAssertTrue(g.familiesAsChild(p("I6")).isEmpty, "Giulia left F2")
        XCTAssertNotNil(g.family("F2"), "Pietro and Rosa's family stays")
        XCTAssertEqual(["I5"], keys(g.siblings(p("I4"))), "full siblings untouched")
    }
}
