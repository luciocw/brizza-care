import XCTest
@testable import ChargeCapCore

final class HeatPausePolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func decide(
        percent: Int = 60,
        celsius: Double?,
        pluggedIn: Bool = true,
        full: Bool = false,
        settings: ChargeSettings = .default,
        previous: Int? = 80,
        calibration: CalibrationProgress? = nil,
        paused: Int? = nil
    ) -> PolicyDecision {
        ChargePolicy.decide(PolicyInput(
            settings: settings,
            battery: BatterySnapshot(
                percent: percent,
                isPluggedIn: pluggedIn,
                isCharging: false,
                isFullyCharged: full,
                temperatureCelsius: celsius
            ),
            previousSMCChargeLimit: previous,
            completedTopUpID: nil,
            calibration: calibration,
            heatPausedCeiling: paused,
            now: now
        ))
    }

    func testPausesWhenHotAndResumesOnlyWhenCool() {
        XCTAssertEqual(decide(celsius: 39.9).mode, .chargingToLimit)

        let hot = decide(celsius: 40)
        XCTAssertEqual(hot.mode, .pausedForHeat)
        XCTAssertEqual(hot.smcChargeLimit, HeatPausePolicy.pausedCeiling)
        XCTAssertEqual(hot.heatPausedCeiling, 80)

        XCTAssertEqual(decide(celsius: 37, previous: 20, paused: 80).mode, .pausedForHeat)

        let cool = decide(celsius: 36.9, previous: 20, paused: 80)
        XCTAssertEqual(cool.mode, .chargingToLimit)
        XCTAssertEqual(cool.smcChargeLimit, 80)
        XCTAssertNil(cool.heatPausedCeiling)
    }

    func testDoesNotPauseWithLowChargeUnpluggedOrWithoutReading() {
        XCTAssertEqual(decide(percent: 19, celsius: 45, paused: 80).mode, .chargingToLimit)
        XCTAssertEqual(decide(percent: 20, celsius: 45).mode, .pausedForHeat)
        XCTAssertEqual(decide(celsius: 45, pluggedIn: false).mode, .onBattery)
        XCTAssertEqual(decide(celsius: nil, paused: 80).mode, .chargingToLimit)
    }

    func testRespectsSettings() {
        var settings = ChargeSettings.default
        settings.pausesWhenHot = false
        XCTAssertEqual(decide(celsius: 45, settings: settings, paused: 80).mode, .chargingToLimit)
        settings = .default
        settings.isEnabled = false
        XCTAssertEqual(decide(celsius: 45, settings: settings).smcChargeLimit, 100)
    }

    func testHoldingAtLimitIsNotAPause() {
        let decision = decide(percent: 80, celsius: 45)
        XCTAssertEqual(decision.mode, .holdingAtLimit)
        XCTAssertNil(decision.heatPausedCeiling)
    }

    func testRestModeIsRememberedDuringPause() {
        var settings = ChargeSettings.default
        settings.isRestModeEnabled = true
        // Pausou carregando até 80%: ao esfriar, continua carregando em vez de repousar.
        XCTAssertEqual(decide(percent: 75, celsius: 30, settings: settings, previous: 20, paused: 80).smcChargeLimit, 80)
    }

    func testTopUpIsNotCompletedByThePause() {
        var settings = ChargeSettings.default
        settings.topUpRequestID = UUID()
        // Com o teto baixo, a SMC pode dizer "carga completa" longe dos 100%.
        let paused = decide(percent: 90, celsius: 38, full: true, settings: settings, previous: 20, paused: 100)
        XCTAssertEqual(paused.mode, .pausedForHeat)
        XCTAssertNil(paused.completedTopUpID)
        XCTAssertEqual(paused.heatPausedCeiling, 100)
        let cool = decide(percent: 90, celsius: 30, full: true, settings: settings, previous: 20, paused: 100)
        XCTAssertEqual(cool.mode, .toppingUp)
        XCTAssertNil(cool.completedTopUpID)
    }

    func testCalibrationWaitsToCoolButStillDrains() {
        var settings = ChargeSettings.default
        let request = CalibrationRequest(id: UUID(), requestedAt: now, triesForcedDischarge: false)
        settings.calibrationRequest = request
        let charging = CalibrationProgress(requestID: request.id, phase: .charging)
        let hot = decide(celsius: 42, settings: settings, previous: 100, calibration: charging)
        XCTAssertEqual(hot.mode, .pausedForHeat)
        XCTAssertEqual(hot.calibration?.phase, .charging)
        XCTAssertEqual(hot.heatPausedCeiling, 100)

        let draining = CalibrationProgress(requestID: request.id, phase: .draining)
        XCTAssertEqual(decide(celsius: 42, settings: settings, calibration: draining).mode, .calibrationWaitingForUnplug)
    }
}
