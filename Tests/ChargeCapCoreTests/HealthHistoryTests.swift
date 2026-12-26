import XCTest
@testable import ChargeCapCore

final class HealthHistoryTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 86_400
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    private func battery(max: Int?, cycles: Int? = 100) -> BatterySnapshot {
        BatterySnapshot(
            percent: 70,
            isPluggedIn: true,
            isCharging: false,
            isFullyCharged: false,
            cycleCount: cycles,
            designCapacityMilliampHours: 5000,
            maxCapacityMilliampHours: max
        )
    }

    func testRecordsOncePerDayAndSkipsMissingHealth() {
        var history = HealthHistory()
        XCTAssertFalse(history.record(battery(max: nil), at: start, calendar: calendar))
        XCTAssertTrue(history.record(battery(max: 4500), at: start, calendar: calendar))
        XCTAssertFalse(history.record(battery(max: 4400), at: start.addingTimeInterval(60), calendar: calendar))
        XCTAssertTrue(history.record(battery(max: 4400, cycles: 103), at: start.addingTimeInterval(day), calendar: calendar))
        // Relógio atrasado não bagunça a ordem.
        XCTAssertFalse(history.record(battery(max: 4400), at: start.addingTimeInterval(-day), calendar: calendar))
        XCTAssertEqual(history.records.map(\.healthPercent), [90, 88])
        XCTAssertEqual(history.cyclesSinceStart, 3)
    }

    func testCyclesAreUnknownAfterBatterySwap() {
        let history = HealthHistory(records: [
            HealthRecord(date: start, healthPercent: 70, cycleCount: 900),
            HealthRecord(date: start.addingTimeInterval(day), healthPercent: 100, cycleCount: 2),
        ])
        XCTAssertNil(history.cyclesSinceStart)
    }

    func testMonthlyKeepsLastOfEachMonthNewestFirst() {
        let records = (0..<70).map {
            HealthRecord(date: start.addingTimeInterval(Double($0) * day), healthPercent: 90, cycleCount: $0)
        }
        let monthly = HealthHistory(records: records).monthly(calendar: calendar)
        XCTAssertEqual(monthly.first, records.last)
        let months = monthly.map { calendar.component(.month, from: $0.date) }
        XCTAssertEqual(Set(months).count, months.count)
    }

    func testStoreRoundTripAndUnreadableFileIsKept() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HealthHistoryStore(fileURL: folder.appendingPathComponent("saude.json"))
        XCTAssertEqual(store.load(), HealthHistory())

        let history = HealthHistory(records: [HealthRecord(date: start, healthPercent: 90, cycleCount: nil)])
        try store.save(history)
        XCTAssertEqual(store.load(), history)

        try Data("quebrado".utf8).write(to: store.fileURL)
        XCTAssertEqual(store.load(), HealthHistory())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path))
    }
}
