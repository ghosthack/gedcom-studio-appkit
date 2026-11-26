import Foundation
import Testing
@testable import GedcomCore
@testable import GedcomShell

@Suite final class ShellTests {
    private var out = OutputBuffer()
    private var err = OutputBuffer()
    private var shell: Shell!

    init() { load(Fixtures.cousins(), "I9") }

    private func load(_ g: Genealogy, _ home: String) {
        out = OutputBuffer()
        err = OutputBuffer()
        shell = makeShell(g, home, out, err)
    }

    @discardableResult
    private func run(_ line: String) -> String {
        out.reset()
        err.reset()
        shell.execute(line)
        return out.string()
    }

    private func errors() -> String { err.string() }

    @Test func testLsListsRelativesWithAddressablePaths() {
        let ls = run("ls")
        XCTAssertTrue(ls.jContains("1  father  I7  father  Luca Rossi"), ls)
        XCTAssertTrue(ls.jContains("2  mother  I8  mother  Sofia Verdi"), ls)
        XCTAssertTrue(ls.jContains("groups: parents/ (2)"), ls)
    }

    @Test func testLsSortKeepsRowNumbers() {
        let ls = run("ls /people -s birth -r")
        let lines = ls.jLines()
        XCTAssertTrue(lines[1].jStartsWith("9  I9"), ls)       // Elena, born 1910, first when reversed
        XCTAssertTrue(lines.last!.jContains("Paolo Verdi"), ls) // undated stays last even reversed
    }

    @Test func testLsRootShowsDirectories() {
        let ls = run("ls /")
        XCTAssertTrue(ls.jContains("people/"))
        XCTAssertTrue(ls.jContains("9"), ls)
    }

    @Test func testCdAndPwd() {
        XCTAssertEqual("/people/I9/father/father\n", run("cd father/father; pwd"))
        XCTAssertEqual("/people/I3\n", run("pwd -P"))
        XCTAssertEqual("/people/I9/father\n", run("cd ..; pwd"))
        XCTAssertEqual("/people/I9\n", run("cd; pwd"))
    }

    @Test func testShowPerson() {
        let s = run("show father/father")
        XCTAssertTrue(s.jStartsWith("Marco Rossi  I3\n"), s)
        XCTAssertTrue(s.jContains("Born            12 JUN 1850, Genova, Italia"), s)
        XCTAssertTrue(s.jContains("Occupation      Sailor"), s)
        XCTAssertTrue(s.jContains("father        I1     Giovanni Rossi (1820–~1890)"), s)
        XCTAssertTrue(s.jContains("sister        I4     Anna Rossi (b. 1852)"), s)
        XCTAssertTrue(s.jContains("Went to sea\n  at fifteen."), s)
        XCTAssertTrue(s.jContains("changed 16 JUN 2007 17:07:01"), s)
    }

    @Test func testShowAgeOnlyWhenComputable() {
        XCTAssertTrue(run("show").jContains("Age             79 at death"))
        XCTAssertTrue(run("show @I1@").jContains("~70 at death"))
        XCTAssertFalse(run("show @I3@").jContains("Age"))
    }

    @Test func testShowRawAndFamily() {
        XCTAssertTrue(run("show -r @F4@").jStartsWith("0 @F4@ FAM\n1 HUSB @I7@\n"))
        let fam = run("show @F1@")
        XCTAssertTrue(fam.jStartsWith("Giovanni Rossi & Lucia Bianchi  F1"), fam)
        XCTAssertTrue(fam.jContains("Married         1848"), fam)
    }

    @Test func testShowOnListingIsAnError() {
        run("show /people")
        XCTAssertTrue(errors().jContains("is a listing; use ls"), errors())
    }

    @Test func testTreeDescendantsMarksRepeats() {
        let t = run("tree --all @I1@")
        XCTAssertTrue(t.jStartsWith("Giovanni Rossi (1820–~1890)  I1\n└── ∞ Lucia Bianchi (b. 1825)  I2  [F1 m. 1848]\n"), t)
        // Elena descends from Giovanni via both children, so appears once fully and once as ↻
        XCTAssertEqual(2, t.jLines().filter { $0.jContains("Elena Rossi") }.count, t)
        XCTAssertTrue(t.jLines().contains { $0.jContains("Elena Rossi") && $0.jEndsWith("↻") }, t)
    }

