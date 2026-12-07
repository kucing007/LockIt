import XCTest
@testable import LockItCore

final class DurationParserTests: XCTestCase {
    func testParseValidDurations() throws {
        XCTAssertEqual(try DurationParser.parseSeconds("30s"), 30)
        XCTAssertEqual(try DurationParser.parseSeconds("15m"), 900)
        XCTAssertEqual(try DurationParser.parseSeconds("1h"), 3600)
        XCTAssertEqual(try DurationParser.parseSeconds("2h30m"), 9000)
        XCTAssertEqual(try DurationParser.parseSeconds("1h2m3s"), 3723)
        XCTAssertEqual(try DurationParser.parseSeconds("90"), 90)
        XCTAssertEqual(try DurationParser.parseSeconds("  45M "), 2700)
    }

    func testParseInvalidDurationsThrow() {
        XCTAssertThrowsError(try DurationParser.parseSeconds(""))
        XCTAssertThrowsError(try DurationParser.parseSeconds("0"))
        XCTAssertThrowsError(try DurationParser.parseSeconds("0m"))
        XCTAssertThrowsError(try DurationParser.parseSeconds("-10m"))
        XCTAssertThrowsError(try DurationParser.parseSeconds("abc"))
        XCTAssertThrowsError(try DurationParser.parseSeconds("1h30"))
        XCTAssertThrowsError(try DurationParser.parseSeconds("m"))
    }

    func testFormatClockAndShort() {
        XCTAssertEqual(DurationParser.formatClock(42), "00:42")
        XCTAssertEqual(DurationParser.formatClock(725), "12:05")
        XCTAssertEqual(DurationParser.formatClock(3723), "1:02:03")

        XCTAssertEqual(DurationParser.formatShort(30), "30s")
        XCTAssertEqual(DurationParser.formatShort(3600), "1h")
        XCTAssertEqual(DurationParser.formatShort(5400), "1h 30m")
    }
}
