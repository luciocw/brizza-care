import XCTest
@testable import ChargeCapCore

final class CalibrationEstimateTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func battery(_ percent: Int, amperage: Int? = nil, capacity: Int? = nil) -> BatterySnapshot {
        BatterySnapshot(
            percent: percent,
            isPluggedIn: false,
            isCharging: false,
            isFullyCharged: false,
            maxCapacityMilliampHours: capacity,
            amperageMilliamps: amperage
        )
    }

    private func hours(_ phase: CalibrationPhase, _ battery: BatterySnapshot) -> Double {
        CalibrationEstimate.remaining(phase: phase, battery: battery, now: now) / 3600
    }

    func testAddsAllRemainingSteps() {
        // 60 pontos a 15%/h + 65 pontos a 50%/h + 20 pontos a 25%/h + 1 hora na tomada.
        XCTAssertEqual(hours(.draining, battery(75)), 4 + 1.3 + 0.8 + 1, accuracy: 0.001)
        XCTAssertEqual(hours(.charging, battery(90)), 0.4 + 1, accuracy: 0.001)
        XCTAssertEqual(hours(.finished, battery(80)), 0)
    }

    func testUsesMeasuredDrainWithinLimits() {
        let afterDrain = 1.3 + 0.8 + 1
        XCTAssertEqual(hours(.draining, battery(75, amperage: -1000, capacity: 5000)), 3 + afterDrain, accuracy: 0.001)
        XCTAssertEqual(hours(.draining, battery(75, amperage: -1, capacity: 5000)), 12 + afterDrain, accuracy: 0.001)
        XCTAssertEqual(hours(.draining, battery(75, amperage: 900, capacity: 5000)), 4 + afterDrain, accuracy: 0.001)
    }

    func testHoldingCountsDown() {
        let remaining = CalibrationEstimate.remaining(
            phase: .holding,
            battery: battery(100),
            holdStartedAt: now.addingTimeInterval(-1200),
            now: now
        )
        XCTAssertEqual(remaining, 2400)
    }
}
