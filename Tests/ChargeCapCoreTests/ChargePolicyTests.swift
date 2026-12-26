import XCTest
@testable import ChargeCapCore

final class ChargePolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func battery(_ percent: Int, pluggedIn: Bool = true, full: Bool = false) -> BatterySnapshot {
        BatterySnapshot(percent: percent, isPluggedIn: pluggedIn, isCharging: pluggedIn && !full, isFullyCharged: full)
    }

    private func settings(
        enabled: Bool = true,
        limit: Int = 80,
        rest: Bool = false,
        rechargeBelow: Int = 70,
        topUp: UUID? = nil,
        topUpExpiresAt: Date? = nil,
        calibration: CalibrationRequest? = nil
    ) -> ChargeSettings {
        ChargeSettings(
            isEnabled: enabled,
            chargeLimit: limit,
            isRestModeEnabled: rest,
            rechargeBelow: rechargeBelow,
            topUpRequestID: topUp,
            topUpExpiresAt: topUpExpiresAt,
            calibrationRequest: calibration
        )
    }

    private func decide(
        _ settings: ChargeSettings,
        _ battery: BatterySnapshot,
        previous: Int? = nil,
        completed: UUID? = nil,
        calibration: CalibrationProgress? = nil,
        support: ForcedDischargeSupport = .unknown,
        at date: Date? = nil
    ) -> PolicyDecision {
        ChargePolicy.decide(PolicyInput(
            settings: settings,
            battery: battery,
            previousSMCChargeLimit: previous,
            completedTopUpID: completed,
            calibration: calibration,
            forcedDischargeSupport: support,
            now: date ?? now
        ))
    }

    // MARK: - Limite normal

    func testDisabledRestoresFactoryLimit() {
        let decision = decide(settings(enabled: false), battery(50), previous: 80)
        XCTAssertEqual(decision.smcChargeLimit, 100)
        XCTAssertFalse(decision.forceDischarge)
        XCTAssertEqual(decision.mode, .disabled)
    }

    func testChargesUpToLimit() {
        let decision = decide(settings(), battery(60))
        XCTAssertEqual(decision.smcChargeLimit, 80)
        XCTAssertEqual(decision.mode, .chargingToLimit)
    }

    func testHoldsAtLimit() {
        let decision = decide(settings(), battery(80), previous: 80)
        XCTAssertEqual(decision.smcChargeLimit, 80)
        XCTAssertEqual(decision.mode, .holdingAtLimit)
    }

    func testOnBatteryKeepsLimit() {
        let decision = decide(settings(), battery(55, pluggedIn: false), previous: 80)
        XCTAssertEqual(decision.smcChargeLimit, 80)
        XCTAssertEqual(decision.mode, .onBattery)
    }

    func testNormalModeNeverForcesDischarge() {
        let decision = decide(settings(limit: 80), battery(95), previous: 80)
        XCTAssertFalse(decision.forceDischarge)
        XCTAssertEqual(decision.mode, .holdingAtLimit)
    }

    // MARK: - Carga única

    func testTopUpChargesToFullThenCompletes() {
        let request = UUID()

        let charging = decide(settings(topUp: request), battery(85), previous: 80)
        XCTAssertEqual(charging.smcChargeLimit, 100)
        XCTAssertEqual(charging.mode, .toppingUp)
        XCTAssertNil(charging.completedTopUpID)

        let done = decide(settings(topUp: request), battery(100, full: true), previous: 100)
        XCTAssertEqual(done.completedTopUpID, request)
        XCTAssertEqual(done.topUpOutcome, .completed)
        XCTAssertEqual(done.smcChargeLimit, 80)
        XCTAssertEqual(done.mode, .holdingAtLimit)
    }

    func testTopUpIgnoresFullFlagWhileHeldAtLimit() {
        // Parado em 80%, a SMC informa "carga completa". Isso não pode encerrar a carga única.
        let request = UUID()
        let decision = decide(settings(topUp: request), battery(80, full: true), previous: 80)
        XCTAssertEqual(decision.smcChargeLimit, 100)
        XCTAssertEqual(decision.mode, .toppingUp)
        XCTAssertNil(decision.completedTopUpID)
    }

    func testTopUpCompletesWhenFullFlagWithFactoryCeiling() {
        let request = UUID()
        let decision = decide(settings(topUp: request), battery(99, full: true), previous: 100)
        XCTAssertEqual(decision.completedTopUpID, request)
        XCTAssertEqual(decision.smcChargeLimit, 80)
    }

    func testCompletedTopUpIsNotRepeated() {
        let request = UUID()
        let decision = decide(settings(topUp: request), battery(70), previous: 80, completed: request)
        XCTAssertEqual(decision.smcChargeLimit, 80)
        XCTAssertEqual(decision.mode, .chargingToLimit)
    }

    func testTopUpExpires() {
        let request = UUID()
        let expired = settings(topUp: request, topUpExpiresAt: now.addingTimeInterval(-1))
        let decision = decide(expired, battery(85), previous: 100)
        XCTAssertEqual(decision.completedTopUpID, request)
        XCTAssertEqual(decision.topUpOutcome, .expired)
        XCTAssertEqual(decision.smcChargeLimit, 80)
    }

    func testTopUpStillValidBeforeExpiry() {
        let request = UUID()
        let valid = settings(topUp: request, topUpExpiresAt: now.addingTimeInterval(3600))
        let decision = decide(valid, battery(85), previous: 100)
        XCTAssertEqual(decision.mode, .toppingUp)
        XCTAssertTrue(valid.isTopUpPending(completedTopUpID: nil, now: now))
        XCTAssertFalse(valid.isTopUpPending(completedTopUpID: nil, now: now.addingTimeInterval(7200)))
        XCTAssertFalse(valid.isTopUpPending(completedTopUpID: request, now: now))
    }

    // MARK: - Modo repouso

    func testRestModeLowersCeilingAfterReachingLimit() {
        let decision = decide(settings(rest: true), battery(80), previous: 80)
        XCTAssertEqual(decision.smcChargeLimit, 70)
        XCTAssertEqual(decision.mode, .holdingAtLimit)
    }

    func testRestModeKeepsRestingBetweenPoints() {
        let decision = decide(settings(rest: true), battery(75), previous: 70)
        XCTAssertEqual(decision.smcChargeLimit, 70)
        XCTAssertEqual(decision.mode, .resting)
    }

    func testRestModeRechargesAtLowerPoint() {
        let decision = decide(settings(rest: true), battery(70), previous: 70)
        XCTAssertEqual(decision.smcChargeLimit, 80)
        XCTAssertEqual(decision.mode, .chargingToLimit)
    }

    func testRestModeKeepsChargingBetweenPointsWhenAlreadyCharging() {
        let decision = decide(settings(rest: true), battery(75), previous: 80)
        XCTAssertEqual(decision.smcChargeLimit, 80)
        XCTAssertEqual(decision.mode, .chargingToLimit)
    }

    // MARK: - Calibração

    private func calibrationRequest(forced: Bool = false, at date: Date? = nil) -> CalibrationRequest {
        CalibrationRequest(id: UUID(), requestedAt: date ?? now, triesForcedDischarge: forced)
    }

    func testCalibrationAsksToUnplugWhenNotForcing() {
        let request = calibrationRequest()
        let decision = decide(settings(calibration: request), battery(70), previous: 80)
        XCTAssertEqual(decision.mode, .calibrationWaitingForUnplug)
        XCTAssertEqual(decision.smcChargeLimit, CalibrationRules.drainCeiling)
        XCTAssertFalse(decision.forceDischarge)
        XCTAssertEqual(decision.calibration?.phase, .draining)
    }

    func testCalibrationDrainsOnBattery() {
        let request = calibrationRequest()
        let decision = decide(settings(calibration: request), battery(40, pluggedIn: false))
        XCTAssertEqual(decision.mode, .calibrationDraining)
    }

    func testCalibrationForcesDischargeWhenAllowed() {
        let request = calibrationRequest(forced: true)
        let decision = decide(settings(calibration: request), battery(70), support: .unknown)
        XCTAssertTrue(decision.forceDischarge)
        XCTAssertEqual(decision.mode, .calibrationDraining)
    }

    func testCalibrationFallsBackWhenForcedDischargeUnsupported() {
        let request = calibrationRequest(forced: true)
        let decision = decide(settings(calibration: request), battery(70), support: .unsupported)
        XCTAssertFalse(decision.forceDischarge)
        XCTAssertEqual(decision.mode, .calibrationWaitingForUnplug)
    }

    func testCalibrationNeverForcesBelowLowPoint() {
        let request = calibrationRequest(forced: true)
        let decision = decide(settings(calibration: request), battery(CalibrationRules.lowPoint), support: .works)
        XCTAssertFalse(decision.forceDischarge)
        XCTAssertEqual(decision.calibration?.phase, .charging)
        XCTAssertEqual(decision.smcChargeLimit, 100)
        XCTAssertEqual(decision.mode, .calibrationCharging)
    }

    func testCalibrationChargingNeedsPowerWhenUnplugged() {
        let request = calibrationRequest()
        let progress = CalibrationProgress(requestID: request.id, phase: .charging)
        let decision = decide(settings(calibration: request), battery(40, pluggedIn: false), calibration: progress)
        XCTAssertEqual(decision.mode, .calibrationNeedsPower)
    }

    func testCalibrationHoldsThenFinishes() {
        let request = calibrationRequest()
        let charging = CalibrationProgress(requestID: request.id, phase: .charging)

        let holding = decide(settings(calibration: request), battery(100, full: true), previous: 100, calibration: charging)
        XCTAssertEqual(holding.calibration?.phase, .holding)
        XCTAssertEqual(holding.calibration?.holdStartedAt, now)
        XCTAssertEqual(holding.mode, .calibrationHolding)
        XCTAssertEqual(holding.smcChargeLimit, 100)

        let later = now.addingTimeInterval(CalibrationRules.holdDuration + 1)
        let finished = decide(
            settings(calibration: request),
            battery(100, full: true),
            previous: 100,
            calibration: holding.calibration,
            at: later
        )
        XCTAssertEqual(finished.calibration?.phase, .finished)
        XCTAssertEqual(finished.calibration?.finishedAt, later)
        XCTAssertEqual(finished.smcChargeLimit, 80)
        XCTAssertEqual(finished.mode, .holdingAtLimit)
    }

    func testCalibrationRecordsHealthBeforeAndAfter() {
        let request = calibrationRequest()
        var measured = battery(70)
        measured.designCapacityMilliampHours = 5000
        measured.maxCapacityMilliampHours = 4400
        let started = decide(settings(calibration: request), measured, previous: 80)
        XCTAssertEqual(started.calibration?.healthBefore, 88)
        XCTAssertNil(started.calibration?.healthAfter)

        var holding = started.calibration
        holding?.phase = .holding
        holding?.holdStartedAt = now
        measured.maxCapacityMilliampHours = 4500
        let finished = decide(
            settings(calibration: request),
            measured,
            previous: 100,
            calibration: holding,
            at: now.addingTimeInterval(CalibrationRules.holdDuration)
        )
        XCTAssertEqual(finished.calibration?.phase, .finished)
        XCTAssertEqual(finished.calibration?.healthBefore, 88)
        XCTAssertEqual(finished.calibration?.healthAfter, 90)
    }

    func testUnpluggingWhileHoldingRestartsTheHour() {
        let request = calibrationRequest()
        let holding = CalibrationProgress(requestID: request.id, phase: .holding, holdStartedAt: now)

        // Fora da tomada, a hora não conta, mesmo ainda em 100% e com o tempo vencido.
        let unpluggedAt = now.addingTimeInterval(CalibrationRules.holdDuration + 1)
        let unplugged = decide(
            settings(calibration: request),
            battery(100, pluggedIn: false),
            previous: 100,
            calibration: holding,
            at: unpluggedAt
        )
        XCTAssertEqual(unplugged.calibration?.phase, .charging)
        XCTAssertNil(unplugged.calibration?.holdStartedAt)
        XCTAssertEqual(unplugged.mode, .calibrationNeedsPower)

        // Voltou o cabo em 100%: a hora recomeça do zero.
        let pluggedAt = unpluggedAt.addingTimeInterval(600)
        let plugged = decide(
            settings(calibration: request),
            battery(100, full: true),
            previous: 100,
            calibration: unplugged.calibration,
            at: pluggedAt
        )
        XCTAssertEqual(plugged.calibration?.phase, .holding)
        XCTAssertEqual(plugged.calibration?.holdStartedAt, pluggedAt)
    }

    func testCancelledCalibrationIsForgotten() {
        for phase in [CalibrationPhase.draining, .charging, .holding] {
            let progress = CalibrationProgress(requestID: UUID(), phase: phase)
            XCTAssertNil(decide(settings(), battery(60), previous: 80, calibration: progress).calibration)
            XCTAssertNil(decide(settings(enabled: false), battery(60), calibration: progress).calibration)
        }
        let done = CalibrationProgress(requestID: UUID(), phase: .finished, finishedAt: now)
        XCTAssertEqual(decide(settings(), battery(60), previous: 80, calibration: done).calibration, done)
    }

    func testPausingProtectionKeepsCalibrationProgress() {
        let request = calibrationRequest()
        let progress = CalibrationProgress(requestID: request.id, phase: .charging)
        let decision = decide(settings(enabled: false, calibration: request), battery(60), calibration: progress)
        XCTAssertEqual(decision.calibration, progress)
    }

    func testFinishedCalibrationIsNotRestarted() {
        let request = calibrationRequest()
        let done = CalibrationProgress(requestID: request.id, phase: .finished, finishedAt: now)
        let decision = decide(settings(calibration: request), battery(60), previous: 80, calibration: done)
        XCTAssertEqual(decision.mode, .chargingToLimit)
        XCTAssertEqual(decision.calibration?.phase, .finished)
    }

    func testCalibrationExpiresAfterMaximumDuration() {
        let request = calibrationRequest(at: now.addingTimeInterval(-CalibrationRules.maximumDuration - 1))
        let decision = decide(settings(calibration: request), battery(60), previous: 80)
        XCTAssertEqual(decision.calibration?.phase, .expired)
        XCTAssertEqual(decision.smcChargeLimit, 80)
    }

    func testCalibrationTakesPriorityOverTopUp() {
        let request = calibrationRequest()
        let decision = decide(settings(topUp: UUID(), calibration: request), battery(70, pluggedIn: false))
        XCTAssertEqual(decision.mode, .calibrationDraining)
    }

    // MARK: - Modelos e arquivos

    func testSanitizeClampsValues() {
        let clamped = settings(limit: 10, rechargeBelow: 99).sanitized
        XCTAssertEqual(clamped.chargeLimit, 50)
        XCTAssertEqual(clamped.rechargeBelow, 45)

        let high = settings(limit: 150, rechargeBelow: 5).sanitized
        XCTAssertEqual(high.chargeLimit, 100)
        XCTAssertEqual(high.rechargeBelow, 20)
    }

    func testSettingsDecodeMissingFieldsWithDefaults() throws {
        let data = Data(#"{"chargeLimit": 90}"#.utf8)
        let decoded = try JSONDecoder().decode(ChargeSettings.self, from: data)
        XCTAssertEqual(decoded.chargeLimit, 90)
        XCTAssertEqual(decoded.isEnabled, ChargeSettings.default.isEnabled)
        XCTAssertNil(decoded.topUpRequestID)
        XCTAssertNil(decoded.calibrationRequest)
        XCTAssertTrue(decoded.pausesWhenHot)
    }

    func testHealthPercentAndLabel() {
        let snapshot = BatterySnapshot(
            percent: 50,
            isPluggedIn: false,
            isCharging: false,
            isFullyCharged: false,
            designCapacityMilliampHours: 6000,
            maxCapacityMilliampHours: 5220
        )
        XCTAssertEqual(snapshot.healthPercent, 87)
        XCTAssertEqual(BatteryHealth(healthPercent: 87), .good)
        XCTAssertEqual(BatteryHealth(healthPercent: 70), .fair)
        XCTAssertEqual(BatteryHealth(healthPercent: 50), .needsAttention)
    }

    func testStoreRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = SharedStore(directory: directory)
        XCTAssertNil(try store.loadSettings())

        // Datas sem fração de segundo, porque o JSON usa ISO 8601 em segundos.
        let saved = settings(
            limit: 90,
            rest: true,
            rechargeBelow: 75,
            topUp: UUID(),
            topUpExpiresAt: now,
            calibration: CalibrationRequest(id: UUID(), requestedAt: now, triesForcedDischarge: true)
        )
        try store.saveSettings(saved)
        XCTAssertEqual(try store.loadSettings(), saved)

        let status = DaemonStatus(
            updatedAt: now,
            battery: battery(77),
            appliedChargeLimit: 90,
            mode: .chargingToLimit,
            completedTopUpID: nil,
            calibration: CalibrationProgress(requestID: UUID(), phase: .holding, holdStartedAt: now),
            forcedDischargeSupport: .works,
            lastError: nil
        )
        try store.saveStatus(status)
        XCTAssertEqual(try store.loadStatus(), status)
    }
}

final class ChargeInhibitPolicyTests: XCTestCase {
    func testInhibitsAtCeilingWithHysteresis() {
        XCTAssertFalse(ChargeInhibitPolicy.shouldInhibit(percent: 70, ceiling: 80, currentlyInhibited: false))
        XCTAssertTrue(ChargeInhibitPolicy.shouldInhibit(percent: 80, ceiling: 80, currentlyInhibited: false))
        // Já bloqueada: segue bloqueada até cair 2 pontos abaixo do teto.
        XCTAssertTrue(ChargeInhibitPolicy.shouldInhibit(percent: 79, ceiling: 80, currentlyInhibited: true))
        XCTAssertFalse(ChargeInhibitPolicy.shouldInhibit(percent: 78, ceiling: 80, currentlyInhibited: true))
        XCTAssertFalse(ChargeInhibitPolicy.shouldInhibit(percent: 100, ceiling: 100, currentlyInhibited: true), "100% nunca bloqueia")
    }
}
