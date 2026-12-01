import XCTest
@testable import Vigil

/// Covers the `Format` helpers that don't depend on user preferences
/// (bytes, rate and temperature read `Preferences.shared`).
final class FormatTests: XCTestCase {
    func testPercent() {
        XCTAssertEqual(Format.percent(0), "0%")
        XCTAssertEqual(Format.percent(0.5), "50%")
        XCTAssertEqual(Format.percent(1), "100%")
    }

    func testPercentOneDecimal() {
        XCTAssertEqual(Format.percent1(0.25), "25.0 %")
        XCTAssertEqual(Format.percent1(0.163), "16.3 %")
    }

    func testCPUTimeUnderAnHour() {
        XCTAssertEqual(Format.cpuTime(0), "0:00.00")
        XCTAssertEqual(Format.cpuTime(65.25), "1:05.25")
    }

    func testCPUTimeOverAnHour() {
        XCTAssertEqual(Format.cpuTime(3725.5), "1:02:05.50")
    }

    func testClock() {
        XCTAssertEqual(Format.clock(3661), "1:01:01")
        XCTAssertEqual(Format.clock(-5), "0:00:00", "negative uptime clamps to zero")
    }

    func testMilliwatts() {
        XCTAssertEqual(Format.milliwatts(0.25), "250 mW")
        XCTAssertEqual(Format.milliwatts(1.5), "1.50 W")
    }

    func testWatts() {
        XCTAssertEqual(Format.watts(nil), "—")
        XCTAssertEqual(Format.watts(3.5), "3.50 W")
        XCTAssertEqual(Format.watts(12.34), "12.3 W")
    }
}
