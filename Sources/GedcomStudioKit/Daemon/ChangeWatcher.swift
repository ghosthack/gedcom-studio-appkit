import Foundation
import GedcomClient

/// Follows the current file's revision with the daemon's `changes` long poll,
/// so edits from other front ends (the shell, the web app, another window)
/// show up here; and, when the daemon goes away, brings the connection back
/// with growing pauses: first looking for a running daemon, then starting one.
///
/// Callbacks run on the main thread.
public final class ChangeWatcher: @unchecked Sendable {

    /// What the watcher reports.
    public struct Listener {
        /// The file's revision passed the one known.
        var changed: @MainActor (String, Int64) -> Void
        /// The daemon no longer has the file (closed elsewhere).
        var gone: @MainActor (String, String) -> Void
        /// The connection is back (perhaps to a new daemon): reload everything.
        var reconnected: @MainActor () -> Void
    }

    /// Pauses between reconnection attempts, in seconds.
    static let backoffSteps = [1, 2, 4, 8, 15, 30]

    /// Attempts that only look for a running daemon before starting one.
    static let lookBeforeStart = 2

    private let api: Api
    private let listener: Listener
    private let cond = NSCondition()
    private var fileId: String?
    private var knownRevision: Int64 = 0
    private var stopped = false
    /// Bumped on every switch, so a pause or a poll in progress notices.
    private var epoch = 0
    private var inFlight: DaemonClient.Cancel?
    private var thread: Thread?

    init(_ api: Api, _ listener: Listener) {
        self.api = api
        self.listener = listener
    }

    func start() {
        let t = Thread { [weak self] in self?.loop() }
        t.name = "gedcom-changes"
        thread = t
        t.start()
    }

    func stop() {
        cond.lock()
        stopped = true
        epoch += 1
        let c = inFlight
        cond.broadcast()
        cond.unlock()
        c?.cancel()
    }

    /// Follows `id` from `revision` on (or nothing, with nil).
    func watch(_ id: String?, _ revision: Int64) {
        cond.lock()
        let other = id != fileId
        fileId = id
        knownRevision = revision
        var c: DaemonClient.Cancel?
        if other {
            epoch += 1
            c = inFlight
        }
        cond.broadcast()
        cond.unlock()
        c?.cancel()
    }

    /// The window learnt a newer revision itself (its own edit): don't report it again.
    func saw(_ revision: Int64) {
        cond.lock()
        if revision > knownRevision { knownRevision = revision }
        cond.unlock()
    }

    var known: Int64 { cond.lock(); defer { cond.unlock() }; return knownRevision }

    private func loop() {
        var failures = 0
        while true {
            cond.lock()
            if stopped { cond.unlock(); return }
            cond.unlock()
            let conn = api.connection
            if !conn.connected {
                failures = reconnect(failures)
                continue
            }
            cond.lock()
            guard let id = fileId else {
                if !stopped { _ = cond.wait(until: Date().addingTimeInterval(30)) }
                cond.unlock()
                continue
            }
            let after = knownRevision
            let myEpoch = epoch
            let cancel = DaemonClient.Cancel()
            inFlight = cancel
            cond.unlock()
            do {
                let rev = try api.changes(id, after: after, wait: 25, cancel: cancel)
                cond.lock()
                if id == fileId && rev > knownRevision {
                    knownRevision = rev
                    cond.unlock()
                    let l = listener
                    Bg.later { l.changed(id, rev) }
                } else {
                    if rev < after && id == fileId {
                        // the daemon started afresh: revisions count from the file's reopening
                        knownRevision = rev
                    }
                    cond.unlock()
                }
                failures = 0
            } catch let e as DaemonClient.ApiException {
                cond.lock()
                let current = id == fileId
                if e.status == 404 && current { fileId = nil }
                cond.unlock()
                if e.status == 404 && current {
                    let l = listener
                    Bg.later { l.gone(id, e.message) }
                } else {
                    _ = pause(2, myEpoch)
                }
            } catch {
                if cancel.isCancelled { continue }  // switched files, or stopping
                if conn.connected { _ = pause(1, myEpoch) }
            }
        }
    }

    /// One reconnection attempt after the right pause; returns the new failure count.
    private func reconnect(_ failures: Int) -> Int {
        let conn = api.connection
        cond.lock()
        let myEpoch = epoch
        cond.unlock()
        var s = ChangeWatcher.backoff(failures)
        while s > 0 {
            conn.reconnecting("The daemon is not answering; trying again in \(s) s…")
            if !pause(1, myEpoch) { return failures }
            s -= 1
        }
        conn.reconnecting(failures >= ChangeWatcher.lookBeforeStart ? "Starting the daemon…" : "Looking for the daemon…")
        if conn.reconnect(failures >= ChangeWatcher.lookBeforeStart) {
            let l = listener
            Bg.later { l.reconnected() }
            return 0
        }
        return failures + 1
    }

    /// Sleeps `seconds`; false if stopped or switched meanwhile.
    private func pause(_ seconds: Double, _ myEpoch: Int) -> Bool {
        let until = Date().addingTimeInterval(seconds)
        cond.lock()
        defer { cond.unlock() }
        while !stopped && epoch == myEpoch {
            if !cond.wait(until: until) { return true }
        }
        return false
    }

    /// For tests: the pause before attempt `n` (0-based).
    static func backoff(_ n: Int) -> Int {
        backoffSteps[min(n, backoffSteps.count - 1)]
    }
}
