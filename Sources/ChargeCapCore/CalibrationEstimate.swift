import Foundation

/// Quanto falta para a calibração terminar. É uma estimativa: depende do uso do Mac.
public enum CalibrationEstimate {
    /// Pontos percentuais por hora, quando não dá para medir.
    static let typicalDrainPerHour = 15.0
    /// Limites para a medida ao vivo, que oscila muito.
    static let drainPerHourRange = 5.0...40.0
    /// Carga rápida até 80% e lenta no fim.
    static let fastChargePerHour = 50.0
    static let slowChargePerHour = 25.0
    static let slowChargeStart = 80.0

    public static func remaining(
        phase: CalibrationPhase,
        battery: BatterySnapshot,
        holdStartedAt: Date? = nil,
        now: Date
    ) -> TimeInterval {
        let percent = Double(battery.percent)
        let low = Double(CalibrationRules.lowPoint)
        switch phase {
        case .draining:
            let drainHours = max(0, percent - low) / drainPerHour(battery)
            return drainHours * 3600 + chargeTime(from: min(percent, low)) + CalibrationRules.holdDuration
        case .charging:
            return chargeTime(from: percent) + CalibrationRules.holdDuration
        case .holding:
            let elapsed = holdStartedAt.map { now.timeIntervalSince($0) } ?? 0
            return min(CalibrationRules.holdDuration, max(0, CalibrationRules.holdDuration - elapsed))
        case .finished, .expired:
            return 0
        }
    }

    private static func drainPerHour(_ battery: BatterySnapshot) -> Double {
        guard
            let amperage = battery.amperageMilliamps, amperage < 0,
            let capacity = battery.maxCapacityMilliampHours, capacity > 0
        else { return typicalDrainPerHour }
        let measured = Double(-amperage) / Double(capacity) * 100
        return min(max(measured, drainPerHourRange.lowerBound), drainPerHourRange.upperBound)
    }

    private static func chargeTime(from percent: Double) -> TimeInterval {
        let fast = max(0, slowChargeStart - percent) / fastChargePerHour
        let slow = max(0, 100 - max(percent, slowChargeStart)) / slowChargePerHour
        return (fast + slow) * 3600
    }
}
