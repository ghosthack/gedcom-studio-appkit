import Foundation
import Testing
@testable import GedcomCore
@testable import GedcomShell

let UP = "\u{1B}[A", DOWN = "\u{1B}[B", LEFT = "\u{1B}[D", RIGHT = "\u{1B}[C"
let HOME = "\u{1B}[H", END = "\u{1B}[F", DEL = "\u{1B}[3~", BS = "\u{7F}"
let CTRL_A = "\u{01}", CTRL_E = "\u{05}", CTRL_C = "\u{03}", CTRL_D = "\u{04}"
let CTRL_U = "\u{15}", CTRL_K = "\u{0B}", CTRL_W = "\u{17}", TAB = "\t"

/// Every line read from `keys` until end of input.
func typeKeys(_ keys: String, _ screen: OutputBuffer, history: History = .inMemory(), columns: Int = 80, completer: Completer? = nil) -> [String] {
    let editor = LineEditor(ByteArrayInput(keys), PrintStream(screen), history, { columns }, completer)
    var lines: [String] = []
    while let line = editor.readLine("> ") { lines.append(line) }
    return lines
}

/// Tab completion on the cousins fixture, standing at Elena Rossi (I9):
/// father Luca Rossi (I7), mother Sofia Verdi (I8); Luca's parents are
/// Marco Rossi (I3) and José Pérez (I5).
@Suite final class CompletionTests {
    let shell: Shell
    let completer: Completer
    let screen = OutputBuffer()

    init() {
        let g = Fixtures.cousins()
        shell = makeShell(g, "I9", OutputBuffer())
        completer = shell.completer()
    }

    /// Candidates for the end of `line`, as `text` + `suffix`.
    private func complete(_ line: String) -> [String] {
        completer.complete(line, line.jLength).candidates.map { $0.text + $0.suffix }
    }

    private func type(_ keys: String) -> [String] { typeKeys(keys, screen, completer: completer) }

    @Test func testCommandNames() {
        XCTAssertEqual(["tree "], complete("tr"))
        XCTAssertEqual(["cat ", "cd "], complete("c"))
        XCTAssertTrue(Set(complete("")).isSuperset(of: ["ls ", "ll ", "help ", "exit ", "save "]))
        XCTAssertEqual(["tree "], complete("help tr"))
        XCTAssertEqual(["ls "], complete("pwd; ls"), "after ;, a new command")
    }

    @Test func testEntriesOfTheCurrentAndNamedDirectories() {
        XCTAssertEqual(["father/", "families/"], complete("cd f"))
        XCTAssertEqual(["father/children/"], complete("cd father/ch"))
        XCTAssertEqual(["/people/"], complete("ls /pe"))
        XCTAssertEqual(["~/"], complete("cd ~"))
        XCTAssertEqual(["father/../"], complete("cd father/.."))
        XCTAssertTrue(Set(complete("cd father/")).isSuperset(of: ["father/father/", "father/mother/", "father/spouses/"]))
        XCTAssertEqual(["/people/I1/"], complete("show /people/i1"))
        XCTAssertEqual(["father/"], complete("ll fat"), "aliases complete like their command")
        XCTAssertEqual([], complete("cd nowhere/"))
    }

    @Test func testNamesCompleteToTheirPath() {
        XCTAssertEqual(["mother/"], complete("cd sofia"))
        XCTAssertEqual(["father/"], complete("cd rossi"), "relatives first: only the father among them")
        XCTAssertEqual(["I5/"], complete("cd jose"), "then everyone, accent-insensitive")
        XCTAssertEqual(["father/mother/"], complete("show father/perez"))
        XCTAssertEqual(["I5/"], complete("cd 'jos"))
        XCTAssertEqual(["F1/"], complete("cd f1"), "ids from anywhere")
    }

    @Test func testOptionsAndTheirValues() {
        XCTAssertEqual(["--sort "], complete("ls --so"))
        XCTAssertEqual(["surname "], complete("ls --sort su"))
        XCTAssertEqual(["--sort=surname "], complete("ls --sort=su"))
        XCTAssertEqual(["M ", "F ", "U "], complete("find --sex "))
        XCTAssertEqual(["birth ", "birthday "], complete("ls -s bi"))
        XCTAssertEqual(["birth ", "birthday "], complete("ls -rs bi"))
        XCTAssertEqual([], complete("tree -n "), "a number: nothing to offer")
        XCTAssertEqual(["father/"], complete("find --ancestors-of fat"))
        XCTAssertEqual([], complete("find fa"), "find takes names, not paths")
        XCTAssertEqual([], complete("# cd fa"))
    }

