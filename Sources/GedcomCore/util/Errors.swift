import Foundation

/// An error with a user-facing message, as Java's `getMessage()`.
public protocol MessageError: Error, CustomStringConvertible {
    var message: String { get }
}

extension MessageError {
    public var description: String { message }
}

/// Java's `IllegalArgumentException`: a refused value, with a message for
/// the user. A class, so [Conflict] can be one (`catch let e as
/// IllegalArgumentException` catches both, as in Java).
open class IllegalArgumentException: MessageError, LocalizedError, @unchecked Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Java's `IllegalStateException`.
public struct IllegalStateException: MessageError, LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Java's `IOException`, for failures this code reports itself.
public struct IOException: MessageError, LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// The message Java's `getMessage()` would give for any error.
public func errorMessage(_ e: Error) -> String {
    if let m = e as? MessageError { return m.message }
    let ns = e as NSError
    return ns.localizedDescription
}
