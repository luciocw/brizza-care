import XCTest
@testable import ChargeCapCore

final class ReadyScheduleTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Sao_Paulo") ?? .current
        return calendar
    }

    /// 4 de janeiro de 2027 é uma segunda-feira.
    private func date(day: Int = 4, _ hour: Int, _ minute: Int = 0) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute)))
    }

    private func decide(
        at now: Date,
        percent: Int = 80,
        pluggedIn: Bool = true,
        celsius: Double? = nil,
        change: (inout ChargeSettings) -> Void = { _ in }
    ) -> PolicyDecision {
        var settings = ChargeSettings.default
        settings.readySchedule = ReadySchedule(isEnabled: true, hour: 8, minute: 0, weekdays: [2, 3, 4, 5, 6])
        change(&settings)
        return ChargePolicy.decide(PolicyInput(
            settings: settings,
            battery: BatterySnapshot(
                percent: percent,
                isPluggedIn: pluggedIn,
                isCharging: false,
                isFullyCharged: false,
                temperatureCelsius: celsius
            ),
            previousSMCChargeLimit: 80,
            completedTopUpID: nil,
            now: now,
            calendar: calendar
        ))
    }

    func testChargesInTimeAndGoesBackToTheLimit() throws {
        // De 80% a 100%: 48 min, mais 30 min de folga. Começa às 6h42.
        XCTAssertEqual(decide(at: try date(6, 41)).mode, .holdingAtLimit)
        let charging = decide(at: try date(6, 42))
        XCTAssertEqual(charging.mode, .chargingForSchedule)
        XCTAssertEqual(charging.smcChargeLimit, 100)
        // Já acima do limite, a janela não encolhe.
        XCTAssertEqual(decide(at: try date(6, 50), percent: 97).mode, .chargingForSchedule)
        XCTAssertEqual(decide(at: try date(8, 59), percent: 100).smcChargeLimit, 100)
        XCTAssertEqual(decide(at: try date(9), percent: 100).smcChargeLimit, 80)
    }

    func testStartsEarlierWithLowCharge() throws {
        // De 30%: 1 h até 80%, mais 48 min e a folga. Começa às 5h42.
        XCTAssertEqual(decide(at: try date(5, 41), percent: 30).mode, .chargingToLimit)
        XCTAssertEqual(decide(at: try date(5, 42), percent: 30).mode, .chargingForSchedule)
    }

    func testOnlyOnChosenDaysAndAcrossMidnight() throws {
        XCTAssertEqual(decide(at: try date(day: 3, 7)).mode, .holdingAtLimit)
        XCTAssertEqual(decide(at: try date(7)) { $0.readySchedule.weekdays = [] }.mode, .holdingAtLimit)
        // Pronto à 0h15 de segunda: a carga começa no domingo à noite.
        let midnight: (inout ChargeSettings) -> Void = {
            $0.readySchedule = ReadySchedule(isEnabled: true, hour: 0, minute: 15, weekdays: [2])
        }
        XCTAssertEqual(decide(at: try date(day: 3, 23), change: midnight).mode, .chargingForSchedule)
        XCTAssertEqual(decide(at: try date(day: 4, 23), change: midnight).mode, .holdingAtLimit)
    }

    func testRespectsOtherStates() throws {
        let now = try date(7)
        XCTAssertEqual(decide(at: now) { $0.readySchedule.isEnabled = false }.mode, .holdingAtLimit)
        XCTAssertEqual(decide(at: now) { $0.isEnabled = false }.mode, .disabled)
        XCTAssertEqual(decide(at: now, pluggedIn: false).mode, .onBattery)
        XCTAssertEqual(decide(at: now) { $0.topUpRequestID = UUID() }.mode, .toppingUp)
        XCTAssertEqual(decide(at: now, celsius: 41).mode, .pausedForHeat)
        XCTAssertEqual(decide(at: now, percent: 90) { $0.chargeLimit = 100 }.mode, .chargingToLimit)
    }

    func testOldSettingsAndInvalidValues() throws {
        let old = try JSONDecoder().decode(ChargeSettings.self, from: Data(#"{"chargeLimit": 80}"#.utf8))
        XCTAssertEqual(old.readySchedule, .default)
        XCTAssertFalse(old.readySchedule.isEnabled)

        var settings = ChargeSettings.default
        settings.readySchedule = ReadySchedule(isEnabled: true, hour: 30, minute: -1, weekdays: [0, 2, 9])
        XCTAssertEqual(
            settings.sanitized.readySchedule,
            ReadySchedule(isEnabled: true, hour: 23, minute: 0, weekdays: [2])
        )
    }
}
