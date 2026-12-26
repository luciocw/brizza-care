import ChargeCapCore
import Foundation
import IOKit
import IOKit.pwr_mgt

/// Desfaz a pausa por calor antes de o Mac dormir ou o serviço parar.
///
/// Sem isto, o teto baixo ficaria gravado na SMC: a bateria esfriaria com o Mac dormindo,
/// mas não voltaria a carregar até ele acordar.
final class HeatPauseGuard: @unchecked Sendable {
    /// `iokit_common_msg(...)`: macros do C que o Swift não importa.
    private enum PowerMessage {
        static let canSleep: UInt32 = 0xE000_0270
        static let willSleep: UInt32 = 0xE000_0280
        static let hasPoweredOn: UInt32 = 0xE000_0300
    }

    private let lock = NSLock()
    private let smc: SMCClient
    private let kind: ChargeControlKind
    /// Teto a devolver. Nil quando não há pausa por calor.
    private var ceilingToRestore: Int?
    private var isSuspended = false

    private var rootPort: io_connect_t = 0
    private var notifyPort: IONotificationPortRef?
    private var notifier: io_object_t = 0

    init(smc: SMCClient, kind: ChargeControlKind) {
        self.smc = smc
        self.kind = kind
    }

    /// Roda um ciclo sem deixar o repouso acontecer no meio. O ciclo recebe se pode pausar
    /// por calor e devolve o teto a restaurar, se pausou.
    func runTick(_ tick: (_ canPause: Bool) -> Int?) {
        lock.lock()
        defer { lock.unlock() }
        ceilingToRestore = tick(!isSuspended)
    }

    /// Volta ao teto de antes da pausa e impede novas pausas até o Mac acordar.
    func suspend() {
        lock.lock()
        defer { lock.unlock() }
        isSuspended = true
        guard let ceiling = ceilingToRestore else { return }
        ceilingToRestore = nil
        do {
            switch kind {
            case .intelChargeLimit: try smc.writeChargeLimit(ceiling)
            case .appleSiliconInhibit: try smc.writeChargeInhibit(false)
            case .unsupported: return
            }
            logMessage("Pausa por calor desfeita antes de dormir ou parar")
        } catch {
            logMessage("Falha ao desfazer a pausa por calor: \(error)")
        }
    }

    private func resume() {
        lock.lock()
        defer { lock.unlock() }
        isSuspended = false
    }

    /// Passa a acompanhar o repouso do Mac. O objeto precisa viver enquanto o serviço rodar.
    func startWatchingSleep() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        rootPort = IORegisterForSystemPower(context, &notifyPort, { context, _, message, argument in
            guard let context else { return }
            Unmanaged<HeatPauseGuard>.fromOpaque(context).takeUnretainedValue()
                .handle(message: message, argument: argument)
        }, &notifier)
        guard rootPort != 0, let notifyPort else {
            logMessage("Não foi possível acompanhar o repouso do Mac")
            // Sem saber quando o Mac dorme, é mais seguro não pausar.
            suspend()
            return
        }
        IONotificationPortSetDispatchQueue(notifyPort, DispatchQueue(label: "brizza-helper.power"))
    }

    private func handle(message: UInt32, argument: UnsafeMutableRawPointer?) {
        switch message {
        case PowerMessage.canSleep:
            IOAllowPowerChange(rootPort, Int(bitPattern: argument))
        case PowerMessage.willSleep:
            suspend()
            IOAllowPowerChange(rootPort, Int(bitPattern: argument))
        case PowerMessage.hasPoweredOn:
            resume()
        default:
            break
        }
    }
}
