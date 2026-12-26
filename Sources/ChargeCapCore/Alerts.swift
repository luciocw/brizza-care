import Foundation

/// Avisos que o app pode mostrar como notificação.
public enum BatteryAlert: Equatable, Sendable {
    case topUpFinished
    case healthBelowThreshold(Int)
    case protectionStopped
    case highTemperature(Double)
    case calibrationNeedsPower
    case calibrationFinished
    case calibrationReminder
}

/// O que o app observou num ciclo de atualização.
public struct AlertObservation: Equatable, Sendable {
    public var battery: BatterySnapshot?
    /// `true` serviço respondendo, `false` instalado mas parado, `nil` não instalado ou iniciando.
    public var isServiceHealthy: Bool?
    public var completedTopUpID: UUID?
    public var topUpOutcome: TopUpOutcome?
    public var calibration: CalibrationProgress?
    public var calibrationRemindersEnabled: Bool

    public init(
        battery: BatterySnapshot?,
        isServiceHealthy: Bool?,
        completedTopUpID: UUID?,
        topUpOutcome: TopUpOutcome?,
        calibration: CalibrationProgress?,
        calibrationRemindersEnabled: Bool
    ) {
        self.battery = battery
        self.isServiceHealthy = isServiceHealthy
        self.completedTopUpID = completedTopUpID
        self.topUpOutcome = topUpOutcome
        self.calibration = calibration
        self.calibrationRemindersEnabled = calibrationRemindersEnabled
    }
}

/// O que já foi avisado, para não repetir. O app guarda isso entre aberturas.
public struct AlertMemory: Codable, Equatable, Sendable {
    public var lastSeenCompletedTopUpID: UUID?
    public var isHealthAlertArmed: Bool
    public var isTemperatureAlertArmed: Bool
    public var lastTemperatureAlertAt: Date?
    public var unhealthySince: Date?
    public var hasNotifiedProtectionStopped: Bool
    public var lastSeenCalibration: CalibrationProgress?
    public var lastCalibrationFinishedAt: Date?
    /// A última calibração concluída, com o resultado de antes e depois.
    public var lastFinishedCalibration: CalibrationProgress?
    public var lastCalibrationReminderAt: Date?
    /// Desde quando o app acompanha a bateria (base para o primeiro lembrete de calibração).
    public var trackingSince: Date?
    /// Já houve uma primeira observação?
    public var hasBaseline: Bool

    public init() {
        hasBaseline = false
        isHealthAlertArmed = true
        isTemperatureAlertArmed = true
        hasNotifiedProtectionStopped = false
    }
}

/// Decide quais avisos disparar. Função pura, testável sem notificações reais.
public enum AlertEvaluator {
    public static let healthThreshold = 80
    /// Volta a armar o aviso de saúde só acima disso (evita repetir com oscilações de 79/80).
    public static let healthRearmThreshold = 82
    public static let hotTemperature = 40.0
    public static let temperatureRearm = 37.0
    public static let temperatureCooldown: TimeInterval = 60 * 60
    /// Tempo seguido sem resposta do serviço antes de avisar (evita alarme falso ao acordar).
    public static let serviceGracePeriod: TimeInterval = 60

    public static func evaluate(
        _ observation: AlertObservation,
        memory: inout AlertMemory,
        now: Date
    ) -> [BatteryAlert] {
        var alerts: [BatteryAlert] = []
        if memory.trackingSince == nil { memory.trackingSince = now }
        defer { memory.hasBaseline = true }

        // Carga única concluída
        if let completed = observation.completedTopUpID, completed != memory.lastSeenCompletedTopUpID {
            // Na primeira observação só registra, para não avisar algo antigo.
            if memory.hasBaseline, observation.topUpOutcome == .completed {
                alerts.append(.topUpFinished)
            }
            memory.lastSeenCompletedTopUpID = completed
        }

        // Saúde da bateria
        if let health = observation.battery?.healthPercent {
            if health < healthThreshold, memory.isHealthAlertArmed {
                alerts.append(.healthBelowThreshold(health))
                memory.isHealthAlertArmed = false
            } else if health >= healthRearmThreshold {
                memory.isHealthAlertArmed = true
            }
        }

        // Temperatura
        if let temperature = observation.battery?.temperatureCelsius {
            let cooledDown = memory.lastTemperatureAlertAt.map { now.timeIntervalSince($0) >= temperatureCooldown } ?? true
            if temperature >= hotTemperature, memory.isTemperatureAlertArmed, cooledDown {
                alerts.append(.highTemperature(temperature))
                memory.isTemperatureAlertArmed = false
                memory.lastTemperatureAlertAt = now
            } else if temperature < temperatureRearm {
                memory.isTemperatureAlertArmed = true
            }
        }

        // Serviço parado
        switch observation.isServiceHealthy {
        case .some(false):
            let since = memory.unhealthySince ?? now
            memory.unhealthySince = since
            if !memory.hasNotifiedProtectionStopped, now.timeIntervalSince(since) >= serviceGracePeriod {
                alerts.append(.protectionStopped)
                memory.hasNotifiedProtectionStopped = true
            }
        case .some(true), .none:
            memory.unhealthySince = nil
            memory.hasNotifiedProtectionStopped = false
        }

        // Calibração: avisa nas mudanças de fase
        if let calibration = observation.calibration {
            let previous = memory.lastSeenCalibration
            let isSameRun = previous?.requestID == calibration.requestID
            if isSameRun, previous?.phase == .draining, calibration.phase == .charging {
                alerts.append(.calibrationNeedsPower)
            }
            if isSameRun, previous?.phase != .finished, calibration.phase == .finished {
                alerts.append(.calibrationFinished)
            }
            if calibration.phase == .finished, let finishedAt = calibration.finishedAt {
                memory.lastCalibrationFinishedAt = max(memory.lastCalibrationFinishedAt ?? finishedAt, finishedAt)
                memory.lastFinishedCalibration = calibration
            }
            memory.lastSeenCalibration = calibration
        }

        // Lembrete de calibração (opcional)
        if observation.calibrationRemindersEnabled, observation.battery != nil {
            let isCalibrating = observation.calibration.map { !$0.phase.isFinal } ?? false
            let reference = [memory.lastCalibrationFinishedAt, memory.lastCalibrationReminderAt, memory.trackingSince]
                .compactMap { $0 }
                .max() ?? now
            if !isCalibrating, now.timeIntervalSince(reference) >= CalibrationRules.reminderInterval {
                alerts.append(.calibrationReminder)
                memory.lastCalibrationReminderAt = now
            }
        }

        return alerts
    }
}
