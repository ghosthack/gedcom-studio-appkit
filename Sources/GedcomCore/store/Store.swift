import Foundation

/// The one door to a [Genealogy] that several front ends share: the shell,
/// the web app and the desktop app all reach the same records through it.
///
/// [Genealogy] is not thread-safe, so every use goes through [read] (any
/// number at once) or [write] (one at a time, nobody reading). The
/// genealogy's [Genealogy.revision] says whether anything changed;
/// [awaitChange] lets a front end wait for that instead of polling.
public final class Store: @unchecked Sendable {
    private let g: Genealogy
    private let lock = ReentrantReadWriteLock()
    private let changed = NSCondition()
    /// The revision last published to waiters.
    private var published: Int64

    public init(_ g: Genealogy) {
        self.g = g
        self.published = g.revision()
    }

    /// The genealogy itself, for code that already holds the lock (a shell
    /// command runs inside [write]).
    public func genealogy() -> Genealogy { g }

    /// Runs `f` with the records unchanging; others may read meanwhile.
    public func read<T>(_ f: (Genealogy) throws -> T) rethrows -> T {
        lock.lockRead()
        defer { lock.unlockRead() }
        return try f(g)
    }

    /// Runs `f` alone; it may change the records. Waiters in
    /// [awaitChange] wake once it returns, if it changed anything.
    public func write<T>(_ f: (Genealogy) throws -> T) rethrows -> T {
        lock.lockWrite()
        defer {
            let now = g.revision()
            lock.unlockWrite()
            publish(now)
        }
        return try f(g)
    }

    /// For a long wait inside [write], such as a person editing a form in
    /// their text editor: lets everyone else in meanwhile, then takes the
    /// lock back. What the caller read before may be stale afterwards.
    public func outside<T>(_ wait: () throws -> T) rethrows -> T {
        let holds = lock.writeHoldCount()
        if holds == 0 { return try wait() }
        let now = g.revision()
        for _ in 0..<holds { lock.unlockWrite() }
        publish(now)
        defer { for _ in 0..<holds { lock.lockWrite() } }
        return try wait()
    }

    /// The current revision (see [Genealogy.revision]).
    public func revision() -> Int64 {
        changed.lock()
        defer { changed.unlock() }
        return published
    }

    /// Waits until the revision is past `after`, or `timeout` (seconds)
    /// passes; returns the revision then.
    public func awaitChange(_ after: Int64, _ timeout: TimeInterval) -> Int64 {
        let deadline = Date().addingTimeInterval(timeout)
        changed.lock()
        defer { changed.unlock() }
        while published <= after {
            if Date() >= deadline { break }
            _ = changed.wait(until: deadline)
        }
        return published
    }

    private func publish(_ revision: Int64) {
        changed.lock()
        defer { changed.unlock() }
        if revision == published { return }
        published = revision
        changed.broadcast()
    }
}

/// Java's `ReentrantReadWriteLock` as the store uses it: a writer may take
/// the lock again (and read under it), a reader may read again, and a
/// waiting writer goes ahead of new readers.
final class ReentrantReadWriteLock: @unchecked Sendable {
    private let cond = NSCondition()
    private var writer: pthread_t?
    private var writeHolds = 0
    private var readers: [UInt: Int] = [:] // per thread
    private var readerTotal = 0
    private var writersWaiting = 0

    private static func me() -> pthread_t { pthread_self() }
    private static func key(_ t: pthread_t) -> UInt { UInt(bitPattern: Int(bitPattern: t)) }

    private func isWriter() -> Bool {
        if let w = writer { return pthread_equal(w, Self.me()) != 0 }
        return false
    }

    func lockRead() {
        cond.lock()
        defer { cond.unlock() }
        let k = Self.key(Self.me())
        if isWriter() || readers[k, default: 0] > 0 {
            readers[k, default: 0] += 1
            readerTotal += 1
            return
        }
        while writer != nil || writersWaiting > 0 { cond.wait() }
        readers[k, default: 0] += 1
        readerTotal += 1
    }

    func unlockRead() {
        cond.lock()
        defer { cond.unlock() }
        let k = Self.key(Self.me())
        let n = readers[k, default: 0] - 1
        if n <= 0 { readers.removeValue(forKey: k) } else { readers[k] = n }
        readerTotal -= 1
        cond.broadcast()
    }

    func lockWrite() {
        cond.lock()
        defer { cond.unlock() }
        if isWriter() {
            writeHolds += 1
            return
        }
        writersWaiting += 1
        while writer != nil || readerTotal > 0 { cond.wait() }
        writersWaiting -= 1
        writer = Self.me()
        writeHolds = 1
    }

    func unlockWrite() {
        cond.lock()
        defer { cond.unlock() }
        guard isWriter() else { return }
        writeHolds -= 1
        if writeHolds == 0 {
            writer = nil
            cond.broadcast()
        }
    }

    /// How many times the current thread holds the write lock.
    func writeHoldCount() -> Int {
        cond.lock()
        defer { cond.unlock() }
        return isWriter() ? writeHolds : 0
    }
}