    @Test func testTabCompletesInTheEditor() {
        XCTAssertEqual(["cd father/", "ls --sort surname "], type("cd fat" + TAB + "\rls --sort su" + TAB + "\r"))
        XCTAssertEqual(["cd I5/"], type("cd jose" + TAB + "\r"))
    }

    @Test func testTabExtendsAsFarAsTheChoicesAgreeThenLists() {
        XCTAssertEqual(["ls -s birth"], type("ls -s bi" + TAB + "\r"))
        screen.reset()
        _ = type("ls -s birth" + TAB + "\r")
        XCTAssertTrue(screen.string().jMatches("(?s).*\\nbirth +birthday\\r\\n.*"), screen.string())
        screen.reset()
        _ = type("cd father/" + TAB + "\r")
        XCTAssertTrue(screen.string().jMatches("(?s).*\\nmother/ +I5  José Pérez.*\\nchildren/\\r\\n.*"), screen.string())
    }

    @Test func testTabMidLineKeepsWhatFollows() {
        XCTAssertEqual(["cd father/mother"], type("cd fat/mother" + LEFT.jRepeat(7) + TAB + "\r"))
    }

    @Test func testNoMatchRingsTheBell() {
        XCTAssertEqual(["cd zz"], type("cd zz" + TAB + "\r"))
        XCTAssertTrue(screen.string().jContains("\u{07}"))
    }
}

@Suite final class LineEditorTests {
    let dir = tempDir()
    let screen = OutputBuffer()

    private func type(_ history: History, _ columns: Int, _ keys: String) -> [String] {
        typeKeys(keys, screen, history: history, columns: columns)
    }

    private func type(_ keys: String) -> [String] { type(.inMemory(), 80, keys) }

    @Test func testUpAndDownWalkHistory() {
        let h = History.inMemory()
        // history before the last line: ls, cd mother, pwd, cd mother (the repeated pwd is stored once)
        // ↑↑↑↑ reaches "ls", ↓↓ comes back down to "pwd"
        XCTAssertEqual(["ls", "cd mother", "pwd", "pwd", "cd mother", "pwd"],
                       type(h, 80, "ls\rcd mother\rpwd\r" + UP + "\r" + UP + UP + "\r" + UP + UP + UP + UP + DOWN + DOWN + "\r"))
        XCTAssertEqual(["ls", "cd mother", "pwd", "cd mother", "pwd"], h.entries())
    }

    @Test func testDownReturnsToTheUnfinishedLine() {
        let h = History.inMemory()
        h.add("show")
        XCTAssertEqual(["tree -a"], type(h, 80, "tree -a" + UP + DOWN + "\r"))
    }

    @Test func testUpStopsAtOldestAndDownAtNewest() {
        let h = History.inMemory()
        h.add("first")
        h.add("second")
        XCTAssertEqual(["first", ""], type(h, 80, UP + UP + UP + UP + "\r" + DOWN + DOWN + "\r"))
    }

    @Test func testCursorMovementAndEditing() {
        XCTAssertEqual(["show father"], type("show fther" + LEFT + LEFT + LEFT + LEFT + "a\r"))
        XCTAssertEqual(["xshow"], type("show" + CTRL_A + "x" + CTRL_E + "\r"))
        XCTAssertEqual(["show"], type("shoow" + LEFT + LEFT + BS + "\r"))
        XCTAssertEqual(["show"], type("showx" + HOME + RIGHT + RIGHT + RIGHT + RIGHT + DEL + END + "\r"))
        XCTAssertEqual(["ls"], type("cd mother" + CTRL_U + "ls\r"))
        XCTAssertEqual(["cd "], type("cd mother" + LEFT + LEFT + LEFT + LEFT + LEFT + LEFT + CTRL_K + "\r"))
        XCTAssertEqual(["cd "], type("cd mother" + CTRL_W + "\r"))
        XCTAssertEqual(["tree -a"], type("tree -x" + "\u{1B}[1;5D" + "\u{1B}[1;5C" + BS + "a\r"))
    }

    @Test func testCtrlCDiscardsAndCtrlDEnds() {
        XCTAssertEqual(["", "pwd"], type("cd somewh" + CTRL_C + "pwd\r" + CTRL_D + "ignored\r"))
        XCTAssertTrue(screen.string().jContains("^C"))
        // Ctrl-D on a non-empty line deletes under the cursor instead
        XCTAssertEqual(["ab"], type("abc" + LEFT + CTRL_D + "\r"))
    }

