import Foundation
import Testing
@testable import GedcomCore
@testable import GedcomShell

/// The Swift shell against the real Java one: the same command lines on
/// every fixture, run by `java -jar core/target/gedcom-shell.jar -S FILE -c …`
/// and by [Shell] in this process, must print the same text (stdout and
/// stderr), end with the same status, and save byte-identical files.
///
/// Skipped when `java` or the jar is missing. The jar is looked for in
/// `$GEDCOM_JAVA_JAR`, else `../gedcom-studio/core/target/gedcom-shell.jar`
/// beside this checkout (build it with `mvn -q -DskipTests package`).
/// `GEDCOM_SHELL_HOME` is a temporary directory, never `~/.gedcom-shell`.
enum Golden {
    static let jar: String = {
        if let j = ProcessInfo.processInfo.environment["GEDCOM_JAVA_JAR"] { return j }
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return repo.deletingLastPathComponent().appendingPathComponent("gedcom-studio/core/target/gedcom-shell.jar").path
    }()

    static let java: String? = {
        for p in [ProcessInfo.processInfo.environment["JAVA_HOME"].map { $0 + "/bin/java" }, "/usr/bin/java"].compactMap({ $0 }) {
            if FileManager.default.isExecutableFile(atPath: p) {
                // /usr/bin/java is a stub that fails without a JDK
                let r = run([p, "-version"], env: [:])
                if r.code == 0 { return p }
            }
        }
        return nil
    }()

    static var available: Bool { java != nil && FileManager.default.fileExists(atPath: jar) }

    static let home = tempDir()

    struct Result: Equatable {
        var out: String
        var err: String
        var code: Int32
    }

