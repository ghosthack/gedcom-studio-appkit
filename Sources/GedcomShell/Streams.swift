import Foundation
import GedcomCore

/// Collected output, as Java's `ByteArrayOutputStream` under a `PrintStream`.
public final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""

    public init() {}

    func append(_ s: String) {
        lock.lock()
        text += s
        lock.unlock()
    }

    /// Everything written so far.
    public func string() -> String {
        lock.lock()
        defer { lock.unlock() }
        return text
    }

    public func reset() {
        lock.lock()
        text = ""
        lock.unlock()
    }

    /// The text so far, emptied (as the daemon's sessions drain theirs).
    public func drain() -> String {
        lock.lock()
        defer { lock.unlock() }
        let s = text
        text = ""
        return s
    }
}

/// Java's `PrintStream` as the shell uses it: `print`, `println`, `flush`.
public final class PrintStream: @unchecked Sendable {
    private let sink: (String) -> Void
    private let flusher: () -> Void

    public init(_ sink: @escaping (String) -> Void, flush: @escaping () -> Void = {}) {
        self.sink = sink
        self.flusher = flush
    }

    /// Writes into `buffer`.
    public convenience init(_ buffer: OutputBuffer) {
        self.init({ buffer.append($0) })
    }

    /// Writes to a file descriptor, UTF-8.
    public convenience init(fd: Int32) {
        self.init({ s in
            let bytes = Array(s.utf8)
            bytes.withUnsafeBytes { buf in
                var off = 0
                while off < buf.count {
                    let n = Darwin.write(fd, buf.baseAddress! + off, buf.count - off)
                    if n <= 0 { break }
                    off += n
                }
            }
        })
    }

    public static let standardOutput = PrintStream(fd: STDOUT_FILENO)
    public static let standardError = PrintStream(fd: STDERR_FILENO)

    public func print(_ s: String) { sink(s) }
    public func println(_ s: String = "") { sink(s + "\n") }
    public func flush() { flusher() }
}

/// A source of input bytes for the [LineEditor], as Java's `InputStream`.
public protocol ByteInput: AnyObject {
    /// The next byte, or -1 at end of input.
    func read() -> Int
    /// How many bytes can be read without waiting.
    func available() -> Int
}

/// Bytes from memory, as `ByteArrayInputStream`. Open, so tests can make
/// `available()` say what a slow link would.
open class ByteArrayInput: ByteInput {
    private let bytes: [UInt8]
    private var at = 0

    public init(_ bytes: [UInt8]) { self.bytes = bytes }
    public convenience init(_ text: String) { self.init(Array(text.utf8)) }

    open func read() -> Int {
        guard at < bytes.count else { return -1 }
        defer { at += 1 }
        return Int(bytes[at])
    }

    open func available() -> Int { bytes.count - at }
}

/// Bytes from a file descriptor (the terminal).
public final class FileInput: ByteInput {
    private let fd: Int32
    public init(fd: Int32 = STDIN_FILENO) { self.fd = fd }

    public func read() -> Int {
        var b: UInt8 = 0
        while true {
            let n = Darwin.read(fd, &b, 1)
            if n == 1 { return Int(b) }
            if n < 0 && errno == EINTR { continue }
            return -1
        }
    }

    public func available() -> Int {
        var n: Int32 = 0
        return ioctl(fd, 0x4004_667F /* FIONREAD */, &n) == 0 ? Int(n) : 0
    }
}