    @Test func testTreeDepthLimits() {
        let t = run("tree -n 1 -S @I1@")
        XCTAssertEqual(3, t.jLines().count, t)
    }

    @Test func testTreeAncestorsLabelsGenerations() {
        let t = run("tree -a -n 3")
        XCTAssertTrue(t.jContains("├── father: Luca Rossi"), t)
        XCTAssertTrue(t.jContains("grandmother: José Pérez"), t)
        XCTAssertTrue(t.jContains("great-grandfather: Giovanni Rossi"), t)
        XCTAssertTrue(t.jContains("great-grandfather: Giovanni Rossi (1820–~1890)  I1 ↻"), t)
    }

    @Test func testFindByNameAndFilters() {
        let f = run("find rossi -b 1800..1860")
        XCTAssertTrue(f.jContains("Giovanni Rossi") && f.jContains("Marco Rossi") && f.jContains("Anna Rossi"), f)
        XCTAssertFalse(f.jContains("Luca"), f)
        XCTAssertTrue(f.jContains("3 matches"), f)

        XCTAssertTrue(run("find perez").jContains("José Pérez"))
        XCTAssertTrue(run("find -p espana").jContains("José Pérez"))
        XCTAssertTrue(run("find -x F --descendants-of @I1@").jContains("Sofia Verdi"))
        XCTAssertTrue(run("find --ancestors-of ~ -b ..1830").jContains("2 matches"))
        XCTAssertTrue(run("find zzz").jContains("no matches"))
    }

    @Test func testFoundIsBrowsable() {
        run("find rossi -s birth")
        XCTAssertEqual("/people/I1\n", run("cd /found/1; pwd -P"))
        XCTAssertTrue(run("ls /found").jContains("Elena Rossi"))
    }

    @Test func testYearRanges() throws {
        let d = GedDate.parse("1850")
        XCTAssertTrue(try FindCommand.range("1850")(d))
        XCTAssertTrue(try FindCommand.range("1800..1850")(d))
        XCTAssertTrue(try FindCommand.range("..1850")(d))
        XCTAssertTrue(try FindCommand.range("1850..")(d))
        XCTAssertTrue(try FindCommand.range("1800-1900")(d))
        XCTAssertFalse(try FindCommand.range("1851..")(d))
        XCTAssertThrowsError(try FindCommand.range("1900..1800")) { XCTAssertTrue($0 is CommandException) }
        XCTAssertThrowsError(try FindCommand.range("abc")) { XCTAssertTrue($0 is CommandException) }
    }

    @Test func testErrorsAreReportedNotThrown() {
        XCTAssertFalse(shell.execute("frobnicate"))
        XCTAssertTrue(errors().jContains("command not found"))
        XCTAssertFalse(shell.execute("cd nowhere"))
        XCTAssertTrue(errors().jContains("cd: nowhere: not found"), errors())
        XCTAssertFalse(shell.execute("ls --bogus"))
        XCTAssertTrue(errors().jContains("unknown option --bogus"))
        XCTAssertFalse(shell.execute("ls | head"))
        XCTAssertTrue(errors().jContains("pipes"))
    }

    @Test func testHelpCoversEveryCommand() {
        let h = run("help")
        for c in ["ls", "cd", "pwd", "show", "tree", "find"] {
            XCTAssertTrue(h.jContains("  " + c + " "), c)
            XCTAssertTrue(run("help " + c).jStartsWith(c), c)
        }
    }

    @Test func testTokenizer() throws {
        XCTAssertEqual([["cd", "john doe"], ["ls", "-l"]], try Tokenizer.split("cd \"john doe\"; ls -l # comment"))
        XCTAssertEqual([["find", "o'brien"]], try Tokenizer.split("find o\\'brien"))
        XCTAssertEqual([["find", "a|b"]], try Tokenizer.split("find 'a|b'"))
    }

    @Test func testRealSampleFiles() throws {
        for name in ["habsburgRoyalty.ged", "romanovRoyalty.ged", "mediciFamily.ged", "genealogyJohnDoe.ged", "test_divorce.ged"] {
            let g = try Genealogy.load(Fixtures.path(name))
            load(g, g.people()[0].key())
            XCTAssertTrue(shell.execute("ls; show; tree -n 4; tree -a -n 4; ls /people -s birthday; show /"), name + ": " + errors())
            XCTAssertFalse(out.string().jContains("�"), name + " has decoding errors")
        }
    }
}

