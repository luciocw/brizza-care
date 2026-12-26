import ChargeCapCore
import Foundation

enum StatusTone: Equatable {
    case neutral
    case charging
    case protected
    case boosting
    case attention
}

/// Converte o estado técnico em frases simples. Sem SwiftUI, fácil de ajustar.
enum StatusPresenter {
    private static let locale = Locale(identifier: "pt_BR")

    // MARK: - Status

    /// Dias da semana no padrão do `Calendar` (1 = domingo), começando na segunda.
    static let weekdays: [(number: Int, short: String, name: String)] = [
        (2, "Seg", "Segunda"),
        (3, "Ter", "Terça"),
        (4, "Qua", "Quarta"),
        (5, "Qui", "Quinta"),
        (6, "Sex", "Sexta"),
        (7, "Sáb", "Sábado"),
        (1, "Dom", "Domingo"),
    ]

    static func title(mode: ChargeMode?, settings: ChargeSettings) -> String {
        let limit = settings.sanitized.chargeLimit
        switch mode {
        case .none: return "Aguardando o serviço"
        case .disabled: return "Proteção pausada"
        case .onBattery: return "Usando a bateria"
        case .chargingToLimit: return "Carregando até \(limit)%"
        case .holdingAtLimit: return "Pausado em \(limit)%"
        case .resting: return "Em repouso"
        case .pausedForHeat: return "Pausado: bateria quente"
        case .toppingUp: return "Carregando até 100%"
        case .chargingForSchedule: return "Carga para as \(scheduleText(settings.readySchedule))"
        case .calibrationWaitingForUnplug: return "Tire o cabo"
        case .calibrationDraining: return "Calibrando: descendo"
        case .calibrationCharging: return "Calibrando: carregando"
        case .calibrationHolding: return "Calibrando: quase lá"
        case .calibrationNeedsPower: return "Ligue na tomada"
        }
    }

    static func subtitle(mode: ChargeMode?, settings: ChargeSettings, isPluggedIn: Bool?, now: Date = Date()) -> String {
        let sanitized = settings.sanitized
        switch mode {
        case .resting:
            return "Só volta a carregar abaixo de \(sanitized.rechargeBelow)%"
        case .toppingUp:
            guard let expiresAt = sanitized.topUpExpiresAt else {
                return "Carga completa uma vez, depois volta a \(sanitized.chargeLimit)%"
            }
            return "Volta a \(sanitized.chargeLimit)% ao encher ou \(deadlineText(expiresAt, now: now))"
        case .chargingForSchedule:
            return "Completa até 100% e depois volta a \(sanitized.chargeLimit)%"
        case .pausedForHeat:
            return "Volta a carregar abaixo de \(Int(HeatPausePolicy.resumeBelow)) °C"
        case .holdingAtLimit:
            return "Usando a tomada sem gastar a bateria"
        case .calibrationWaitingForUnplug:
            return "Use o Mac fora da tomada até \(CalibrationRules.lowPoint)%"
        case .calibrationDraining:
            return "Até \(CalibrationRules.lowPoint)%, depois carrega até 100%"
        case .calibrationCharging:
            return "Mantenha na tomada até 100%"
        case .calibrationHolding:
            return "Mantendo 100% por 1 hora na tomada"
        case .calibrationNeedsPower:
            return "A calibração continua quando o cabo voltar"
        default:
            guard let isPluggedIn else { return "" }
            return isPluggedIn ? "Ligado na tomada" : "Fora da tomada"
        }
    }

    static func tone(for mode: ChargeMode?) -> StatusTone {
        switch mode {
        case .holdingAtLimit, .resting: return .protected
        case .chargingToLimit, .calibrationCharging, .calibrationHolding, .calibrationDraining: return .charging
        case .toppingUp, .chargingForSchedule: return .boosting
        case .pausedForHeat, .calibrationWaitingForUnplug, .calibrationNeedsPower: return .attention
        case .none, .disabled, .onBattery: return .neutral
        }
    }

    /// "8:00" ou "18:05".
    static func scheduleText(_ schedule: ReadySchedule) -> String {
        "\(schedule.hour):" + (schedule.minute < 10 ? "0" : "") + "\(schedule.minute)"
    }

