import ChargeCapCore
import Foundation
import BrizzaCore

/// Serviço que roda como root (via launchd).
///
/// Faz duas coisas:
/// 1. Mantém o limite de carga da bateria (laço a cada 5 s, como o antigo `chargecapd`).
/// 2. Atende pedidos do app pelo XPC: limpeza de pastas do sistema, manutenção e itens de
///    inicialização. Só ações fixas e validadas (`PrivilegedPathPolicy`).
///
/// Uso:
///   brizza-helper           roda em loop (é assim que o launchd chama)
///   brizza-helper --reset   volta a carga ao padrão de fábrica e sai (usado na desinstalação)
@main
enum HelperMain {
    static let tickInterval: Duration = .seconds(5)
    /// Mantido vivo enquanto o processo roda.
    static var listener: HelperListener?
    static var heatGuard: HeatPauseGuard?

    static func main() async {
        let arguments = CommandLine.arguments.dropFirst()

        if arguments.contains("--reset") {
            exit(resetToFactory() ? EXIT_SUCCESS : EXIT_FAILURE)
        }

        guard getuid() == 0 else {
            logMessage("brizza-helper precisa rodar como root")
            exit(EXIT_FAILURE)
        }

        prepareSharedDirectory()
        Quarantine.purgeExpired(now: Date())

        let listener = HelperListener()
        listener.start()
        Self.listener = listener
        logMessage("brizza-helper iniciado (protocolo \(AppIdentity.helperProtocolVersion))")

        guard let smc = try? SMCClient() else {
            // Sem SMC (não deveria acontecer num Mac): o serviço segue atendendo o app.
            logMessage("Não foi possível abrir a SMC; controle de bateria desligado")
            await idleForever()
            return
        }

        // Segurança: nunca começa com o carregador ignorado (ex.: depois de uma queda).
        let initialKind = ControlLoop.detectKind(smc: smc)
        ControlLoop.releaseAllOverrides(smc: smc, kind: initialKind)
        let heatGuard = HeatPauseGuard(smc: smc, kind: initialKind)
        heatGuard.startWatchingSleep()
        Self.heatGuard = heatGuard
        installTerminationHandlers()

        var loop = ControlLoop(smc: smc, store: SharedStore(), kind: initialKind)
        logMessage("Controle de carga: \(initialKind.rawValue)")

        var lastPurge = Date()
        while true {
            let now = Date()
            heatGuard.runTick { canPause in
                loop.tick(now: now, canPauseForHeat: canPause)
                return loop.heatPausedCeiling
            }
            if now.timeIntervalSince(lastPurge) > 6 * 3600 {
                Quarantine.purgeExpired(now: now)
                lastPurge = now
            }
            try? await Task.sleep(for: tickInterval)
        }
    }

    private static func idleForever() async {
        while true {
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    /// Ao desligar o Mac ou parar o serviço, devolve o carregador ao normal.
    /// O teto de carga dos Intel (BCLM) é mantido de propósito.
    private static func installTerminationHandlers() {
        let queue = DispatchQueue(label: "brizza-helper.signals")
        for signalNumber in [SIGTERM, SIGINT] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: queue)
            source.setEventHandler {
                heatGuard?.suspend()
                if let smc = try? SMCClient() {
                    ControlLoop.releaseAllOverrides(smc: smc, kind: ControlLoop.detectKind(smc: smc))
                }
                logMessage("brizza-helper encerrado")
                exit(EXIT_SUCCESS)
            }
            source.resume()
            terminationSources.append(source)
        }
    }

    private static var terminationSources: [DispatchSourceSignal] = []

    private static func resetToFactory() -> Bool {
        do {
            let smc = try SMCClient()
            let kind = ControlLoop.detectKind(smc: smc)
            ControlLoop.releaseAllOverrides(smc: smc, kind: kind)
            if kind == .intelChargeLimit {
                try smc.writeChargeLimit(ChargePolicy.factoryChargeLimit)
            }
            logMessage("Mac restaurado ao padrão de fábrica (carga até 100%)")
            return true
        } catch {
            logMessage("Falha ao restaurar o padrão: \(error)")
            return false
        }
    }

    /// Garante a pasta compartilhada: dono root, grupo admin, 775.
    private static func prepareSharedDirectory() {
        let manager = FileManager.default
        for url in [AppIdentity.sharedDirectory, AppIdentity.quarantineDirectory, AppIdentity.disabledSystemLaunchItems] {
            do {
                try manager.createDirectory(at: url, withIntermediateDirectories: true)
                let permissions = url == AppIdentity.sharedDirectory ? 0o775 : 0o755
                try manager.setAttributes(
                    [.groupOwnerAccountName: "admin", .posixPermissions: permissions],
                    ofItemAtPath: url.path
                )
            } catch {
                logMessage("Falha ao preparar \(url.path): \(error)")
            }
        }
    }
}