    static func run(_ argv: [String], env: [String: String]) -> Result {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: argv[0])
        p.arguments = Array(argv.dropFirst())
        var environment = ProcessInfo.processInfo.environment
        environment.merge(env) { $1 }
        p.environment = environment
        let o = Pipe(), e = Pipe()
        p.standardOutput = o
        p.standardError = e
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return Result(out: "", err: "\(error)", code: -1) }
        // read both while it runs, so a full pipe can't stall it
        var outData = Data(), errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { outData = o.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        errData = e.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        p.waitUntilExit()
        return Result(out: String(decoding: outData, as: UTF8.self), err: String(decoding: errData, as: UTF8.self), code: p.terminationStatus)
    }

    /// The Java shell, standalone, uncoloured. The command goes through a
    /// file: Foundation's `Process` decomposes non-ASCII arguments (NFD), so
    /// `Zoë` would reach Java as `Zoe` + U+0308.
    static func javaShell(_ file: String, _ command: String) -> Result {
        let cmdFile = home + "/cmd-" + UUID().uuidString
        writeFile(cmdFile, command)
        defer { try? FileManager.default.removeItem(atPath: cmdFile) }
        return run(["/bin/sh", "-c", "exec \"$0\" -jar \"$1\" -S --no-color \"$2\" -c \"$(cat \"$3\")\"", java!, jar, file, cmdFile],
                   env: ["GEDCOM_SHELL_HOME": home, "GEDCOM_SHELL_STANDALONE": "1", "NO_COLOR": "1"])
    }

    /// The Swift shell as `gedcom-shell -S FILE -c COMMAND` runs it (Java's
    /// `Main.standalone`): home is the first person, the run is scripted,
    /// and unsaved edits are warned about at the end.
    static func swiftShell(_ file: String, _ command: String) -> Result {
        let out = OutputBuffer(), err = OutputBuffer()
        let g: Genealogy
        do {
            g = try Genealogy.load(file)
        } catch {
            return Result(out: "", err: "gedcom-shell: cannot read " + file + ": " + errorMessage(error) + "\n", code: 2)
        }
        let nav = Navigator(FileSystem(g), g.people().first)
        let shell = Shell(nav, PrintStream(out), PrintStream(err), Style.PLAIN, Editor { _ in
            throw IllegalStateException("no terminal to run an editor in; pass FIELD=VALUE instead (see: help edit)")
        })
        shell.scripted(true)
        let ok = shell.execute(command)
        shell.warnIfDirty()
        return Result(out: out.string(), err: err.string(), code: ok ? 0 : 1)
    }

    /// A saved file with the edit stamps (`CHAN` date and time, which say
    /// when each side ran) blanked out.
    static func unstamped(_ path: String) -> [UInt8]? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        var text = String(decoding: data, as: UTF8.self)
        text = text.jReplaceAll("(1 CHAN(?:\\r\\n|\\r|\\n)2 DATE )[^\\r\\n]*", "$1#")
        text = text.jReplaceAll("(3 TIME )[^\\r\\n]*", "$1#")
        // the bytes outside the stamps must match exactly; compare them raw where the text is the same
        return text == String(decoding: data, as: UTF8.self) ? [UInt8](data) : Array(text.utf8)
    }

    static let fixtures = ["bonaparteFamily.ged", "bourbonRoyalty.ged", "danishRoyalty.ged", "gedcom7.ged", "genealogyJohnDoe.ged",
                           "habsburgRoyalty.ged", "mediciFamily.ged", "romanovRoyalty.ged", "test_divorce.ged", "windsorRoyalty.ged"]

    /// Read-only command lines, run on every fixture.
    static let reads = [
        "ls", "ls -l", "ls /", "ls /people", "ls -l /people -s birth", "ls /people -s surname -r", "ls /people -s birthday",
        "ls /people -s death -r", "ls /people -s id -r", "ls -s name /people", "ls /families", "ls /families -s rel",
        "ls /families -s id -r", "ls /sources", "ls /notes -s title", "ls /media", "ls children siblings spouses parents families",
        "show", "show -r", "show /", "show -r /", "show father", "show mother", "show father mother",
        "tree", "tree -a", "tree -a -n 6", "tree --all", "tree -d --all -S", "tree -n 2 /families/1",
        "tree -a /families/1", "find a", "find -b 1700..1800", "find -x F -s birth -r", "find -x M -l", "find -p a -l",
        "find --ancestors-of ~", "find --descendants-of ~ -s birth", "find -d ..1700 -s death", "find zzz",
        "find maria; cd /found/1; pwd; show", "help", "help ls", "help edit", "help find", "help tree", "help ?",
        "cd father; pwd; pwd -P; ls", "cd 1; ls; cd ..; pwd", "cd /people/2; show; cd -; pwd",
        "cd /families/1; ls; show; ls children", "cd /sources/1; ls; show", "cd /notes/1; show", "cd /media/1; show",
        "ls nowhere", "cd 999", "show /people", "tree /people", "frobnicate", "ls --bogus", "ls | head", "find",
        "tree -n x", "cd \"unterminated", "find -b 1900..1800", "ls -s colour",
    ]

    /// Edits, each followed by `save OUT`: the saved files must match too.
    static let edits = [
        "edit ~ birthplace=\"Paris, France\" born=\"12 jun 1850\" occupation=Sailor",
        "edit ~ given=\"Zoë Ann\" surname=Müller sex=U deceased=yes",
        "edit ~ born=\"@#DJULIAN@ 5 oct 1582\" died=\"abt 1650\" buried=1651 burialplace=Somewhere",
        "edit ~ census.date=1881 census.place=London emigrated=1890 religion=Methodist residence=Rome",
        "edit ~ birthplace=\"" + String(repeating: "Lorem ipsum dolor sit amet ", count: 12) + "\"",
        "add child \"Maria /Rossi/\" sex=F born=1900; add spouse \"Juan Perez\" sex=M",
        "add father \"Pa /Papa/\"; add mother \"Ma /Mama/\"; add sibling Sib",
        "add person \"Ana Ruiz\" sex=F; link /people/1 siblings",
        "unlink father", "unlink mother", "cd /people/3; unlink spouses/1", "unlink families/1",
        "cd /families/1; unlink husband; unlink wife",
        "edit /families/1 married=\"1 jan 1900\" marriage.place=Roma divorced=yes",
        "edit /families/2 divorce.date=1920; edit /families/2 divorced=no divorce.date=",
        "edit /families/1 hidden=yes; edit /families/2 hide=y divorced=yes; ls /families",
        "edit /families/1 hidden=yes; edit /families/1 hidden=yes; edit /families/1 hidden=no; edit /families/2 hidden=maybe",
        "cd /people/2; edit sex=F; cd /people/4; edit deceased=no",
        "edit ~ born=yesterday", "edit ~ colour=red", "add child", "link I1 nowhere",
    ]
}

