import XCTest
@testable import ChargeCapCore

final class AlertEvaluatorTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func observation(
        health: (design: Int, max: Int)? = nil,
        temperature: Double? = nil,
        serviceHealthy: Bool? = true,
        completed: UUID? = nil,
        outcome: TopUpOutcome? = nil,
        calibration: CalibrationProgress? = nil,
        reminders: Bool = false
    ) -> AlertObservation {
        let battery = BatterySnapshot(
            percent: 70,
            isPluggedIn: true,
            isCharging: false,
            isFullyCharged: false,
            designCapacityMilliampHours: health?.design,
            maxCapacityMilliampHours: health?.max,
            temperatureCelsius: temperature
        )
        return AlertObservation(
            battery: battery,
            isServiceHealthy: serviceHealthy,
            completedTopUpID: completed,
            topUpOutcome: outcome,
            calibration: calibration,
            calibrationRemindersEnabled: reminders
        )
    }

    func testTopUpFinishedOnlyAfterBaseline() {
        var memory = AlertMemory()
        let old = UUID()
        // Primeira observação: algo antigo, não avisa.
        XCTAssertEqual(AlertEvaluator.evaluate(observation(completed: old, outcome: .completed), memory: &memory, now: start), [])

        let fresh = UUID()
        let alerts = AlertEvaluator.evaluate(observation(completed: fresh, outcome: .completed), memory: &memory, now: start)
        XCTAssertEqual(alerts, [.topUpFinished])

        // Mesma conclusão de novo: não repete.
        XCTAssertEqual(AlertEvaluator.evaluate(observation(completed: fresh, outcome: .completed), memory: &memory, now: start), [])
    }

    func testExpiredTopUpDoesNotNotify() {
        var memory = AlertMemory()
        _ = AlertEvaluator.evaluate(observation(), memory: &memory, now: start)
        let alerts = AlertEvaluator.evaluate(observation(completed: UUID(), outcome: .expired), memory: &memory, now: start)
        XCTAssertEqual(alerts, [])
    }

    func testHealthAlertOnceAndRearm() {
        var memory = AlertMemory()
        XCTAssertEqual(
            AlertEvaluator.evaluate(observation(health: (6000, 4700)), memory: &memory, now: start),
            [.healthBelowThreshold(78)]
        )
        XCTAssertEqual(AlertEvaluator.evaluate(observation(health: (6000, 4700)), memory: &memory, now: start), [])
        // 80% não rearma (oscilação); 82% rearma.
        _ = AlertEvaluator.evaluate(observation(health: (6000, 4800)), memory: &memory, now: start)
        XCTAssertFalse(memory.isHealthAlertArmed)
        _ = AlertEvaluator.evaluate(observation(health: (6000, 4920)), memory: &memory, now: start)
        XCTAssertTrue(memory.isHealthAlertArmed)
    }

    func testTemperatureAlertWithCooldownAndRearm() {
        var memory = AlertMemory()
        XCTAssertEqual(AlertEvaluator.evaluate(observation(temperature: 41), memory: &memory, now: start), [.highTemperature(41)])
        XCTAssertEqual(AlertEvaluator.evaluate(observation(temperature: 42), memory: &memory, now: start), [])

        // Esfriou e esquentou de novo, mas dentro do intervalo mínimo: não avisa.
        _ = AlertEvaluator.evaluate(observation(temperature: 35), memory: &memory, now: start.addingTimeInterval(60))
        XCTAssertEqual(
            AlertEvaluator.evaluate(observation(temperature: 41), memory: &memory, now: start.addingTimeInterval(120)),
            []
        )

        let later = start.addingTimeInterval(AlertEvaluator.temperatureCooldown + 1)
        XCTAssertEqual(AlertEvaluator.evaluate(observation(temperature: 41), memory: &memory, now: later), [.highTemperature(41)])
    }

    func testProtectionStoppedAfterGracePeriod() {
        var memory = AlertMemory()
        XCTAssertEqual(AlertEvaluator.evaluate(observation(serviceHealthy: false), memory: &memory, now: start), [])
        XCTAssertEqual(
            AlertEvaluator.evaluate(observation(serviceHealthy: false), memory: &memory, now: start.addingTimeInterval(30)),
            []
        )
        let afterGrace = start.addingTimeInterval(AlertEvaluator.serviceGracePeriod)
        XCTAssertEqual(
            AlertEvaluator.evaluate(observation(serviceHealthy: false), memory: &memory, now: afterGrace),
            [.protectionStopped]
        )
        XCTAssertEqual(
            AlertEvaluator.evaluate(observation(serviceHealthy: false), memory: &memory, now: afterGrace.addingTimeInterval(60)),
            []
        )
    }

    func testBriefOutageAfterWakeDoesNotNotify() {
        var memory = AlertMemory()
        _ = AlertEvaluator.evaluate(observation(serviceHealthy: false), memory: &memory, now: start)
        _ = AlertEvaluator.evaluate(observation(serviceHealthy: true), memory: &memory, now: start.addingTimeInterval(5))
        XCTAssertEqual(
            AlertEvaluator.evaluate(observation(serviceHealthy: false), memory: &memory, now: start.addingTimeInterval(70)),
            []
        )
    }

    func testCalibrationPhaseAlerts() {
        var memory = AlertMemory()
        let id = UUID()
        _ = AlertEvaluator.evaluate(
            observation(calibration: CalibrationProgress(requestID: id, phase: .draining)),
            memory: &memory,
            now: start
        )
        XCTAssertEqual(
            AlertEvaluator.evaluate(
                observation(calibration: CalibrationProgress(requestID: id, phase: .charging)),
                memory: &memory,
                now: start
            ),
            [.calibrationNeedsPower]
        )
        XCTAssertEqual(
            AlertEvaluator.evaluate(
                observation(calibration: CalibrationProgress(requestID: id, phase: .finished, finishedAt: start)),
                memory: &memory,
                now: start
            ),
            [.calibrationFinished]
        )
        XCTAssertEqual(memory.lastCalibrationFinishedAt, start)
    }

    func testQuarterlyCalibrationReminder() {
        var memory = AlertMemory()
        XCTAssertEqual(AlertEvaluator.evaluate(observation(reminders: true), memory: &memory, now: start), [])

        let due = start.addingTimeInterval(CalibrationRules.reminderInterval)
        XCTAssertEqual(AlertEvaluator.evaluate(observation(reminders: true), memory: &memory, now: due), [.calibrationReminder])
        XCTAssertEqual(
            AlertEvaluator.evaluate(observation(reminders: true), memory: &memory, now: due.addingTimeInterval(3600)),
            []
        )
    }

    func testLastCalibrationDateSurvivesCancelledRunAndReminderReturns() {
        var memory = AlertMemory()
        let done = CalibrationProgress(requestID: UUID(), phase: .finished, finishedAt: start)
        _ = AlertEvaluator.evaluate(observation(calibration: done, reminders: true), memory: &memory, now: start)

        // Começa outra e cancela no meio (o serviço passa a publicar sem calibração).
        let next = CalibrationProgress(requestID: UUID(), phase: .draining)
        _ = AlertEvaluator.evaluate(observation(calibration: next, reminders: true), memory: &memory, now: start)
        XCTAssertEqual(memory.lastCalibrationFinishedAt, start)
        _ = AlertEvaluator.evaluate(observation(reminders: true), memory: &memory, now: start)
        XCTAssertEqual(memory.lastCalibrationFinishedAt, start)
        XCTAssertEqual(memory.lastFinishedCalibration, done)

        let month = start.addingTimeInterval(CalibrationRules.reminderInterval)
        XCTAssertEqual(AlertEvaluator.evaluate(observation(reminders: true), memory: &memory, now: month), [.calibrationReminder])
    }

    func testReminderDisabled() {
        var memory = AlertMemory()
        _ = AlertEvaluator.evaluate(observation(), memory: &memory, now: start)
        let month = start.addingTimeInterval(CalibrationRules.reminderInterval * 2)
        XCTAssertEqual(AlertEvaluator.evaluate(observation(reminders: false), memory: &memory, now: month), [])
    }
}
