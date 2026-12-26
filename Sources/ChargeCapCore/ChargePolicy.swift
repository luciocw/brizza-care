import Foundation

public struct PolicyInput: Equatable, Sendable {
    public var settings: ChargeSettings
    public var battery: BatterySnapshot
    /// Teto que está gravado na SMC agora.
    public var previousSMCChargeLimit: Int?
    public var completedTopUpID: UUID?
    public var calibration: CalibrationProgress?
    public var forcedDischargeSupport: ForcedDischargeSupport
    /// Teto que valeria sem a pausa por calor. Nil quando a carga não está pausada por calor.
    public var heatPausedCeiling: Int?
    public var now: Date
    public var calendar: Calendar

    public init(
        settings: ChargeSettings,
        battery: BatterySnapshot,
        previousSMCChargeLimit: Int?,
        completedTopUpID: UUID?,
        calibration: CalibrationProgress? = nil,
        forcedDischargeSupport: ForcedDischargeSupport = .unknown,
        heatPausedCeiling: Int? = nil,
        now: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) {
        self.settings = settings
        self.battery = battery
        self.previousSMCChargeLimit = previousSMCChargeLimit
        self.completedTopUpID = completedTopUpID
        self.calibration = calibration
        self.forcedDischargeSupport = forcedDischargeSupport
        self.heatPausedCeiling = heatPausedCeiling
        self.now = now
        self.calendar = calendar
    }
}

public struct PolicyDecision: Equatable, Sendable {
    /// Valor a gravar na chave BCLM da SMC (teto de carga).
    public var smcChargeLimit: Int
    /// Ignorar o carregador e usar a bateria (chave CH0I). Só na calibração.
    public var forceDischarge: Bool
    public var mode: ChargeMode
    public var completedTopUpID: UUID?
    /// Preenchido só no ciclo em que a carga única termina.
    public var topUpOutcome: TopUpOutcome?
    public var calibration: CalibrationProgress?
    /// Teto a devolver quando a bateria esfriar. Nil quando não há pausa por calor.
    public var heatPausedCeiling: Int?

    public init(
        smcChargeLimit: Int,
        forceDischarge: Bool = false,
        mode: ChargeMode,
        completedTopUpID: UUID?,
        topUpOutcome: TopUpOutcome? = nil,
        calibration: CalibrationProgress? = nil,
        heatPausedCeiling: Int? = nil
    ) {
        self.smcChargeLimit = smcChargeLimit
        self.forceDischarge = forceDischarge
        self.mode = mode
        self.completedTopUpID = completedTopUpID
        self.topUpOutcome = topUpOutcome
        self.calibration = calibration
        self.heatPausedCeiling = heatPausedCeiling
    }
}

/// Decide o que gravar na SMC. Função pura: mesmas entradas, mesma saída.
/// Toda a regra de negócio fica aqui; o serviço só executa.
///
/// Ordem de prioridade: proteção pausada > calibração > carga única > horário marcado > limite normal.
/// A pausa por calor vale por cima de qualquer uma que esteja carregando.
///
/// No MacBook Intel, a SMC para de carregar ao atingir o teto (BCLM) e o Mac passa a
/// usar a fonte direto. O modo repouso baixa o teto temporariamente para o ponto de
/// recarga, para a bateria não ficar dando "carguinhas" de 1–2%.
public enum ChargePolicy {
    public static let factoryChargeLimit = 100

    public static func decide(_ input: PolicyInput) -> PolicyDecision {
        var decision = decideIgnoringHeat(input)
        guard input.settings.pausesWhenHot, isCharging(decision.mode) else { return decision }
        guard HeatPausePolicy.shouldPause(battery: input.battery, isPaused: input.heatPausedCeiling != nil) else {
            return decision
        }
        decision.heatPausedCeiling = decision.smcChargeLimit
        decision.smcChargeLimit = HeatPausePolicy.pausedCeiling
        decision.mode = .pausedForHeat
        return decision
    }

    /// Só há o que pausar quando a bateria está recebendo carga.
    private static func isCharging(_ mode: ChargeMode) -> Bool {
        switch mode {
        case .chargingToLimit, .toppingUp, .chargingForSchedule, .calibrationCharging: return true
        default: return false
        }
    }

    private static func decideIgnoringHeat(_ input: PolicyInput) -> PolicyDecision {
        let settings = input.settings.sanitized
        let battery = input.battery

        var calibration = input.calibration
        // Pedido cancelado no meio: esquece o andamento. Sem isto, o app achava que ainda
        // havia uma calibração em curso e o lembrete nunca mais aparecia.
        if settings.calibrationRequest == nil, calibration?.phase.isFinal == false {
            calibration = nil
        }

        guard settings.isEnabled else {
            return PolicyDecision(
                smcChargeLimit: factoryChargeLimit,
                mode: .disabled,
                completedTopUpID: input.completedTopUpID,
                calibration: calibration
            )
        }

        // 1. Calibração
        if let request = settings.calibrationRequest {
            let step = calibrationStep(request: request, input: input)
            calibration = step.progress
            if var decision = step.decision {
                decision.completedTopUpID = input.completedTopUpID
                return decision
            }
        }

        // 2. Carga única até 100%
        var completed = input.completedTopUpID
        var outcome: TopUpOutcome?
        if let requestID = settings.topUpRequestID, requestID != completed {
            if let expiresAt = settings.topUpExpiresAt, input.now >= expiresAt {
                completed = requestID
                outcome = .expired
            } else if reachedFull(battery, previousLimit: input.previousSMCChargeLimit) {
                completed = requestID
                outcome = .completed
            } else {
                return PolicyDecision(
                    smcChargeLimit: factoryChargeLimit,
                    mode: battery.isPluggedIn ? .toppingUp : .onBattery,
                    completedTopUpID: completed,
                    calibration: calibration
                )
            }
        }

        // 3. Horário marcado
        let limit = settings.chargeLimit
        if limit < factoryChargeLimit,
           settings.readySchedule.shouldCharge(
               percent: battery.percent,
               limit: limit,
               now: input.now,
               calendar: input.calendar
           ) {
            return PolicyDecision(
                smcChargeLimit: factoryChargeLimit,
                mode: battery.isPluggedIn ? .chargingForSchedule : .onBattery,
                completedTopUpID: completed,
                topUpOutcome: outcome,
                calibration: calibration
            )
        }

        // 4. Limite normal (com modo repouso opcional)
        let target = restAwareTarget(settings: settings, battery: battery, previous: input.heatPausedCeiling ?? input.previousSMCChargeLimit)

        return PolicyDecision(
            smcChargeLimit: target,
            mode: normalMode(for: battery, limit: limit, target: target),
            completedTopUpID: completed,
            topUpOutcome: outcome,
            calibration: calibration
        )
    }