/// Um ciclo: lê bateria e configurações, decide, grava na SMC se mudou e publica o status.
struct ControlLoop {
    /// Quanto esperar a bateria começar a descarregar antes de concluir que o Mac não aceita.
    static let forcedDischargeProbeTime: TimeInterval = 120

    let smc: SMCClient
    let store: SharedStore
    let kind: ChargeControlKind
    private var completedTopUpID: UUID?
    private var topUpOutcome: TopUpOutcome?
    private var calibration: CalibrationProgress?
    private var forcedDischargeSupport: ForcedDischargeSupport
    private var isForceDischargeActive = false
    private var forcedDischargeSince: Date?
    /// Apple Silicon: carga bloqueada agora?
    private var isChargeInhibited = false
    /// Teto a devolver quando a bateria esfriar. Nil sem pausa por calor.
    private(set) var heatPausedCeiling: Int?

    init(smc: SMCClient, store: SharedStore, kind: ChargeControlKind) {
        self.smc = smc
        self.store = store
        self.kind = kind
        // Retoma o que foi registrado antes, mesmo depois de reiniciar o Mac.
        let previous = try? store.loadStatus()
        completedTopUpID = previous?.completedTopUpID
        topUpOutcome = previous?.topUpOutcome
        calibration = previous?.calibration
        forcedDischargeSupport = previous?.forcedDischargeSupport ?? .unknown
    }

    static func detectKind(smc: SMCClient) -> ChargeControlKind {
        // Sem bateria (Mac mini, iMac): nunca grava nada nas chaves de carga.
        guard (try? BatteryReader.read()) != nil else { return .unsupported }
        if (try? smc.readChargeLimit()) != nil { return .intelChargeLimit }
        if smc.hasKey(SMCClient.inhibitChargeKey) || SMCClient.inhibitChargeLegacyKeys.allSatisfy(smc.hasKey) {
            return .appleSiliconInhibit
        }
        return .unsupported
    }

    /// Volta carregador e carga ao normal (sem mexer no teto dos Intel).
    static func releaseAllOverrides(smc: SMCClient, kind: ChargeControlKind) {
        switch kind {
        case .intelChargeLimit:
            try? smc.writeForceDischarge(false)
        case .appleSiliconInhibit:
            try? smc.writeChargeInhibit(false)
            try? smc.writeAdapterDisabled(false)
        case .unsupported:
            break
        }
    }

