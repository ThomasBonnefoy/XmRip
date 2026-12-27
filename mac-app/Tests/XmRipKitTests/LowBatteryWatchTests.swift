import XCTest
@testable import XmRipKit

final class LowBatteryWatchTests: XCTestCase {
    private func warnings(_ readings: [(Int, Charging)]) -> [Int] {
        var watch = LowBatteryWatch()
        return readings.filter { watch.shouldWarn(Battery(level: $0.0, charging: $0.1)) }.map(\.0)
    }

    func testWarnsOnceAtEachLevel() {
        XCTAssertEqual(warnings([(30, .no), (21, .no), (20, .no), (19, .no), (11, .no), (10, .no), (4, .no)]), [20, 10])
    }

    func testReadingsAroundTheLevelDoNotRepeat() {
        XCTAssertEqual(warnings([(20, .no), (22, .no), (20, .no), (25, .no), (19, .no)]), [20])
    }

    func testStartsBelowTheLowestLevel() {
        XCTAssertEqual(warnings([(8, .no), (7, .no)]), [8])
    }

    func testChargingResets() {
        XCTAssertEqual(warnings([(18, .no), (18, .charging), (19, .charging), (19, .no)]), [18, 19])
        XCTAssertEqual(warnings([(15, .no), (60, .no), (20, .no)]), [15, 20])
    }

    func testUnknownChargeStaysQuiet() {
        XCTAssertEqual(warnings([(5, .unknown)]), [])
    }
}
