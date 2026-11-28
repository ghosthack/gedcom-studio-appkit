import Foundation
import GedcomCore

/// Command history, optionally persisted one command per line.
/// Lines starting with a space are not recorded (as in bash with
/// `HISTCONTROL=ignorespace`), nor is an immediate repeat.
public final class History {
    public static let MAX = 1000

    private var list: [String] = []
    private let file: String?

    public init(_ file: String?) {
        self.file = file
        guard let file, let data = FileManager.default.contents(atPath: file) else { return }
        var lines = String(decoding: data, as: UTF8.self).jLines()
        if lines.isEmpty { return }
        lines = Array(lines)
        list.append(contentsOf: lines.suffix(History.MAX))
        // keep the file from growing forever
        if lines.count > 2 * History.MAX {
            FileManager.default.createFile(atPath: file, contents: Data(list.map { $0 + "\n" }.joined().utf8))
        }
    }

    public static func inMemory() -> History { History(nil) }

    public func entries() -> [String] { list }

    public func size() -> Int { list.count }

    public func get(_ i: Int) -> String { list[i] }

    public func add(_ line: String) {
        if line.jIsBlank || line.jStartsWith(" ") || line.jContains("\n") { return }
        if let last = list.last, last.jEquals(line) { return }
        list.append(line)
        if list.count > History.MAX { list.removeFirst() }
        guard let file else { return }
        // e.g. read-only home: keep history for this session only
        if let h = FileHandle(forWritingAtPath: file) {
            h.seekToEndOfFile()
            h.write(Data((line + "\n").utf8))
            try? h.close()
        } else {
            FileManager.default.createFile(atPath: file, contents: Data((line + "\n").utf8))
        }
    }
}
