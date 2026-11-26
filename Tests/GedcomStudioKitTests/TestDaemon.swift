import Foundation
import GedcomClient
import GedcomJSON

/// A Java gedcom-shell daemon for the tests that talk to a real one (the Swift
/// daemon is being written alongside). Started once, in a temp home on a free
/// port, never the user's; stopped when the tests exit. Nil (tests skip) without
/// java or the jar.
enum TestDaemon {
    static let jar = ProcessInfo.processInfo.environment["GEDCOM_SHELL_JAR"]
        ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../gedcom-studio/core/target/gedcom-shell.jar").standardizedFileURL.path

    static var available: Bool { shared != nil }

    nonisolated(unsafe) static let shared: (home: Home, client: DaemonClient)? = start()

    static func javaPath() -> String? {
        for p in ["/usr/bin/java", "/opt/homebrew/bin/java", "/usr/local/bin/java"] where FileManager.default.isExecutableFile(atPath: p) {
            // /usr/bin/java is a stub that fails without a JDK
            let t = Process()
            t.executableURL = URL(fileURLWithPath: p)
            t.arguments = ["-version"]
            t.standardOutput = FileHandle.nullDevice
            t.standardError = FileHandle.nullDevice
            if (try? t.run()) != nil { t.waitUntilExit(); if t.terminationStatus == 0 { return p } }
        }
        return nil
    }

    static func freePort() -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) } }
        _ = withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
        return Int(UInt16(bigEndian: addr.sin_port))
    }

    private static func start() -> (Home, DaemonClient)? {
        guard FileManager.default.fileExists(atPath: jar), let java = javaPath() else { return nil }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gsh-swift-test-\(getpid())")
        try? FileManager.default.removeItem(at: dir)
        let home = Home(dir)
        try? home.create()
        try? "port=\(freePort())\n".write(to: home.settingsFile, atomically: true, encoding: .utf8)
        guard let c = try? DaemonClient.ensure(home, timeout: 30, command: [java, "-jar", jar, "daemon", "run", "--background"]) else { return nil }
        atexit {
            if let c = TestDaemon.shared?.client { _ = try? c.post("daemon/stop", Json.obj("force", true)) }
        }
        return (home, c)
    }

    /// A copy of a fixture in a fresh temp dir, so edits and saves don't touch the original.
    static func copyFixture(_ name: String) -> String {
        // The fixtures live with the core tests; this target has no resources of its own.
        let src = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("GedcomCoreTests/fixtures/" + name)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gsh-fixture-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dst = dir.appendingPathComponent(name)
        try! FileManager.default.copyItem(at: src, to: dst)
        return dst.path
    }
}
