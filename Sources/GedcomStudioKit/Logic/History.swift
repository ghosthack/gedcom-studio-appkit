/// Back and forward through the places visited, like a browser: going somewhere
/// new drops the forward list; revisiting the current place adds nothing.
public final class History<T: Equatable> {
    private static var limit: Int { 200 }

    private var entries: [T] = []
    private var index = -1

    public init() {}

    /// Records a visit to `place`.
    public func visit(_ place: T) {
        if index >= 0 && entries[index] == place { return }
        while entries.count > index + 1 { entries.removeLast() }
        entries.append(place)
        if entries.count > History.limit { entries.removeFirst() }
        index = entries.count - 1
    }

    /// Replaces the current place (a page that changed its own view, such as a
    /// chart's depth) without adding a step.
    public func replace(_ place: T) {
        if index < 0 { visit(place) } else { entries[index] = place }
    }

    public var current: T? { index < 0 ? nil : entries[index] }
    public var canGoBack: Bool { index > 0 }
    public var canGoForward: Bool { index >= 0 && index < entries.count - 1 }

    public func back() -> T? {
        guard canGoBack else { return nil }
        index -= 1
        return entries[index]
    }

    public func forward() -> T? {
        guard canGoForward else { return nil }
        index += 1
        return entries[index]
    }

    public func clear() {
        entries.removeAll()
        index = -1
    }
}
