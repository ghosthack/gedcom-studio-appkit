import Foundation
import GedcomClient
import GedcomJSON

/// The app's line to the daemon. Holds the current `DaemonClient` (replaced
/// when the daemon comes back after going away) and tells listeners, on the
/// main thread, whether it is up.
///
/// Every call goes through here so that a dropped connection is noticed once,
/// wherever it happens; `ChangeWatcher` then brings it back.
public final class Connection: @unchecked Sendable {

    public enum State { case connected, lost, reconnecting }

    public struct Status: Equatable {
        public let state: State
        public let text: String
    }

    public let home: Home
    private let lock = NSLock()
    private var currentClient: DaemonClient?
    private var currentStatus: Status
    private var listeners: [@MainActor (Status) -> Void] = []

    public init(home: Home, client: DaemonClient?) {
        self.home = home
        currentClient = client
        currentStatus = Connection.connectedStatus(client)
    }

    public var status: Status { lock.lock(); defer { lock.unlock() }; return currentStatus }
    public var connected: Bool { status.state == .connected }

    public func onStatus(_ listener: @escaping @MainActor (Status) -> Void) {
        lock.lock()
        listeners.append(listener)
        lock.unlock()
    }

    public func client() throws -> DaemonClient {
        lock.lock()
        defer { lock.unlock() }
        guard let c = currentClient else { throw DaemonClient.IOError("not connected to the daemon") }
        return c
    }

    // ---- calls ------------------------------------------------------------------

    private func call<T>(_ f: (DaemonClient) throws -> T, interrupted: () -> Bool = { false }) throws -> T {
        do {
            return try f(try client())
        } catch let e as DaemonClient.ApiException {
            throw e
        } catch {
            if !interrupted() { lost(error) }
            throw error
        }
    }

    public func get(_ path: String) throws -> JsonObject { try call { try $0.get(path) } }

    public func getLong(_ path: String, cancel: DaemonClient.Cancel? = nil) throws -> JsonObject {
        try call({ try $0.getLong(path, cancel: cancel) }, interrupted: { cancel?.isCancelled ?? false })
    }

    public func post(_ path: String, _ body: JsonObject) throws -> JsonObject { try call { try $0.post(path, body) } }

    public func bytes(_ absolutePath: String) throws -> Data? {
        do {
            return try client().bytes(absolutePath)
        } catch {
            lost(error)
            throw error
        }
    }

    // ---- state ------------------------------------------------------------------

    /// A call failed without an answer: the daemon has gone (or is unreachable).
    public func lost(_ cause: Error) {
        if status.state == .connected {
            setStatus(Status(state: .lost, text: "Lost the daemon: " + Api.message(cause)))
        }
    }

    public func reconnecting(_ text: String) {
        setStatus(Status(state: .reconnecting, text: text))
    }

    /// Looks for the daemon again; with `start`, starts one if none is running.
    /// True once connected.
    public func reconnect(_ start: Bool) -> Bool {
        let found = start ? try? DaemonClient.ensure(home, timeout: 20) : DaemonClient.running(home)
        guard let found else { return false }
        lock.lock()
        currentClient = found
        lock.unlock()
        setStatus(Connection.connectedStatus(found))
        return true
    }

    private static func connectedStatus(_ c: DaemonClient?) -> Status {
        let host = c.map { ($0.base.host ?? "") + ":" + String($0.base.port ?? 0) } ?? ""
        return Status(state: .connected, text: "Connected to the daemon at " + host + (c.map { " (pid \($0.pid))" } ?? ""))
    }

    private func setStatus(_ s: Status) {
        lock.lock()
        currentStatus = s
        let ls = listeners
        lock.unlock()
        Bg.later { ls.forEach { $0(s) } }
    }
}