    /// "hoje às 18:40" ou "amanhã às 18:40".
    static func deadlineText(_ date: Date, now: Date) -> String {
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return "hoje às \(time)" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "amanhã às \(time)"
        }
        return date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale))
    }

    static func presetHint(for limit: Int) -> String {
        switch limit {
        case 80: return "Recomendado se o Mac fica muito na tomada"
        case 90: return "Equilíbrio entre autonomia e vida útil"
        case 100: return "Carga completa sempre, sem proteção"
        default: return "Limite personalizado em \(limit)%"
        }
    }

    // MARK: - Detalhes da bateria

    static func healthText(for battery: BatterySnapshot?) -> String {
        guard let percent = battery?.healthPercent else { return "—" }
        let label: String
        switch BatteryHealth(healthPercent: percent) {
        case .good: label = "Boa"
        case .fair: label = "Regular"
        case .needsAttention: label = "Precisa de atenção"
        }
        return "\(label) · \(percent)%"
    }

    static func cyclesText(for battery: BatterySnapshot?) -> String {
        guard let cycles = battery?.cycleCount else { return "—" }
        let formatted = format(cycles)
        guard let design = battery?.designCycleCount else { return formatted }
        return "\(formatted) de \(format(design))"
    }

    static func temperatureText(for battery: BatterySnapshot?) -> String {
        guard let celsius = battery?.temperatureCelsius else { return "—" }
        return "\(Int(celsius.rounded())) °C"
    }

    static func isHot(_ battery: BatterySnapshot?) -> Bool {
        guard let celsius = battery?.temperatureCelsius else { return false }
        return celsius >= AlertEvaluator.hotTemperature
    }

    static func lastCalibrationText(_ date: Date?) -> String {
        guard let date else { return "Nunca calibrada pelo Brizza Care" }
        return "Última calibração: " + date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale))
    }

    static func healthHistoryText(_ history: HealthHistory) -> String {
        guard let first = history.records.first, let last = history.records.last, history.records.count > 1 else {
            return "O app anota a capacidade uma vez por dia. O gráfico aparece a partir do segundo dia."
        }
        var text = "De \(first.healthPercent)% para \(last.healthPercent)% desde \(dayText(first.date))"
        if let cycles = history.cyclesSinceStart {
            text += cycles == 1 ? ", com 1 ciclo" : ", com \(format(cycles)) ciclos"
        }
        return text + ". Oscilar 1% ou 2% é normal."
    }

    static func healthRecordText(_ record: HealthRecord) -> String {
        let cycles = record.cycleCount.map { " · \(format($0)) ciclos" } ?? ""
        return "\(dayText(record.date)): \(record.healthPercent)%\(cycles)"
    }

    private static func dayText(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale))
    }

    static func calibrationResultText(_ calibration: CalibrationProgress?) -> String? {
        guard let before = calibration?.healthBefore, let after = calibration?.healthAfter else { return nil }
        if before == after { return "Capacidade medida: \(after)%, igual a antes" }
        return "Capacidade medida: \(before)% antes, \(after)% depois"
    }

    /// "cerca de 5 h", "cerca de 1 h 30 min" ou "cerca de 20 min". Arredonda para não ficar pulando.
    static func durationText(_ interval: TimeInterval) -> String {
        let step = interval >= 3600 ? 30 : 5
        let minutes = max(step, Int((interval / 60 / Double(step)).rounded()) * step)
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return "cerca de \(rest) min" }
        return rest == 0 ? "cerca de \(hours) h" : "cerca de \(hours) h \(rest) min"
    }

    // MARK: - Notificações

    static func notificationText(for alert: BatteryAlert) -> (title: String, body: String) {
        switch alert {
        case .topUpFinished:
            return ("Carga completa", "A bateria chegou a 100%. O seu limite volta a valer sozinho.")
        case let .healthBelowThreshold(health):
            return (
                "Saúde da bateria em \(health)%",
                "A bateria guarda menos de 80% da carga original. Se a autonomia estiver curta, vale avaliar a troca."
            )
        case .protectionStopped:
            return ("A proteção da bateria parou", "Abra o Brizza Care e toque em Reativar na tela Bateria.")
        case let .highTemperature(celsius):
            return (
                "Bateria quente: \(Int(celsius.rounded())) °C",
                "Calor desgasta a bateria. Use o Mac numa superfície rígida e ventilada."
            )
        case .calibrationNeedsPower:
            return ("Pode ligar na tomada", "A bateria chegou a \(CalibrationRules.lowPoint)%. A calibração continua carregando até 100%.")
        case .calibrationFinished:
            return ("Calibração concluída", "O percentual da bateria está ajustado. O seu limite volta a valer.")
        case .calibrationReminder:
            return ("Hora de calibrar a bateria", "Já são pelo menos 3 meses sem calibrar. Leva algumas horas e ajusta o percentual mostrado.")
        }
    }

    private static func format(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }
}
