import Foundation

/// "Pronto às 8h": carregar até 100% a tempo de um horário, nos dias escolhidos.
public struct ReadySchedule: Codable, Equatable, Sendable {
    /// Folga além do tempo estimado de carga.
    static let margin: TimeInterval = 30 * 60
    /// Por quanto tempo continua valendo depois do horário, se a carga atrasar ou você também.
    static let grace: TimeInterval = 60 * 60

    public var isEnabled: Bool
    public var hour: Int
    public var minute: Int
    /// Dias no padrão do `Calendar`: 1 = domingo, 7 = sábado.
    public var weekdays: Set<Int>

    public init(isEnabled: Bool, hour: Int, minute: Int, weekdays: Set<Int>) {
        self.isEnabled = isEnabled
        self.hour = hour
        self.minute = minute
        self.weekdays = weekdays
    }

    public static let `default` = ReadySchedule(isEnabled: false, hour: 8, minute: 0, weekdays: [2, 3, 4, 5, 6])

    var sanitized: ReadySchedule {
        ReadySchedule(
            isEnabled: isEnabled,
            hour: min(max(hour, 0), 23),
            minute: min(max(minute, 0), 59),
            weekdays: weekdays.filter { (1...7).contains($0) }
        )
    }

    /// Está na hora de completar a carga?
    ///
    /// O tempo é contado a partir do limite, mesmo com a carga já acima dele. Assim a janela
    /// não encolhe durante a carga, e ela não fica parando e voltando.
    func shouldCharge(percent: Int, limit: Int, now: Date, calendar: Calendar) -> Bool {
        guard isEnabled else { return false }
        let lead = CalibrationEstimate.chargeTime(from: Double(min(percent, limit))) + Self.margin
        // Ontem e amanhã entram por causa de horários perto da meia-noite.
        return (-1...1).contains { offset in
            guard
                let day = calendar.date(byAdding: .day, value: offset, to: now),
                weekdays.contains(calendar.component(.weekday, from: day)),
                let ready = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)
            else { return false }
            return now >= ready.addingTimeInterval(-lead) && now < ready.addingTimeInterval(Self.grace)
        }
    }
}
