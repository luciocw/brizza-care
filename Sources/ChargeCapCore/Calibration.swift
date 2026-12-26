import Foundation

/// Pedido de calibração guiada, feito pelo app.
public struct CalibrationRequest: Codable, Equatable, Sendable {
    public var id: UUID
    public var requestedAt: Date
    /// Tentar descer a carga sem tirar o cabo (experimental nos MacBooks Intel).
    public var triesForcedDischarge: Bool

    public init(id: UUID, requestedAt: Date, triesForcedDischarge: Bool) {
        self.id = id
        self.requestedAt = requestedAt
        self.triesForcedDischarge = triesForcedDischarge
    }
}

public enum CalibrationPhase: String, Codable, Equatable, Sendable {
    /// 1. Descer até o ponto mínimo.
    case draining
    /// 2. Carregar até 100%.
    case charging
    /// 3. Manter em 100% na tomada.
    case holding
    /// Concluída.
    case finished
    /// Cancelada por demorar demais.
    case expired

    public var isFinal: Bool {
        self == .finished || self == .expired
    }
}

/// Andamento da calibração. Guardado pelo serviço no status (sobrevive a reinícios).
public struct CalibrationProgress: Codable, Equatable, Sendable {
    public var requestID: UUID
    public var phase: CalibrationPhase
    public var holdStartedAt: Date?
    public var finishedAt: Date?
    /// Capacidade medida (% da original) no começo e no fim. Nil em calibrações de versões antigas.
    public var healthBefore: Int?
    public var healthAfter: Int?

    public init(
        requestID: UUID,
        phase: CalibrationPhase,
        holdStartedAt: Date? = nil,
        finishedAt: Date? = nil,
        healthBefore: Int? = nil,
        healthAfter: Int? = nil
    ) {
        self.requestID = requestID
        self.phase = phase
        self.holdStartedAt = holdStartedAt
        self.finishedAt = finishedAt
        self.healthBefore = healthBefore
        self.healthAfter = healthAfter
    }
}

/// Se a SMC deste Mac aceita ignorar o carregador (chave CH0I).
public enum ForcedDischargeSupport: String, Codable, Equatable, Sendable {
    case unknown
    case works
    case unsupported
}

public enum CalibrationRules {
    /// Ponto mínimo da descida.
    public static let lowPoint = 15
    /// Teto usado durante a descida, para a bateria não recarregar se o cabo voltar.
    public static let drainCeiling = 20
    /// Quanto tempo seguido manter em 100% na tomada.
    public static let holdDuration: TimeInterval = 60 * 60
    /// Depois disso, uma calibração parada é abandonada.
    public static let maximumDuration: TimeInterval = 3 * 24 * 60 * 60
    /// Intervalo do lembrete opcional.
    public static let reminderInterval: TimeInterval = 90 * 24 * 60 * 60
}