    mutating func tick(now: Date, canPauseForHeat: Bool) {
        var lastError: String?

        var settings: ChargeSettings
        do {
            settings = try store.loadSettings() ?? .default
        } catch {
            settings = .default
            lastError = "As configurações estavam corrompidas. Usando 80% até você escolher de novo."
            logMessage("settings.json ilegível: \(error)")
        }

        if !canPauseForHeat { settings.pausesWhenHot = false }

        let battery: BatterySnapshot
        do {
            battery = try BatteryReader.read()
        } catch {
            setForceDischarge(false, now: now)
            publish(battery: nil, applied: nil, mode: nil, error: "Este Mac não tem bateria interna.", now: now)
            return
        }

        guard kind != .unsupported else {
            publish(
                battery: battery,
                applied: nil,
                mode: nil,
                error: "Este Mac não permite limitar a carga. A saúde da bateria continua aparecendo.",
                now: now
            )
            return
        }

        let current: Int?
        switch kind {
        case .intelChargeLimit:
            current = try? smc.readChargeLimit()
        case .appleSiliconInhibit, .unsupported:
            current = nil
        }

        updateForcedDischargeSupport(battery: battery, now: now)

        let decision = ChargePolicy.decide(PolicyInput(
            settings: settings,
            battery: battery,
            previousSMCChargeLimit: current,
            completedTopUpID: completedTopUpID,
            calibration: calibration,
            forcedDischargeSupport: forcedDischargeSupport,
            heatPausedCeiling: heatPausedCeiling,
            now: now
        ))
        if (decision.heatPausedCeiling == nil) != (heatPausedCeiling == nil) {
            logMessage(decision.heatPausedCeiling == nil ? "Fim da pausa por calor" : "Carga pausada: bateria quente")
        }
        heatPausedCeiling = decision.heatPausedCeiling
        completedTopUpID = decision.completedTopUpID
        if let outcome = decision.topUpOutcome {
            topUpOutcome = outcome
            logMessage("Carga única encerrada: \(outcome.rawValue)")
        }
        if decision.calibration?.phase != calibration?.phase, let phase = decision.calibration?.phase {
            logMessage("Calibração: \(phase.rawValue)")
        }
        calibration = decision.calibration

        var applied = current
        switch kind {
        case .intelChargeLimit:
            // Grava só quando difere. Se o macOS sobrescrever o valor, o próximo ciclo corrige.
            if current != decision.smcChargeLimit {
                do {
                    try smc.writeChargeLimit(decision.smcChargeLimit)
                    applied = decision.smcChargeLimit
                    logMessage("Teto de carga: \(decision.smcChargeLimit)% (\(decision.mode.rawValue))")
                } catch {
                    lastError = "Não foi possível aplicar o limite. Tentando de novo em instantes."
                    logMessage("Falha ao gravar o teto: \(error)")
                }
            }
        case .appleSiliconInhibit:
            let inhibit = ChargeInhibitPolicy.shouldInhibit(
                percent: battery.percent,
                ceiling: decision.smcChargeLimit,
                currentlyInhibited: isChargeInhibited
            )
            // Regrava a cada ciclo: o macOS pode desfazer o bloqueio depois do repouso.
            do {
                try smc.writeChargeInhibit(inhibit)
                if inhibit != isChargeInhibited {
                    logMessage(inhibit ? "Carga pausada em \(battery.percent)%" : "Carga liberada até \(decision.smcChargeLimit)%")
                }
                isChargeInhibited = inhibit
                applied = decision.smcChargeLimit
            } catch {
                lastError = "Não foi possível aplicar o limite. Tentando de novo em instantes."
                logMessage("Falha ao bloquear a carga: \(error)")
            }
        case .unsupported:
            break
        }

        setForceDischarge(decision.forceDischarge, now: now)

        publish(battery: battery, applied: applied, mode: decision.mode, error: lastError, now: now)
    }

    /// Descobre se este Mac aceita usar a bateria na tomada: com a chave ligada, ela deve descarregar.
    private mutating func updateForcedDischargeSupport(battery: BatterySnapshot, now: Date) {
        guard isForceDischargeActive, forcedDischargeSupport == .unknown, let since = forcedDischargeSince else { return }
        if battery.isDischarging {
            forcedDischargeSupport = .works
            logMessage("Descarga com o cabo ligado funciona neste Mac")
        } else if now.timeIntervalSince(since) >= Self.forcedDischargeProbeTime {
            forcedDischargeSupport = .unsupported
            logMessage("Descarga com o cabo ligado não funciona neste Mac; usando o modo manual")
            setForceDischarge(false, now: now)
        }
    }

    private mutating func setForceDischarge(_ isEnabled: Bool, now: Date) {
        guard isEnabled != isForceDischargeActive else { return }
        do {
            switch kind {
            case .intelChargeLimit: try smc.writeForceDischarge(isEnabled)
            case .appleSiliconInhibit: try smc.writeAdapterDisabled(isEnabled)
            case .unsupported: return
            }
            isForceDischargeActive = isEnabled
            forcedDischargeSince = isEnabled ? now : nil
            logMessage(isEnabled ? "Carregador ignorado (calibração)" : "Carregador de volta ao normal")
        } catch let error as SMCError where error.isKeyNotFound {
            isForceDischargeActive = false
            forcedDischargeSince = nil
            if isEnabled {
                forcedDischargeSupport = .unsupported
                logMessage("Este Mac não aceita usar a bateria na tomada; usando o modo manual")
            }
        } catch {
            logMessage("Falha ao mudar o uso do carregador: \(error)")
        }
    }

    private func publish(battery: BatterySnapshot?, applied: Int?, mode: ChargeMode?, error: String?, now: Date) {
        let status = DaemonStatus(
            updatedAt: now,
            battery: battery,
            appliedChargeLimit: applied,
            mode: mode,
            completedTopUpID: completedTopUpID,
            topUpOutcome: topUpOutcome,
            calibration: calibration,
            forcedDischargeSupport: forcedDischargeSupport,
            controlKind: kind,
            lastError: error
        )
        do {
            try store.saveStatus(status)
        } catch {
            logMessage("Falha ao gravar status: \(error)")
        }
    }
}

func logMessage(_ message: String) {
    let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(message)\n"
    FileHandle.standardError.write(Data(line.utf8))
}
