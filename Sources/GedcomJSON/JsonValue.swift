import Foundation

/// A parsed (or to-be-written) JSON value. Java uses plain `Object`s
/// (`LinkedHashMap`, `ArrayList`, `String`, `Long`, `Double`, `Boolean`, `null`);
/// this enum is the same set, typed.
public enum JsonValue: Equatable, Sendable {
    case null
    case bool(Bool)
    /// A whole number (Java `Long`).
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JsonValue])
    case object(JsonObject)

    /// Converts the things Java's writer accepts: `JsonValue`, `JsonObject`,
    /// optionals, strings, booleans, integers, floating point, arrays, dictionaries
    /// (keys sorted, since a Swift dictionary has no order), and anything else as
    /// its description (Java: `toString()`, enums by name).
    public init(any value: Any?) {
        guard let value = JsonValue.unwrap(value) else { self = .null; return }
        switch value {
        case let v as JsonValue: self = v
        case let v as JsonObject: self = .object(v)
        case let v as String: self = .string(v)
        case let v as Substring: self = .string(String(v))
        case let v as Character: self = .string(String(v))
        case let v as Bool where type(of: value) == Bool.self: self = .bool(v)
        case let v as Int: self = .int(Int64(v))
        case let v as Int64: self = .int(v)
        case let v as Int32: self = .int(Int64(v))
        case let v as Int16: self = .int(Int64(v))
        case let v as Int8: self = .int(Int64(v))
        case let v as UInt8: self = .int(Int64(v))
        case let v as UInt16: self = .int(Int64(v))
        case let v as UInt32: self = .int(Int64(v))
        case let v as UInt: self = v <= UInt(Int64.max) ? .int(Int64(v)) : .double(Double(v))
        case let v as UInt64: self = v <= UInt64(Int64.max) ? .int(Int64(v)) : .double(Double(v))
        case let v as Double: self = .double(v)
        case let v as Float: self = .double(Double(v))
        case let v as CGFloat: self = .double(Double(v))
        case let v as [JsonValue]: self = .array(v)
        case let v as [Any?]: self = .array(v.map { JsonValue(any: $0) })
        case let v as [Any]: self = .array(v.map { JsonValue(any: $0) })
        case let v as [String: Any?]:
            var o = JsonObject()
            for k in v.keys.sorted() { o[k] = JsonValue(any: v[k]!) }
            self = .object(o)
        case let v as [String: Any]:
            var o = JsonObject()
            for k in v.keys.sorted() { o[k] = JsonValue(any: v[k]!) }
            self = .object(o)
        case let v as NSNumber:
            if CFGetTypeID(v) == CFBooleanGetTypeID() { self = .bool(v.boolValue) }
            else if CFNumberIsFloatType(v) { self = .double(v.doubleValue) }
            else { self = .int(v.int64Value) }
        default: self = .string(String(describing: value))
        }
    }

    /// Looks through any number of `Optional` wrappers hidden in an `Any`.
    static func unwrap(_ value: Any?) -> Any? {
        guard let value else { return nil }
        let m = Mirror(reflecting: value)
        if m.displayStyle == .optional {
            guard let child = m.children.first else { return nil }
            return unwrap(child.value)
        }
        return value
    }

    // MARK: accessors (nil when the value is of another kind)

    public var isNull: Bool { if case .null = self { return true }; return false }
    public var string: String? { if case .string(let s) = self { return s }; return nil }
    public var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    public var int64: Int64? {
        switch self {
        case .int(let n): return n
        case .double(let d) where d.rounded() == d && abs(d) < 9.2e18: return Int64(d)
        default: return nil
        }
    }
    public var int: Int? { int64.map { Int($0) } }
    public var double: Double? {
        switch self {
        case .int(let n): return Double(n)
        case .double(let d): return d
        default: return nil
        }
    }
    public var array: [JsonValue]? { if case .array(let a) = self { return a }; return nil }
    public var object: JsonObject? { if case .object(let o) = self { return o }; return nil }

    /// `value["key"]` on an object; `nil` for a missing key or a non-object.
    public subscript(key: String) -> JsonValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    public subscript(index: Int) -> JsonValue? {
        if case .array(let a) = self, index >= 0, index < a.count { return a[index] }
        return nil
    }

    /// The value as plain Swift: `String`, `Int64`, `Double`, `Bool`, `nil`,
    /// `[Any?]` and `JsonObject` stays a `JsonObject`.
    public var plain: Any? {
        switch self {
        case .null: return nil
        case .bool(let b): return b
        case .int(let n): return n
        case .double(let d): return d
        case .string(let s): return s
        case .array(let a): return a.map { $0.plain }
        case .object(let o): return o
        }
    }
}

extension JsonValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral,
    ExpressibleByBooleanLiteral, ExpressibleByNilLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int64) { self = .int(value) }
    public init(floatLiteral value: Double) { self = .double(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(nilLiteral: ()) { self = .null }
    public init(arrayLiteral elements: JsonValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JsonValue)...) {
        var o = JsonObject()
        for (k, v) in elements { o[k] = v }
        self = .object(o)
    }
}

extension JsonValue: CustomStringConvertible {
    /// The JSON text, as `Json.write` gives it.
    public var description: String { Json.write(self) }
}

/// A JSON object that keeps its keys in insertion order (Java's `LinkedHashMap`).
/// Setting an existing key keeps its place; setting `nil` removes it (store
/// `.null` to keep a key with a null value).
public struct JsonObject: Equatable, Sequence, Sendable, ExpressibleByDictionaryLiteral {
    public private(set) var keys: [String] = []
    private var storage: [String: JsonValue] = [:]

    public init() {}

    public init(dictionaryLiteral elements: (String, JsonValue)...) {
        for (k, v) in elements { self[k] = v }
    }

    public subscript(key: String) -> JsonValue? {
        get { storage[key] }
        set {
            if let newValue {
                if storage.updateValue(newValue, forKey: key) == nil { keys.append(key) }
            } else if storage.removeValue(forKey: key) != nil {
                keys.removeAll { $0 == key }
            }
        }
    }

    public var count: Int { keys.count }
    public var isEmpty: Bool { keys.isEmpty }
    public var values: [JsonValue] { keys.map { storage[$0]! } }

    public func makeIterator() -> AnyIterator<(key: String, value: JsonValue)> {
        var i = 0
        let keys = self.keys, storage = self.storage
        return AnyIterator {
            guard i < keys.count else { return nil }
            defer { i += 1 }
            return (keys[i], storage[keys[i]]!)
        }
    }

    /// Equal like Java's `Map.equals`: the same keys and values, in any order.
    public static func == (a: JsonObject, b: JsonObject) -> Bool { a.storage == b.storage }

    // Convenience typed getters, used all over the API code.
    public func string(_ key: String) -> String? { self[key]?.string }
    public func int(_ key: String) -> Int? { self[key]?.int }
    public func int64(_ key: String) -> Int64? { self[key]?.int64 }
    public func double(_ key: String) -> Double? { self[key]?.double }
    public func bool(_ key: String) -> Bool? { self[key]?.bool }
    public func array(_ key: String) -> [JsonValue]? { self[key]?.array }
    public func object(_ key: String) -> JsonObject? { self[key]?.object }

    /// Sets a key from any value `Json.write` accepts; returns self for chaining.
    @discardableResult
    public mutating func put(_ key: String, _ value: Any?) -> JsonObject {
        self[key] = JsonValue(any: value)
        return self
    }
}

extension JsonObject: CustomStringConvertible {
    public var description: String { Json.write(JsonValue.object(self)) }
}
