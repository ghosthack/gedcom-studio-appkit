/// An insertion-ordered map, as Java's `LinkedHashMap`: the forms and edits
/// keep the order fields were given in, which decides, for one, which of
/// two bad values is reported. A dictionary literal keeps its source order.
public struct LinkedMap<Key: Hashable, Value>: Sequence, ExpressibleByDictionaryLiteral {
    public private(set) var keys: [Key] = []
    private var storage: [Key: Value] = [:]

    public init() {}

    public init(dictionaryLiteral elements: (Key, Value)...) {
        for (k, v) in elements { self[k] = v }
    }

    public init<S: Sequence>(_ pairs: S) where S.Element == (Key, Value) {
        for (k, v) in pairs { self[k] = v }
    }

    public var count: Int { keys.count }
    public var isEmpty: Bool { keys.isEmpty }
    public var values: [Value] { keys.map { storage[$0]! } }
    public var entries: [(key: Key, value: Value)] { keys.map { ($0, storage[$0]!) } }

    public subscript(key: Key) -> Value? {
        get { storage[key] }
        set {
            if let v = newValue {
                if storage.updateValue(v, forKey: key) == nil { keys.append(key) }
            } else {
                removeValue(forKey: key)
            }
        }
    }

    public subscript(key: Key, default value: Value) -> Value { storage[key] ?? value }

    public func containsKey(_ key: Key) -> Bool { storage[key] != nil }

    /// `put`: returns the value replaced, if any (the key keeps its place).
    @discardableResult
    public mutating func put(_ key: Key, _ value: Value) -> Value? {
        let old = storage.updateValue(value, forKey: key)
        if old == nil { keys.append(key) }
        return old
    }

    /// `putIfAbsent`: returns the value already there, if any.
    @discardableResult
    public mutating func putIfAbsent(_ key: Key, _ value: Value) -> Value? {
        if let old = storage[key] { return old }
        put(key, value)
        return nil
    }

    @discardableResult
    public mutating func removeValue(forKey key: Key) -> Value? {
        guard let old = storage.removeValue(forKey: key) else { return nil }
        keys.removeAll { $0 == key }
        return old
    }

    public mutating func removeAll(where shouldRemove: (Key, Value) -> Bool) {
        for k in keys where shouldRemove(k, storage[k]!) { removeValue(forKey: k) }
    }

    public mutating func putAll(_ other: LinkedMap<Key, Value>) {
        for (k, v) in other { put(k, v) }
    }

    public func makeIterator() -> AnyIterator<(key: Key, value: Value)> {
        var i = 0
        let ks = keys, st = storage
        return AnyIterator {
            guard i < ks.count else { return nil }
            defer { i += 1 }
            return (ks[i], st[ks[i]]!)
        }
    }

    /// As a plain dictionary (order lost).
    public var dictionary: [Key: Value] { storage }
}

extension LinkedMap: Equatable where Value: Equatable {
    /// Same entries, in any order (as `Map.equals`).
    public static func == (a: LinkedMap, b: LinkedMap) -> Bool { a.storage == b.storage }
}

extension LinkedMap: CustomStringConvertible {
    public var description: String {
        "{" + entries.map { "\($0.key)=\($0.value)" }.joined(separator: ", ") + "}"
    }
}
