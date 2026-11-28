import Testing
@testable import GedcomJSON

/// Port of `ged.json.JsonTest`, plus checks on Java's number format.
struct JsonTests {
    @Test func testWritesInKeyOrderWithEscapes() {
        let json = Json.write(Json.obj("b", 1, "a", [true, false], "s", "q\"\\\n\t</script>é", "n", nil, "o", Optional(2.5)))
        XCTAssertEqual("{\"b\":1,\"a\":[true,false],\"s\":\"q\\\"\\\\\\n\\t\\u003c/script\\u003eé\",\"n\":null,\"o\":2.5}", json)
    }

    @Test func testReadsBackWhatItWrites() throws {
        let value = Json.obj("name", "Maria \"Mimi\" Rossi\n", "years", [Int64(1850), Int64(-3)], "x", 1.5e3, "ok", true,
                             "none", nil, "nested", Json.obj("a", [Json.obj()]))
        XCTAssertEqual(JsonValue.object(value), try Json.parse(Json.write(value)))
    }

    @Test func testReadsUnicodeEscapesAndSpace() throws {
        let m = try Json.parseObject(" { \"a\" : \"\\u00e9\\n\" , \"b\":[ ] } ")
        XCTAssertEqual("é\n", m.string("a"))
        XCTAssertEqual([], m.array("b"))
        XCTAssertEqual(JsonObject(), try Json.parseObject("  "))
    }

    @Test func testRefusesWhatIsNotJson() {
        for bad in ["{", "{\"a\":}", "[1,]", "{'a':1}", "tru", "\"x", "{\"a\":1} x", "01x", "[\"\u{1}\"]", "{\"a\" 1}"] {
            XCTAssertThrowsError(try Json.parse(bad), bad) { XCTAssertTrue($0 is Json.ParseException) }
        }
        XCTAssertThrowsError(try Json.parseObject("[1]")) { XCTAssertTrue($0 is Json.ParseException) }
        let deep = String(repeating: "[", count: 100) + String(repeating: "]", count: 100)
        XCTAssertThrowsError(try Json.parse(deep)) { XCTAssertTrue($0 is Json.ParseException) }
    }

    @Test func testNumbersAreLongsOrDoubles() throws {
        XCTAssertEqual(.int(42), try Json.parse("42"))
        XCTAssertEqual(.double(-0.5), try Json.parse("-0.5"))
        XCTAssertEqual(.double(1e100), try Json.parse("1e100"))
        XCTAssertEqual(.double(1.0E19), try Json.parse("10000000000000000000"))
        XCTAssertEqual(.null, try Json.parse("null"))
        XCTAssertEqual("[1,2]", Json.write([1, 2]))
    }

    @Test func testErrorMessagesSayWhere() {
        XCTAssertThrowsError(try Json.parse("{\"a\" 1}")) {
            XCTAssertEqual("expected ':' at character 6", ($0 as! Json.ParseException).message)
        }
        XCTAssertThrowsError(try Json.parse("[1] x")) {
            XCTAssertEqual("unexpected text after the value at character 5", ($0 as! Json.ParseException).message)
        }
    }

    /// Outputs taken from Java 25's `Double.toString`.
    @Test func testDoublesAsJavaWritesThem() {
        let cases: [(Double, String)] = [
            (0, "0.0"), (-0.0, "-0.0"), (1, "1.0"), (2.5, "2.5"), (1500, "1500.0"), (-0.5, "-0.5"),
            (0.001, "0.001"), (0.0001, "1.0E-4"), (1e-5, "1.0E-5"), (1234567, "1234567.0"), (9999999, "9999999.0"),
            (1e7, "1.0E7"), (12345678, "1.2345678E7"), (1e19, "1.0E19"), (1e100, "1.0E100"), (0.1, "0.1"),
            (1.0 / 3, "0.3333333333333333"), (123.456, "123.456"), (2e23, "2.0E23"), (5e-324, "4.9E-324"),
            (Double.greatestFiniteMagnitude, "1.7976931348623157E308"), (Double(Float(0.1)), "0.10000000149011612"),
        ]
        for (d, s) in cases { XCTAssertEqual(s, Json.javaDouble(d), "\(d)") }
        XCTAssertEqual("[null,null]", Json.write([Double.nan, Double.infinity]))
    }

    @Test func testEscapesLineSeparatorsAndControls() {
        XCTAssertEqual("\"\\u2028\\u2029\\u0001\\b\\f😀\"", Json.write("\u{2028}\u{2029}\u{1}\u{8}\u{c}😀"))
        XCTAssertEqual(.string("😀"), try Json.parse("\"\\ud83d\\ude00\""))
    }

    @Test func testObjectKeepsOrderAndReplacesInPlace() {
        var o = Json.obj("z", 1, "a", 2)
        o["z"] = .int(3)
        o["m"] = .null
        XCTAssertEqual("{\"z\":3,\"a\":2,\"m\":null}", Json.write(o))
        o["z"] = nil
        XCTAssertEqual("{\"a\":2,\"m\":null}", Json.write(o))
    }
}
