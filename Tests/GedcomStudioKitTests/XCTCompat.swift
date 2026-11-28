import Testing

// Only Swift Testing ships with the Command Line Tools (no XCTest), so these
// XCTest-style helpers map the familiar asserts onto #expect.

func XCTAssertEqual<T: Equatable>(_ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T, _ message: String = "",
                                  sourceLocation: SourceLocation = #_sourceLocation) {
    do {
        let x = try a(), y = try b()
        #expect(x == y, Comment(rawValue: message), sourceLocation: sourceLocation)
    } catch {
        Issue.record(error, Comment(rawValue: message), sourceLocation: sourceLocation)
    }
}

func XCTAssertNotEqual<T: Equatable>(_ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T, _ message: String = "",
                                     sourceLocation: SourceLocation = #_sourceLocation) {
    do {
        let x = try a(), y = try b()
        #expect(x != y, Comment(rawValue: message), sourceLocation: sourceLocation)
    } catch {
        Issue.record(error, Comment(rawValue: message), sourceLocation: sourceLocation)
    }
}

func XCTAssertTrue(_ a: @autoclosure () throws -> Bool, _ message: String = "", sourceLocation: SourceLocation = #_sourceLocation) {
    do { #expect(try a(), Comment(rawValue: message), sourceLocation: sourceLocation) } catch {
        Issue.record(error, Comment(rawValue: message), sourceLocation: sourceLocation)
    }
}

func XCTAssertFalse(_ a: @autoclosure () throws -> Bool, _ message: String = "", sourceLocation: SourceLocation = #_sourceLocation) {
    do { #expect(try !a(), Comment(rawValue: message), sourceLocation: sourceLocation) } catch {
        Issue.record(error, Comment(rawValue: message), sourceLocation: sourceLocation)
    }
}

func XCTAssertNil(_ a: @autoclosure () throws -> Any?, _ message: String = "", sourceLocation: SourceLocation = #_sourceLocation) {
    do { #expect(try a() == nil, Comment(rawValue: message), sourceLocation: sourceLocation) } catch {
        Issue.record(error, Comment(rawValue: message), sourceLocation: sourceLocation)
    }
}

func XCTAssertNotNil(_ a: @autoclosure () throws -> Any?, _ message: String = "", sourceLocation: SourceLocation = #_sourceLocation) {
    do { #expect(try a() != nil, Comment(rawValue: message), sourceLocation: sourceLocation) } catch {
        Issue.record(error, Comment(rawValue: message), sourceLocation: sourceLocation)
    }
}

func XCTAssertThrowsError<T>(_ a: @autoclosure () throws -> T, _ message: String = "", sourceLocation: SourceLocation = #_sourceLocation,
                             _ handler: (Error) -> Void = { _ in }) {
    do {
        _ = try a()
        Issue.record(Comment(rawValue: "expected an error " + message), sourceLocation: sourceLocation)
    } catch {
        handler(error)
    }
}

func XCTFail(_ message: String = "", sourceLocation: SourceLocation = #_sourceLocation) {
    Issue.record(Comment(rawValue: message), sourceLocation: sourceLocation)
}
