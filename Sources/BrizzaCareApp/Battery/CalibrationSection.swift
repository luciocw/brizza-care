import ChargeCapCore
import SwiftUI

/// Cartão da calibração na tela Bateria: convite, andamento e resultado da última.
struct CalibrationSection: View {
    @EnvironmentObject private var model: BatteryModel

    var body: some View {
        Card(tint: Theme.skyTint) {
            HStack(spacing: 12) {
                IconTile(systemName: "speedometer")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Calibrar bateria").font(.system(size: 16, weight: .bold))
                    Text(StatusPresenter.lastCalibrationText(model.lastCalibrationFinishedAt))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                }
            }

            if let request = model.activeCalibration {
                CalibrationProgressView(request: request)
            } else {
                CalibrationStartView()
            }
        }
    }
}

/// Explicação, resultado anterior e o botão de começar.
private struct CalibrationStartView: View {
    @EnvironmentObject private var model: BatteryModel
    @State private var triesForcedDischarge = true
    @State private var confirming = false

    var body: some View {
        if let result = StatusPresenter.calibrationResultText(model.lastCalibration) {
            Text(result)
                .font(.system(size: 13, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
        }

        Text("Acerta o percentual mostrado, quando ele cai de repente ou o Mac desliga antes do 0%. Não recupera a bateria, e cada calibração gasta cerca de um ciclo: faça só quando precisar.")
            .font(.system(size: 12))
            .foregroundStyle(Theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)

        Toggle("Tentar descer sem tirar o cabo (experimental)", isOn: $triesForcedDischarge)
            .disabled(!model.settings.isEnabled)

        HStack(spacing: 12) {
            Button("Começar calibração") { confirming = true }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(!model.settings.isEnabled)
            if let battery = model.battery {
                Text(StatusPresenter.durationText(
                    CalibrationEstimate.remaining(phase: .draining, battery: battery, now: Date())
                ))
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
            }
        }
        .confirmationDialog("Começar a calibração agora?", isPresented: $confirming) {
            Button("Começar") { model.startCalibration(triesForcedDischarge: triesForcedDischarge) }
        } message: {
            Text("A bateria desce até \(CalibrationRules.lowPoint)%, carrega até 100% e fica 1 hora na tomada. Dá para usar o Mac e cancelar quando quiser.")
        }

        if !model.settings.isEnabled {
            Text("Retome a proteção para calibrar.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.warning)
        }

        Toggle("Lembrar a cada 3 meses", isOn: Binding(
            get: { model.calibrationRemindersEnabled },
            set: { model.setCalibrationReminders($0) }
        ))
    }
}

/// Etapas, tempo que falta e o botão de cancelar.
private struct CalibrationProgressView: View {
    @EnvironmentObject private var model: BatteryModel
    let request: CalibrationRequest

    private let steps: [(phase: CalibrationPhase, title: String)] = [
        (.draining, "Descer até \(CalibrationRules.lowPoint)%"),
        (.charging, "Carregar até 100%"),
        (.holding, "Manter 1 hora na tomada"),
    ]

    var body: some View {
        let current = model.calibrationPhase ?? .draining
        let currentIndex = steps.firstIndex { $0.phase == current } ?? 0

        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(spacing: 8) {
                    Image(systemName: icon(for: index, current: currentIndex))
                        .foregroundStyle(index <= currentIndex ? Theme.link : Theme.secondaryText)
                        .frame(width: 16)
                        .accessibilityHidden(true)
                    Text(step.title)
                        .font(.system(size: 13, weight: index == currentIndex ? .bold : .regular))
                        .foregroundStyle(index <= currentIndex ? Theme.ink : Theme.secondaryText)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(step.title)
                .accessibilityValue(index < currentIndex ? "Concluída" : (index == currentIndex ? "Em andamento" : "Pendente"))
            }
        }

        ForEach(notes(current: current), id: \.self) { note in
            Text(note)
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }

        Button("Cancelar calibração") { model.cancelCalibration() }
            .buttonStyle(SecondaryButtonStyle())
    }

    private func icon(for index: Int, current: Int) -> String {
        if index < current { return "checkmark.circle.fill" }
        if index == current { return "circle.inset.filled" }
        return "circle"
    }

    private func notes(current: CalibrationPhase) -> [String] {
        guard model.settings.isEnabled else {
            return ["Parada enquanto a proteção estiver pausada. Retome a proteção para continuar."]
        }
        var notes: [String] = []
        switch model.status?.mode {
        case .calibrationWaitingForUnplug:
            notes.append("Tire o cabo para a bateria descer.")
        case .pausedForHeat:
            notes.append("Esperando a bateria esfriar para continuar.")
        case .calibrationNeedsPower:
            notes.append("Ligue na tomada para continuar.")
        default:
            if let battery = model.battery {
                let remaining = CalibrationEstimate.remaining(
                    phase: current,
                    battery: battery,
                    holdStartedAt: model.status?.calibration?.holdStartedAt,
                    now: Date()
                )
                notes.append("Falta: \(StatusPresenter.durationText(remaining)).")
            }
        }
        if current == .draining, request.triesForcedDischarge {
            switch model.status?.forcedDischargeSupport {
            case .works:
                notes.append("Descendo sem tirar o cabo.")
            case .unsupported:
                notes.append("Este Mac não aceita descarregar com o cabo ligado.")
            case .unknown, .none:
                notes.append("Testando se este Mac descarrega com o cabo ligado. Se não der certo em 2 minutos, o app pede para tirar o cabo.")
            }
        }
        return notes
    }
}
