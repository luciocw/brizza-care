import Foundation

/// O que o usuário escolheu no app. Escrito pelo app, lido pelo serviço.
public struct ChargeSettings: Codable, Equatable, Sendable {
    public static let presetLimits = [80, 90, 100]
    public static let limitRange = 50...100
    public static let lowestRecharge = 20
    /// Distância mínima entre o limite e o ponto de recarga.
    public static let minimumRestGap = 5
    /// Validade de um pedido de carga única ("até amanhã", como no iPhone).
    public static let topUpValidity: TimeInterval = 24 * 60 * 60

    /// Quando falso, o Mac volta ao comportamento de fábrica (carrega até 100%).
    public var isEnabled: Bool
    /// Percentual máximo de carga.
    public var chargeLimit: Int
    /// Modo repouso: depois de chegar ao limite, só volta a carregar abaixo de `rechargeBelow`.
    public var isRestModeEnabled: Bool
    public var rechargeBelow: Int
    /// Pedido de carga única até 100%. O serviço registra a conclusão no status.
    public var topUpRequestID: UUID?
    /// Prazo do pedido: se a bateria não encher até lá, o limite volta a valer.
    public var topUpExpiresAt: Date?
    /// Calibração guiada em andamento (ou a última pedida).
    public var calibrationRequest: CalibrationRequest?
    /// Parar de carregar enquanto a bateria estiver quente.
    public var pausesWhenHot: Bool
    /// Completar a carga a tempo de um horário.
    public var readySchedule: ReadySchedule

    public init(
        isEnabled: Bool,
        chargeLimit: Int,
        isRestModeEnabled: Bool,
        rechargeBelow: Int,
        topUpRequestID: UUID?,
        topUpExpiresAt: Date? = nil,
        calibrationRequest: CalibrationRequest? = nil,
        pausesWhenHot: Bool = true,
        readySchedule: ReadySchedule = .default
    ) {
        self.isEnabled = isEnabled
        self.chargeLimit = chargeLimit
        self.isRestModeEnabled = isRestModeEnabled
        self.rechargeBelow = rechargeBelow
        self.topUpRequestID = topUpRequestID
        self.topUpExpiresAt = topUpExpiresAt
        self.calibrationRequest = calibrationRequest
        self.pausesWhenHot = pausesWhenHot
        self.readySchedule = readySchedule
    }

    public static let `default` = ChargeSettings(
        isEnabled: true,
        chargeLimit: 80,
        isRestModeEnabled: false,
        rechargeBelow: 70,
        topUpRequestID: nil
    )

    /// Valores sempre dentro do permitido, mesmo se o arquivo for editado à mão.
    public var sanitized: ChargeSettings {
        var copy = self
        copy.chargeLimit = Self.clamp(chargeLimit, to: Self.limitRange)
        let highestRecharge = copy.chargeLimit - Self.minimumRestGap
        copy.rechargeBelow = Self.clamp(rechargeBelow, to: Self.lowestRecharge...highestRecharge)
        copy.readySchedule = readySchedule.sanitized
        return copy
    }

    /// Há um pedido de carga única ainda valendo?
    public func isTopUpPending(completedTopUpID: UUID?, now: Date) -> Bool {
        guard let request = topUpRequestID, request != completedTopUpID else { return false }
        guard let expiresAt = topUpExpiresAt else { return true }
        return now < expiresAt
    }

    private static func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled, chargeLimit, isRestModeEnabled, rechargeBelow
        case topUpRequestID, topUpExpiresAt, calibrationRequest, pausesWhenHot, readySchedule
    }

    // Tolerante a campos ausentes, para não quebrar com arquivos de versões antigas.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = ChargeSettings.default
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? fallback.isEnabled
        chargeLimit = try container.decodeIfPresent(Int.self, forKey: .chargeLimit) ?? fallback.chargeLimit
        isRestModeEnabled = try container.decodeIfPresent(Bool.self, forKey: .isRestModeEnabled)
            ?? fallback.isRestModeEnabled
        rechargeBelow = try container.decodeIfPresent(Int.self, forKey: .rechargeBelow) ?? fallback.rechargeBelow
        topUpRequestID = try container.decodeIfPresent(UUID.self, forKey: .topUpRequestID)
        topUpExpiresAt = try container.decodeIfPresent(Date.self, forKey: .topUpExpiresAt)
        calibrationRequest = try container.decodeIfPresent(CalibrationRequest.self, forKey: .calibrationRequest)
        pausesWhenHot = try container.decodeIfPresent(Bool.self, forKey: .pausesWhenHot) ?? fallback.pausesWhenHot
        readySchedule = try container.decodeIfPresent(ReadySchedule.self, forKey: .readySchedule) ?? fallback.readySchedule
    }
}