    @Test func testEndOfInputMidLineReturnsTheLine() {
        XCTAssertEqual(["pwd"], type("pwd"))
        XCTAssertNil(LineEditor(ByteArrayInput([]), PrintStream(screen), .inMemory(), { 80 }).readLine("> "))
    }

    @Test func testMultiByteCharactersEditAsOneKey() {
        XCTAssertEqual(["find José"], type("find Joséx" + BS + "\r"))
        XCTAssertEqual(["find Jos"], type("find José" + BS + "\r"))
        XCTAssertEqual(["find Jxé"], type("find Jé" + LEFT + "x\r"))
    }

    @Test func testWrappedLinesRedrawFromTheirFirstRow() {
        // 10 columns: "> " + 12 chars spans two rows; moving home goes up one row
        _ = type(.inMemory(), 10, "abcdefghijkl" + CTRL_A + "\r")
        XCTAssertTrue(screen.string().jContains("\u{1B}[1A\r\u{1B}[2C"), "cursor moved up a row to column 2")
    }

    @Test func testHistoryPersistsAndSkipsSpacePrefixed() {
        let file = dir + "/hist"
        _ = type(History(file), 80, "ls\r secret\rpwd\r")
        XCTAssertEqual(["ls", "pwd"], readFile(file).jLines())
        XCTAssertEqual(["ls", "pwd"], History(file).entries())
        XCTAssertEqual(["pwd"], type(History(file), 80, UP + "\r"))
    }

    @Test func testHistoryFileIsTrimmed() {
        let file = dir + "/hist"
        writeFile(file, (0..<(2 * History.MAX + 5)).map { "cmd \($0)\n" }.joined())
        let h = History(file)
        XCTAssertEqual(History.MAX, h.size())
        XCTAssertEqual("cmd \(2 * History.MAX + 4)", h.get(History.MAX - 1))
        XCTAssertEqual(History.MAX, readFile(file).jLines().count)
    }
}

@Suite final class RestFixesTests {
    @Test func testEditingANameWithoutASurnameAddsNoSlashes() {
        let g = Genealogy.of("0 HEAD\n0 @I1@ INDI\n1 NAME John Smith\n0 TRLR\n")
        makeShell(g, "I1", OutputBuffer()).execute("edit given=\"Jon Smith\"")
        XCTAssertEqual("Jon Smith", g.person("I1")!.node.text("NAME"))
    }

    @Test func testTildeIsTheHomeDirectory() {
        let home = NSHomeDirectory()
        XCTAssertEqual(home + "/x.html", Options.home("~/x.html"))
        XCTAssertEqual(home, Options.home("~"))
        XCTAssertEqual("~x/y.html", Options.home("~x/y.html"))
        XCTAssertEqual("a/~/b", Options.home("a/~/b"))
    }

    /// A slow link: the rest of the sequence shows up a moment after Esc.
    final class Slow: ByteArrayInput {
        var asked = 0
        override func available() -> Int {
            asked += 1
            return asked <= 3 ? 0 : super.available()
        }
    }

    /// A terminal: nothing more is waiting after Esc.
    final class Idle: ByteArrayInput {
        override func available() -> Int { 0 }
    }

    private func line(_ input: ByteInput, _ columns: Int, _ screen: OutputBuffer) -> String? {
        LineEditor(input, PrintStream(screen), .inMemory(), { columns }).readLine("> ")
    }

    @Test func testAnArrowKeyArrivingInTwoPiecesIsStillAnArrowKey() {
        XCTAssertEqual("axb", line(Slow("ab\u{1B}[Dx\r"), 80, OutputBuffer()))
    }

    @Test func testAKeyAfterALoneEscIsKept() {
        XCTAssertEqual("axb", line(Idle("a\u{1B}xb\r"), 80, OutputBuffer()))
    }

    @Test func testACharacterCutShortDoesNotEatEnter() {
        XCTAssertEqual("a\u{FFFD}", line(ByteArrayInput([0x61, 0xC3, 0x0D, 0x62, 0x0D]), 80, OutputBuffer()))
    }

    @Test func testAWideCharacterWrapsWholeAndTheCursorFollows() {
        let screen = OutputBuffer()
        // 10 columns: "> abcdefg" fills 9 cells, so 中 moves to the next row and 文 follows it
        XCTAssertEqual("abcdefg中文", line(ByteArrayInput("abcdefg中文\u{1B}[D\r"), 10, screen))
        let drawn = screen.string().jReplace("\u{1B}", "ESC")
        // after ←, the cursor sits on 文: row 1, column 2
        XCTAssertTrue(drawn.jContains("\rESC[2C"), drawn)
        XCTAssertFalse(drawn.jContains("ESC[1A\rESC[9C"), drawn)
    }
}
