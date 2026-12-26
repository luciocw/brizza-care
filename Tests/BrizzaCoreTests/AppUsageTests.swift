import XCTest
@testable import BrizzaCore

final class AppUsageTests: XCTestCase {
    private let chrome = "/Applications/Google Chrome.app"

    private func sample(_ pid: Int32, _ path: String, cpu: UInt64, memory: UInt64 = 0, start: UInt64 = 1) -> ProcessSample {
        ProcessSample(pid: pid, startedAt: start, path: path, cpuNanoseconds: cpu, memoryBytes: memory)
    }

    func testSumsHelpersIntoTheApp() {
        let main = chrome + "/Contents/MacOS/Google Chrome"
        let helper = chrome + "/Contents/Frameworks/X.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"
        let apps = AppUsageCalculator.usage(
            from: [sample(1, main, cpu: 0), sample(2, helper, cpu: 1_000_000_000)],
            to: [sample(1, main, cpu: 1_000_000_000, memory: 100), sample(2, helper, cpu: 4_000_000_000, memory: 50)],
            elapsed: 2
        )
        XCTAssertEqual(apps, [AppUsage(id: chrome, name: "Google Chrome", cpuPercent: 200, memoryBytes: 150)])
    }

    func testNewOrReusedProcessDoesNotCountPastCPU() {
        let apps = AppUsageCalculator.usage(
            from: [sample(1, "/usr/bin/a", cpu: 10)],
            to: [sample(1, "/usr/bin/b", cpu: 9_000_000_000, memory: 7, start: 2)],
            elapsed: 2
        )
        XCTAssertEqual(apps, [AppUsage(id: "/usr/bin/b", name: "b", cpuPercent: 0, memoryBytes: 7)])
        XCTAssertEqual(AppUsageCalculator.usage(from: [], to: [sample(1, "/a", cpu: 1)], elapsed: 0), [])
    }

    func testRankingAndNames() {
        let apps = (1...7).map { AppUsage(id: "/\($0)", name: "\($0)", cpuPercent: Double($0), memoryBytes: UInt64(10 - $0)) }
            + [AppUsage(id: "/parado", name: "parado", cpuPercent: 0.01, memoryBytes: 0)]
        XCTAssertEqual(AppUsageCalculator.topByCPU(apps).map(\.name), ["7", "6", "5", "4", "3"])
        XCTAssertEqual(AppUsageCalculator.topByMemory(apps).map(\.name), ["1", "2", "3", "4", "5"])
        XCTAssertEqual(AppUsageCalculator.topByCPU(apps, count: 20).count, 7)
        XCTAssertEqual(
            AppUsageCalculator.displayName(of: "/System/X/com.apple.WebKit.WebContent"),
            "Páginas da web (Safari e outros)"
        )
    }
}
