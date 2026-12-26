import AppKit
import BrizzaCore
import ChargeCapCore
import Foundation
import ServiceManagement

enum ServiceState: Equatable {
    case notInstalled
    case starting
    case running
    case notResponding
}

/// Estado do app. Lê o status publicado pelo serviço, grava as escolhas do usuário
/// e dispara as notificações.
@MainActor
final class BatteryModel: ObservableObject {
    static let pollInterval: Duration = .seconds(3)
    /// Sem status novo por mais que isso, o serviço é considerado parado.
    static let staleAfter: TimeInterval = 30
    static let startupGrace: TimeInterval = 20

    private enum DefaultsKey {
        static let alertMemory = "alertMemory"
        static let calibrationReminders = "calibrationRemindersEnabled"
    }

    @Published private(set) var settings: ChargeSettings
    @Published private(set) var status: DaemonStatus?
    @Published private(set) var serviceState: ServiceState = .notInstalled
    @Published private(set) var launchesAtLogin: Bool
    @Published private(set) var calibrationRemindersEnabled: Bool
    @Published private(set) var isWorking = false
    @Published var errorMessage: String?
    /// Resultado da última instalação do serviço, para mostrar em Ajustes.
    @Published private(set) var serviceMessage: String?

    /// Capacidade e ciclos, um registro por dia.
    @Published private(set) var healthHistory: HealthHistory

    private let healthStore = HealthHistoryStore(fileURL: UserPaths().batteryHealthFile)
    private let store = SharedStore()
    private let notifier = Notifier()
    private let defaults = UserDefaults.standard
    private var alertMemory: AlertMemory
    private var installedAt: Date?
    private var pollTask: Task<Void, Never>?

    init() {
        settings = (try? SharedStore().loadSettings()) ?? .default
        healthHistory = HealthHistoryStore(fileURL: UserPaths().batteryHealthFile).load()
        launchesAtLogin = SMAppService.mainApp.status == .enabled
        calibrationRemindersEnabled = UserDefaults.standard.object(forKey: DefaultsKey.calibrationReminders) as? Bool ?? false
        alertMemory = Self.loadAlertMemory(from: UserDefaults.standard)
        status = try? store.loadStatus()
        serviceState = computeServiceState(now: Date())
    }