/// Leitura da bateria num instante.
public struct BatterySnapshot: Codable, Equatable, Sendable {
    public var percent: Int
    public var isPluggedIn: Bool
    public var isCharging: Bool
    public var isFullyCharged: Bool
    public var cycleCount: Int?
    /// Ciclos previstos pela Apple para a vida útil da bateria (1.000 no MacBook Pro 2017).
    public var designCycleCount: Int?
    public var designCapacityMilliampHours: Int?
    public var maxCapacityMilliampHours: Int?
    public var temperatureCelsius: Double?
    /// Corrente em mA: positiva carregando, negativa descarregando.
    public var amperageMilliamps: Int?

    public init(
        percent: Int,
        isPluggedIn: Bool,
        isCharging: Bool,
        isFullyCharged: Bool,
        cycleCount: Int? = nil,
        designCycleCount: Int? = nil,
        designCapacityMilliampHours: Int? = nil,
        maxCapacityMilliampHours: Int? = nil,
        temperatureCelsius: Double? = nil,
        amperageMilliamps: Int? = nil
    ) {
        self.percent = percent
        self.isPluggedIn = isPluggedIn
        self.isCharging = isCharging
        self.isFullyCharged = isFullyCharged
        self.cycleCount = cycleCount
        self.designCycleCount = designCycleCount
        self.designCapacityMilliampHours = designCapacityMilliampHours
        self.maxCapacityMilliampHours = maxCapacityMilliampHours
        self.temperatureCelsius = temperatureCelsius
        self.amperageMilliamps = amperageMilliamps
    }

    /// Capacidade máxima atual em relação à de fábrica.
    public var healthPercent: Int? {
        guard
            let design = designCapacityMilliampHours,
            let max = maxCapacityMilliampHours,
            design > 0,
            max > 0
        else { return nil }
        return Int((Double(max) / Double(design) * 100).rounded())
    }

    /// A bateria está fornecendo energia (descarregando)?
    public var isDischarging: Bool {
        guard let amperage = amperageMilliamps else { return false }
        return amperage < 0
    }
}

public enum BatteryHealth: Equatable, Sendable {
    case good
    case fair
    case needsAttention

    public init(healthPercent: Int) {
        switch healthPercent {
        case 80...: self = .good
        case 60..<80: self = .fair
        default: self = .needsAttention
        }
    }
}

/// Como terminou a última carga única.
public enum TopUpOutcome: String, Codable, Equatable, Sendable {
    /// Chegou a 100%.
    case completed
    /// O prazo venceu antes de encher.
    case expired
}

public enum ChargeMode: String, Codable, Equatable, Sendable {
    /// Proteção desligada pelo usuário.
    case disabled
    /// Fora da tomada.
    case onBattery
    /// Na tomada, carregando até o limite.
    case chargingToLimit
    /// Na tomada, carga parada no limite.
    case holdingAtLimit
    /// Modo repouso: abaixo do limite, mas esperando cair até o ponto de recarga.
    case resting
    /// Bateria quente: a carga espera esfriar.
    case pausedForHeat
    /// Carga única até 100%.
    case toppingUp
    /// Completando até 100% para o horário marcado.
    case chargingForSchedule
    /// Calibração: precisa tirar o cabo para a bateria descer.
    case calibrationWaitingForUnplug
    /// Calibração: descendo até o ponto mínimo.
    case calibrationDraining
    /// Calibração: carregando até 100%.
    case calibrationCharging
    /// Calibração: mantendo 100% na tomada por um tempo.
    case calibrationHolding
    /// Calibração: esperando voltar à tomada para continuar.
    case calibrationNeedsPower
}

/// Estado publicado pelo serviço. Escrito pelo serviço, lido pelo app.
public struct DaemonStatus: Codable, Equatable, Sendable {
    public var updatedAt: Date
    public var battery: BatterySnapshot?
    /// Último teto gravado na SMC.
    public var appliedChargeLimit: Int?
    public var mode: ChargeMode?
    public var completedTopUpID: UUID?
    /// Como terminou a carga única de `completedTopUpID`.
    public var topUpOutcome: TopUpOutcome?
    public var calibration: CalibrationProgress?
    /// Se este Mac aceita usar a bateria com o cabo ligado.
    public var forcedDischargeSupport: ForcedDischargeSupport?
    /// Como este Mac controla a carga. Nil em status de versões antigas.
    public var controlKind: ChargeControlKind?
    public var lastError: String?

    public init(
        updatedAt: Date,
        battery: BatterySnapshot?,
        appliedChargeLimit: Int?,
        mode: ChargeMode?,
        completedTopUpID: UUID?,
        topUpOutcome: TopUpOutcome? = nil,
        calibration: CalibrationProgress? = nil,
        forcedDischargeSupport: ForcedDischargeSupport? = nil,
        controlKind: ChargeControlKind? = nil,
        lastError: String?
    ) {
        self.updatedAt = updatedAt
        self.battery = battery
        self.appliedChargeLimit = appliedChargeLimit
        self.mode = mode
        self.completedTopUpID = completedTopUpID
        self.topUpOutcome = topUpOutcome
        self.calibration = calibration
        self.forcedDischargeSupport = forcedDischargeSupport
        self.controlKind = controlKind
        self.lastError = lastError
    }
}