@Suite(.enabled(if: Golden.available, "needs java and core/target/gedcom-shell.jar"))
struct GoldenTests {
    /// Per-fixture command lines that walk every record: `show` and
    /// `show -r` of each person, family, note, source and picture.
    private func everyRecord(_ file: String) throws -> [String] {
        let g = try Genealogy.load(file)
        var people: [String] = [], raw: [String] = []
        for p in g.people() { people.append("show @" + p.key() + "@"); people.append("ls @" + p.key() + "@") }
        for f in g.families() { people.append("show @" + f.key() + "@"); raw.append("show -r @" + f.key() + "@") }
        for k in RecordKind.allCases {
            for r in g.records(k) { people.append("show /" + k.dirName + "/" + Genealogy.key(r.xref!)) }
        }
        for p in g.people() { raw.append("show -r @" + p.key() + "@") }
        return [people.joined(separator: "; "), raw.joined(separator: "; ")]
    }

    private struct Case {
        let fixture: String
        let command: String
        let save: Bool
    }

    @Test func testSwiftShellMatchesJava() throws {
        var cases: [Case] = []
        for f in Golden.fixtures {
            let file = Fixtures.path(f)
            for c in Golden.reads + (try everyRecord(file)) { cases.append(Case(fixture: file, command: c, save: false)) }
            for c in Golden.edits { cases.append(Case(fixture: file, command: c, save: true)) }
        }
        let dir = tempDir()
        var javaResults = [Golden.Result?](repeating: nil, count: cases.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: cases.count) { i in
            let c = cases[i]
            let cmd = c.save ? c.command + "; save " + dir + "/java-\(i).ged" : c.command
            let r = Golden.javaShell(c.fixture, cmd)
            lock.lock()
            javaResults[i] = r
            lock.unlock()
        }
        var mismatches: [String] = []
        var savedCompared = 0, javaSpoke = 0
        for (i, c) in cases.enumerated() {
            let cmd = c.save ? c.command + "; save " + dir + "/swift-\(i).ged" : c.command
            var s = Golden.swiftShell(c.fixture, cmd)
            var j = javaResults[i]!
            if c.save {
                for r in [\Golden.Result.out, \Golden.Result.err] {
                    s[keyPath: r] = s[keyPath: r].jReplace(dir + "/swift-\(i).ged", "OUT")
                    j[keyPath: r] = j[keyPath: r].jReplace(dir + "/java-\(i).ged", "OUT")
                }
                let js = Golden.unstamped(dir + "/java-\(i).ged"), ss = Golden.unstamped(dir + "/swift-\(i).ged")
                if js != nil && ss != nil { savedCompared += 1 }
                if js != ss { mismatches.append(describe(c, "saved file differs", js.map { String(decoding: $0, as: UTF8.self) } ?? "(none)",
                                                         ss.map { String(decoding: $0, as: UTF8.self) } ?? "(none)")) }
            }
            if !(j.out + j.err).isEmpty { javaSpoke += 1 }
            if !s.out.jEquals(j.out) { mismatches.append(describe(c, "stdout differs", j.out, s.out)) }
            if !s.err.jEquals(j.err) { mismatches.append(describe(c, "stderr differs", j.err, s.err)) }
            if s.code != j.code { mismatches.append(describe(c, "status \(j.code) (Java) vs \(s.code) (Swift)", "", "")) }
        }
        let report = dir + "/golden-report.txt"
        writeFile(report, mismatches.joined(separator: "\n\n"))
        print("golden: \(cases.count) command lines on \(Golden.fixtures.count) fixtures (\(javaSpoke) with output, "
              + "\(savedCompared) saved files compared), \(mismatches.count) mismatches (report: \(report))")
        XCTAssertTrue(javaSpoke == cases.count, "every command line says something")
        XCTAssertTrue(savedCompared > Golden.edits.count * Golden.fixtures.count / 2, "most edits save a file on both sides")
        XCTAssertTrue(mismatches.isEmpty, "\(mismatches.count) mismatches; first:\n" + (mismatches.first ?? ""))
    }

    private func describe(_ c: Case, _ what: String, _ java: String, _ swift: String) -> String {
        let jl = java.jLines(), sl = swift.jLines()
        var first = 0
        while first < jl.count && first < sl.count && jl[first].jEquals(sl[first]) { first += 1 }
        let jLine = first < jl.count ? jl[first] : "(end)"
        let sLine = first < sl.count ? sl[first] : "(end)"
        return (c.fixture as NSString).lastPathComponent + " $ " + c.command.prefix(200) + "\n  " + what
            + (java.isEmpty && swift.isEmpty ? "" : " at line \(first + 1):\n  java:  " + jLine + "\n  swift: " + sLine)
    }
}