/// Ages count real days when birth and death are in different calendars.
@Suite final class CalendarAgeTests {
    private func age(_ born: String, _ died: String) -> String? {
        let g = Genealogy.of("0 HEAD\n0 @I1@ INDI\n1 NAME A /B/\n1 BIRT\n2 DATE " + born + "\n1 DEAT\n2 DATE " + died + "\n0 TRLR\n")
        return ShowCommand.age(g.person("I1")!)
    }

    @Test func testAgesAcrossCalendars() {
        // Julian 20 FEB 1700 is Gregorian 2 MAR 1700: not yet 50 on 1 MAR 1750
        XCTAssertEqual("49 at death", age("@#DJULIAN@ 20 FEB 1700", "1 MAR 1750"))
        XCTAssertEqual("50 at death", age("@#DJULIAN@ 20 FEB 1700", "2 MAR 1750"))
        // 18 BRUM 8 is 9 NOV 1799
        XCTAssertEqual("20 at death", age("FRENCH_R 18 BRUM 8", "9 NOV 1819"))
        XCTAssertEqual("19 at death", age("FRENCH_R 18 BRUM 8", "8 NOV 1819"))
        // 1 TSH 5785 is 3 OCT 2024; Hebrew years are not Gregorian years
        XCTAssertEqual("1 at death", age("@#DHEBREW@ 1 TSH 5785", "@#DHEBREW@ 29 ELL 5786"))
        XCTAssertEqual("~1 at death", age("@#DHEBREW@ 5785", "2026"))
        // Old Style dual year: 11 FEB 1731/32 is 22 FEB 1732
        XCTAssertEqual("67 at death", age("11 FEB 1731/32", "14 DEC 1799"))
    }
}

/// Commands another module adds through [Shell.register] (Java: another
/// jar's `META-INF/services/ged.shell.Command`).
@Suite(.serialized) final class PluginCommandTests {
    /// Tries to take a built-in's name; the shell keeps its own `ls`.
    final class ImpostorLs: Command {
        func name() -> String { "ls" }
        func summary() -> String { "an impostor" }
        func usage() -> String { "ls\n" }
        func run(_ args: [String], _ ctx: Context) throws { ctx.out.println("impostor") }
    }

    /// A command from outside GedcomShell, using only public API.
    final class WhoCommand: Command {
        private let opts = Options().flag("u", "upper", "in capitals")
        func name() -> String { "who" }
        func options() -> Options { opts }
        func takesPaths() -> Bool { true }
        func summary() -> String { "print the name of the person at PATH" }
        func usage() -> String { "who [-u] [PATH]\n\n" + opts.describe() }
        func run(_ args: [String], _ ctx: Context) throws {
            let o = try opts.parse(args)
            guard let p = try ctx.nav.resolve(o.positionals.first ?? "").location.person else { throw CommandException("not a person") }
            let name = p.name.display()
            ctx.out.println(o.has("upper") ? name.uppercased() : name)
        }
    }

    private let out = OutputBuffer()
    private let shell: Shell

    init() {
        Shell.unregisterAll()
        Shell.register { WhoCommand() }
        Shell.register { ImpostorLs() }
        let g = Fixtures.cousins()
        shell = makeShell(g, "I9", out)
        Shell.unregisterAll()
    }

    private func run(_ line: String) -> String {
        out.reset()
        shell.execute(line)
        return out.string()
    }

    @Test func testAnAddedCommandRunsLikeABuiltIn() {
        XCTAssertEqual("Elena Rossi\n", run("who"))
        XCTAssertEqual("LUCA ROSSI\n", run("who -u father"))
        XCTAssertFalse(shell.execute("who /people"))
        XCTAssertTrue(run("who /people").jContains("who: not a person"))
    }

    @Test func testItIsListedInHelpAndCompleted() {
        XCTAssertTrue(run("help").jContains("who     print the name of the person at PATH"), run("help"))
        XCTAssertTrue(run("help who").jStartsWith("who [-u] [PATH]"))
        let c = shell.completer()
        XCTAssertEqual(["who "], c.complete("wh", 2).candidates.map { $0.text + $0.suffix })
        XCTAssertEqual(["father/"], c.complete("who fat", 7).candidates.map { $0.text + $0.suffix })
    }

    @Test func testABuiltInKeepsItsName() {
        XCTAssertFalse(run("ls").jContains("impostor"))
    }
}
