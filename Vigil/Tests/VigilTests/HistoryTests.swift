import XCTest
@testable import Vigil

final class HistoryTests: XCTestCase {
    func testStartsEmpty() {
        let h = History<Double>(capacity: 3)
        XCTAssertTrue(h.values.isEmpty)
        XCTAssertTrue(h.last(5).isEmpty)
    }

    func testDropsOldestBeyondCapacity() {
        var h = History<Int>(capacity: 3)
        for i in 1...5 { h.append(i) }
        XCTAssertEqual(h.values, [3, 4, 5])
    }

    func testLastReturnsMostRecent() {
        var h = History<Int>(capacity: 10)
        for i in 1...6 { h.append(i) }
        XCTAssertEqual(Array(h.last(2)), [5, 6])
        XCTAssertEqual(Array(h.last(100)), [1, 2, 3, 4, 5, 6])
    }

    func testProfileIntervals() {
        XCTAssertEqual(MonitoringProfile.powerSaving.interval, 5)
        XCTAssertEqual(MonitoringProfile.normal.interval, 2)
        XCTAssertEqual(MonitoringProfile.diagnostic.interval, 1)
    }
}