    /// Começa a acompanhar o serviço. Chamado uma vez, quando o app termina de abrir.
    func start() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            await self?.notifier.requestAuthorization()
            while !Task.isCancelled {
                guard let self else { return }
                self.refresh()
                try? await Task.sleep(for: Self.pollInterval)
            }
        }
    }

    // MARK: - Leitura

    var battery: BatterySnapshot? { status?.battery }

    var isTopUpActive: Bool {
        settings.isTopUpPending(completedTopUpID: status?.completedTopUpID, now: Date())
    }

    /// Calibração pedida e ainda não concluída.
    var activeCalibration: CalibrationRequest? {
        guard let request = settings.calibrationRequest else { return nil }
        if let progress = status?.calibration, progress.requestID == request.id, progress.phase.isFinal {
            return nil
        }
        return request
    }

    /// Fase atual da calibração ativa (antes do serviço responder, assume a primeira).
    var calibrationPhase: CalibrationPhase? {
        guard let request = activeCalibration else { return nil }
        guard let progress = status?.calibration, progress.requestID == request.id else { return .draining }
        return progress.phase
    }

    /// Vem da memória do app: o status do serviço só guarda a calibração mais recente,
    /// e a data sumia ao começar (ou cancelar) outra.
    var lastCalibrationFinishedAt: Date? { alertMemory.lastCalibrationFinishedAt }
    /// Última calibração concluída, com a capacidade de antes e depois.
    var lastCalibration: CalibrationProgress? { alertMemory.lastFinishedCalibration }

    func refresh() {
        let now = Date()
        status = try? store.loadStatus()
        serviceState = computeServiceState(now: now)
        evaluateAlerts(now: now)
        recordHealth(now: now)
    }

    /// Só com leitura nova: um status velho repetiria o valor do último dia de uso.
    private func recordHealth(now: Date) {
        guard pollTask != nil, serviceState == .running, let battery else { return }
        var next = healthHistory
        guard next.record(battery, at: now) else { return }
        healthHistory = next
        // Se não gravar agora, fica em memória e vai junto no próximo dia.
        try? healthStore.save(next)
    }

    private func computeServiceState(now: Date) -> ServiceState {
        guard ServiceInstaller.isInstalled else { return .notInstalled }
        if let status, now.timeIntervalSince(status.updatedAt) < Self.staleAfter {
            return .running
        }
        if let installedAt, now.timeIntervalSince(installedAt) < Self.startupGrace {
            return .starting
        }
        return .notResponding
    }

    // MARK: - Notificações

    private func evaluateAlerts(now: Date) {
        let healthy: Bool?
        switch serviceState {
        case .running: healthy = true
        case .notResponding: healthy = false
        case .starting, .notInstalled: healthy = nil
        }

        let observation = AlertObservation(
            battery: status?.battery,
            isServiceHealthy: healthy,
            completedTopUpID: status?.completedTopUpID,
            topUpOutcome: status?.topUpOutcome,
            calibration: status?.calibration,
            calibrationRemindersEnabled: calibrationRemindersEnabled && serviceState == .running
        )

        var memory = alertMemory
        let alerts = AlertEvaluator.evaluate(observation, memory: &memory, now: now)
        for alert in alerts {
            notifier.send(alert)
        }
        if memory != alertMemory {
            alertMemory = memory
            saveAlertMemory()
        }
    }

    private static func loadAlertMemory(from defaults: UserDefaults) -> AlertMemory {
        guard
            let data = defaults.data(forKey: DefaultsKey.alertMemory),
            let memory = try? JSONDecoder().decode(AlertMemory.self, from: data)
        else { return AlertMemory() }
        return memory
    }

    private func saveAlertMemory() {
        guard let data = try? JSONEncoder().encode(alertMemory) else { return }
        defaults.set(data, forKey: DefaultsKey.alertMemory)
    }

    // MARK: - Ações do usuário

    func selectLimit(_ limit: Int) {
        update { $0.chargeLimit = limit }
    }

    func setProtectionEnabled(_ isEnabled: Bool) {
        update { $0.isEnabled = isEnabled }
    }

    func setRestMode(_ isEnabled: Bool) {
        update { $0.isRestModeEnabled = isEnabled }
    }

    func setRechargeBelow(_ value: Int) {
        update { $0.rechargeBelow = value }
    }

    func setPausesWhenHot(_ isEnabled: Bool) {
        update { $0.pausesWhenHot = isEnabled }
    }

    func setReadySchedule(_ schedule: ReadySchedule) {
        update { $0.readySchedule = schedule }
    }

    func requestTopUp() {
        let now = Date()
        update {
            $0.topUpRequestID = UUID()
            $0.topUpExpiresAt = now.addingTimeInterval(ChargeSettings.topUpValidity)
        }
    }

    func cancelTopUp() {
        update {
            $0.topUpRequestID = nil
            $0.topUpExpiresAt = nil
        }
    }

    func startCalibration(triesForcedDischarge: Bool) {
        let request = CalibrationRequest(id: UUID(), requestedAt: Date(), triesForcedDischarge: triesForcedDischarge)
        update {
            $0.calibrationRequest = request
            // A calibração já passa por 100%; um pedido de carga única não faz mais sentido.
            $0.topUpRequestID = nil
            $0.topUpExpiresAt = nil
        }
    }

    func cancelCalibration() {
        update { $0.calibrationRequest = nil }
    }

    func setCalibrationReminders(_ isEnabled: Bool) {
        calibrationRemindersEnabled = isEnabled
        defaults.set(isEnabled, forKey: DefaultsKey.calibrationReminders)
    }

    func setLaunchesAtLogin(_ isEnabled: Bool) {
        do {
            if isEnabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            errorMessage = "Não foi possível mudar a abertura automática: \(error.localizedDescription)"
        }
        launchesAtLogin = SMAppService.mainApp.status == .enabled
    }

    func installService() {
        runServiceAction {
            try ServiceInstaller.install()
            self.installedAt = Date()
            self.serviceMessage = "Serviço instalado e atualizado."
            // Se o instalador trouxe configurações de uma versão antiga, elas valem.
            // Senão, primeira gravação, já com a pasta criada pelo instalador.
            if let migrated = try? self.store.loadSettings() {
                self.settings = migrated
            } else {
                try self.store.saveSettings(self.settings)
            }
        }
    }

    func uninstallService() {
        runServiceAction {
            try ServiceInstaller.uninstall()
            self.installedAt = nil
        }
    }

    func openBatterySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.battery") else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Internos

    private func update(_ change: (inout ChargeSettings) -> Void) {
        var next = settings
        change(&next)
        next = next.sanitized
        guard next != settings else { return }
        settings = next
        do {
            try store.saveSettings(next)
            errorMessage = nil
        } catch {
            errorMessage = "Não foi possível salvar a configuração. Verifique se a proteção está ativa."
        }
    }

    private func runServiceAction(_ action: @escaping @MainActor () throws -> Void) {
        isWorking = true
        errorMessage = nil
        serviceMessage = nil
        // Deixa a interface atualizar antes de abrir a janela de senha.
        Task { @MainActor in
            defer {
                isWorking = false
                refresh()
            }
            do {
                try action()
            } catch ServiceInstallerError.cancelledByUser {
                return
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
