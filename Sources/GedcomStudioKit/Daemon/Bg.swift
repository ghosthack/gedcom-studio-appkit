import Foundation

/// Runs blocking work (daemon calls, image decoding) on background threads and
/// hands the result back on the main thread. Nothing in the UI waits on the daemon.
public enum Bg {
    static let queue = DispatchQueue(label: "gedcom.bg", qos: .userInitiated, attributes: .concurrent)

    /// Runs `work` in the background, then `ok` or `failed` on the main thread.
    public static func run<T>(_ work: @escaping () throws -> T, _ ok: @escaping @MainActor (T) -> Void,
                              _ failed: @escaping @MainActor (Error) -> Void) {
        queue.async {
            do {
                let result = try work()
                nonisolated(unsafe) let r = result
                DispatchQueue.main.async { MainActor.assumeIsolated { ok(r) } }
            } catch {
                DispatchQueue.main.async { MainActor.assumeIsolated { failed(error) } }
            }
        }
    }

    public static func execute(_ r: @escaping () -> Void) {
        queue.async(execute: r)
    }

    /// Runs `r` on the main thread (Swing's `invokeLater`).
    public static func later(_ r: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { r() } }
    }
}
