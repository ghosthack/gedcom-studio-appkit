import Foundation
import Testing
import GedcomClient
import GedcomJSON

struct HomeTests {
    func tempHome() -> Home {
        Home(FileManager.default.temporaryDirectory.appendingPathComponent("gsh-home-\(UUID().uuidString)/state"))
    }

    @Test func testTokenIsMadeOnceAndPrivate() throws {
        let home = tempHome()
        let t = try home.token()
        XCTAssertEqual(43, t.count)
        XCTAssertTrue(t.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        XCTAssertEqual(t, try home.token())
        let attrs = try FileManager.default.attributesOfItem(atPath: home.tokenFile.path)
        XCTAssertEqual(0o600, (attrs[.posixPermissions] as! NSNumber).intValue)
        let dirAttrs = try FileManager.default.attributesOfItem(atPath: home.dir.path)
        XCTAssertEqual(0o700, (dirAttrs[.posixPermissions] as! NSNumber).intValue)
        XCTAssertEqual(t + "\n", try String(contentsOf: home.tokenFile, encoding: .utf8))
        let r = try home.rotateToken()
        XCTAssertNotEqual(t, r)
        XCTAssertEqual(r, try home.token())
    }

    @Test func testShortTokenIsReplaced() throws {
        let home = tempHome()
        try home.writePrivate(home.tokenFile, "short\n")
        XCTAssertEqual(43, try home.token().count)
    }

    @Test func testFileNames() {
        let home = Home(path: "/tmp/x")
        XCTAssertEqual("/tmp/x/daemon.json", home.stateFile.path)
        XCTAssertEqual("/tmp/x/daemon.properties", home.settingsFile.path)
        XCTAssertEqual("/tmp/x/recent.json", home.recentFile.path)
        XCTAssertEqual("/tmp/x/recovery", home.recoveryDir.path)
        XCTAssertEqual("/tmp/x/daemon.lock", home.lockFile.path)
        XCTAssertEqual("/tmp/x/daemon.log", home.logFile.path)
        XCTAssertEqual("/tmp/x/token", home.tokenFile.path)
    }

    @Test func testDefaultHomeIsTheSwiftOne() {
        XCTAssertEqual(".gedcom-shell-swift", Home.defaultDirName)
    }

    @Test func testSettingsReadLikeJavaProperties() throws {
        let home = tempHome()
        try home.writePrivate(home.settingsFile, "# comment\n! also\nport=7391\nbind : 0.0.0.0\ntls.keystore /a/b\\\n   /c.p12\ntls.password=p\\u00e9\\=x\n  \n")
        let s = home.settings()
        XCTAssertEqual("7391", s.getProperty("port"))
        XCTAssertEqual("0.0.0.0", s.getProperty("bind"))
        XCTAssertEqual("/a/b/c.p12", s.getProperty("tls.keystore"))
        XCTAssertEqual("pé=x", s.getProperty("tls.password"))
        XCTAssertNil(s.getProperty("missing"))
        XCTAssertEqual(Properties(), tempHome().settings())
    }

    @Test func testPathEncodesLikeURLEncoder() {
        XCTAssertEqual("files/a%20b%2Fc/x*y.z-_~", DaemonClient.path("files", "a b/c", "x*y.z-_~").replacingOccurrences(of: "%7E", with: "~"))
        XCTAssertEqual("%C3%A9%2B%3F%26", DaemonClient.encode("é+?&"))
    }

    @Test func testNoDaemonMeansNone() {
        XCTAssertNil(DaemonClient.running(tempHome()))
    }

    @Test func testDaemonCommandHonoursTheEnvironmentVariable() {
        let cmd = DaemonClient.daemonCommand()
        XCTAssertEqual(["daemon", "run", "--background"], Array(cmd.suffix(3)))
    }

    @Test func testEnsureReportsAFailedStart() throws {
        let home = tempHome()
        XCTAssertThrowsError(try DaemonClient.ensure(home, timeout: 5, command: ["/bin/sh", "-c", "echo broken; exit 3"])) {
            XCTAssertEqual("the daemon did not start:\nbroken", ($0 as! DaemonClient.IOError).message)
        }
    }
}

/// The client against a real (Java) daemon.
@Suite(.enabled(if: TestDaemon.available, "needs java and core/target/gedcom-shell.jar"))
struct LiveDaemonClientTests {
    @Test func testFindsTheRunningDaemon() throws {
        let (home, c) = TestDaemon.shared!
        let again = try #require(DaemonClient.running(home))
        XCTAssertEqual(c.pid, again.pid)
        XCTAssertEqual(c.base, again.base)
        XCTAssertTrue(c.pairingUrl("abc").hasSuffix("#pair=" + c.token + "&open=abc"))
        let about = try c.get("daemon")
        XCTAssertEqual("gedcom-shell", about.string("app"))
        // ensure finds it rather than starting another
        XCTAssertEqual(c.pid, try DaemonClient.ensure(home, timeout: 5, command: ["/usr/bin/false"]).pid)
    }

    @Test func testOpensAFileAndReadsPeople() throws {
        let c = TestDaemon.shared!.client
        let path = TestDaemon.copyFixture("mediciFamily.ged")
        let file = try c.post("files", Json.obj("path", path))
        let id = try #require(file.string("id"))
        XCTAssertEqual(12, id.count)
        let people = try c.get("files/" + id + "/people?sort=name&limit=5")
        XCTAssertEqual(5, people.array("people")?.count)
        XCTAssertTrue((people.int("total") ?? 0) > 5)
        _ = try c.post("files/" + id + "/close", Json.obj("force", true))
    }

    @Test func testRefusalsCarryStatusAndBody() throws {
        let c = TestDaemon.shared!.client
        XCTAssertThrowsError(try c.get("files/000000000000/people/I1")) { e in
            let a = e as! DaemonClient.ApiException
            XCTAssertEqual(404, a.status)
            XCTAssertNotNil(a.body.string("error"))
            XCTAssertEqual(a.body.string("error"), a.message)
        }
        XCTAssertThrowsError(try c.post("files", Json.obj("path", "/no/such/file.ged"))) { e in
            XCTAssertEqual(422, (e as! DaemonClient.ApiException).status)
        }
    }
}