    /// Com o teto em 80%, a SMC também marca "carga completa" ao chegar em 80%.
    /// Por isso o sinal de completo só vale quando o teto já está em 100%.
    static func reachedFull(_ battery: BatterySnapshot, previousLimit: Int?) -> Bool {
        battery.percent >= 100 || (battery.isFullyCharged && previousLimit == factoryChargeLimit)
    }

    // MARK: - Calibração

    private struct CalibrationStep {
        var progress: CalibrationProgress
        /// `nil` quando a calibração terminou e o limite normal volta a valer.
        var decision: PolicyDecision?
    }

    private static func calibrationStep(request: CalibrationRequest, input: PolicyInput) -> CalibrationStep {
        let battery = input.battery
        var progress: CalibrationProgress
        if let existing = input.calibration, existing.requestID == request.id {
            progress = existing
        } else {
            progress = CalibrationProgress(requestID: request.id, phase: .draining, healthBefore: battery.healthPercent)
        }

        if progress.phase.isFinal {
            return CalibrationStep(progress: progress, decision: nil)
        }

        if input.now.timeIntervalSince(request.requestedAt) > CalibrationRules.maximumDuration {
            progress.phase = .expired
            progress.finishedAt = input.now
            return CalibrationStep(progress: progress, decision: nil)
        }

        // A hora em 100% só vale na tomada. Tirou o cabo: volta a carregar e a hora recomeça.
        if progress.phase == .holding, !battery.isPluggedIn {
            progress.phase = .charging
            progress.holdStartedAt = nil
        }

        // Fases podem avançar mais de uma vez no mesmo ciclo.
        if progress.phase == .draining, battery.percent <= CalibrationRules.lowPoint {
            progress.phase = .charging
        }
        if progress.phase == .charging,
           battery.isPluggedIn,
           reachedFull(battery, previousLimit: input.previousSMCChargeLimit) {
            progress.phase = .holding
            progress.holdStartedAt = input.now
        }
        if progress.phase == .holding,
           let start = progress.holdStartedAt,
           input.now.timeIntervalSince(start) >= CalibrationRules.holdDuration {
            progress.phase = .finished
            progress.finishedAt = input.now
            progress.healthAfter = battery.healthPercent
            return CalibrationStep(progress: progress, decision: nil)
        }

        let decision: PolicyDecision
        switch progress.phase {
        case .draining:
            let canForce = request.triesForcedDischarge && input.forcedDischargeSupport != .unsupported
            if canForce {
                decision = PolicyDecision(
                    smcChargeLimit: CalibrationRules.drainCeiling,
                    forceDischarge: true,
                    mode: .calibrationDraining,
                    completedTopUpID: nil,
                    calibration: progress
                )
            } else {
                decision = PolicyDecision(
                    smcChargeLimit: CalibrationRules.drainCeiling,
                    mode: battery.isPluggedIn ? .calibrationWaitingForUnplug : .calibrationDraining,
                    completedTopUpID: nil,
                    calibration: progress
                )
            }
        case .charging:
            decision = PolicyDecision(
                smcChargeLimit: factoryChargeLimit,
                mode: battery.isPluggedIn ? .calibrationCharging : .calibrationNeedsPower,
                completedTopUpID: nil,
                calibration: progress
            )
        case .holding:
            decision = PolicyDecision(
                smcChargeLimit: factoryChargeLimit,
                mode: .calibrationHolding,
                completedTopUpID: nil,
                calibration: progress
            )
        case .finished, .expired:
            return CalibrationStep(progress: progress, decision: nil)
        }
        return CalibrationStep(progress: progress, decision: decision)
    }

    // MARK: - Limite normal

    private static func restAwareTarget(
        settings: ChargeSettings,
        battery: BatterySnapshot,
        previous: Int?
    ) -> Int {
        let limit = settings.chargeLimit
        guard settings.isRestModeEnabled, limit < factoryChargeLimit else { return limit }

        let rechargeBelow = settings.rechargeBelow
        if battery.percent >= limit { return rechargeBelow }
        if battery.percent <= rechargeBelow { return limit }
        // Entre os dois pontos: mantém o que já estava valendo (histerese).
        if previous == rechargeBelow { return rechargeBelow }
        return limit
    }

    private static func normalMode(for battery: BatterySnapshot, limit: Int, target: Int) -> ChargeMode {
        if !battery.isPluggedIn { return .onBattery }
        if battery.percent >= limit { return .holdingAtLimit }
        if target < limit { return .resting }
        return .chargingToLimit
    }
}
