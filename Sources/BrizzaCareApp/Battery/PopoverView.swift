import AppKit
import ChargeCapCore
import SwiftUI

/// Controles completos da bateria (o antigo ChargeCap), usados na janela e na barra de menus.
struct BatteryPanel: View {
    @EnvironmentObject private var model: BatteryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch model.serviceState {
            case .notInstalled:
                BatteryActivationView()
            case .starting, .running, .notResponding:
                MainView()
            }

            if let message = model.errorMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(.top, 10)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Primeira vez

private struct BatteryActivationView: View {
    @EnvironmentObject private var model: BatteryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "battery.75")
                .font(.system(size: 28))
                .foregroundStyle(.green)

            Text("Proteja sua bateria")
                .font(.title3.weight(.semibold))

            Text("O Brizza Care para de carregar em 80% para a bateria durar mais. Ele pede a sua senha uma única vez para ativar a proteção.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                model.installService()
            } label: {
                Text(model.isWorking ? "Ativando…" : "Ativar proteção")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.isWorking)

            OptimizedChargingTip()
        }
    }
}

// MARK: - Tela principal

private struct MainView: View {
    @EnvironmentObject private var model: BatteryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StatusHeader()

            if model.serviceState == .notResponding {
                ServiceWarning()
            } else if let daemonError = model.status?.lastError {
                WarningBox(message: daemonError)
            }

            if !model.settings.isEnabled {
                PausedNotice()
            } else if model.activeCalibration != nil {
                Text("O limite de \(model.settings.chargeLimit)% volta a valer quando a calibração terminar.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                LimitPicker()
                TopUpButton()
            }

            Divider()

            BatteryDetails()

            DisclosureGroup("Mais opções") {
                MoreOptionsView()
                    .padding(.top, 8)
            }
            .font(.callout)
        }
    }
}

private struct StatusHeader: View {
    @EnvironmentObject private var model: BatteryModel

    var body: some View {
        let mode = model.status?.mode
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(model.battery.map { "\($0.percent)%" } ?? "—")
                    .font(.system(size: 32, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(mode == nil && model.status?.lastError != nil
                     ? "Indisponível"
                     : StatusPresenter.title(mode: mode, settings: model.settings))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(color(for: StatusPresenter.tone(for: mode)))
            }
            Text(StatusPresenter.subtitle(mode: mode, settings: model.settings, isPluggedIn: model.battery?.isPluggedIn))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func color(for tone: StatusTone) -> Color {
        switch tone {
        case .neutral: return .secondary
        case .charging: return .blue
        case .protected: return .green
        case .boosting: return .orange
        case .attention: return .orange
        }
    }
}

private struct ServiceWarning: View {
    @EnvironmentObject private var model: BatteryModel

    var body: some View {
        WarningBox(message: "A proteção não está respondendo.") {
            Button(model.isWorking ? "Reativando…" : "Reativar") { model.installService() }
                .disabled(model.isWorking)
        }
    }
}

/// Caixa de aviso laranja, com uma ação opcional.
private struct WarningBox<Action: View>: View {
    let message: String
    let action: Action

    init(message: String, @ViewBuilder action: () -> Action) {
        self.message = message
        self.action = action()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 6) {
                Text(message)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                action
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
    }
}

extension WarningBox where Action == EmptyView {
    init(message: String) {
        self.init(message: message) { EmptyView() }
    }
}

/// Com a proteção pausada, o caminho de volta fica à vista, e não escondido em "Mais opções".
private struct PausedNotice: View {
    @EnvironmentObject private var model: BatteryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("O Mac vai carregar até 100% enquanto a proteção estiver pausada.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                model.setProtectionEnabled(true)
            } label: {
                Text("Retomar proteção")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }
}

private struct LimitPicker: View {
    @EnvironmentObject private var model: BatteryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Carregar até")
                .font(.footnote)
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                ForEach(ChargeSettings.presetLimits, id: \.self) { limit in
                    PresetButton(limit: limit, isSelected: model.settings.chargeLimit == limit) {
                        model.selectLimit(limit)
                    }
                }
            }

            Text(StatusPresenter.presetHint(for: model.settings.chargeLimit))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct PresetButton: View {
    let limit: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("\(limit)%")
                .font(.callout.weight(isSelected ? .semibold : .regular))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(isSelected ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 1.5)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Carregar até \(limit) por cento")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct TopUpButton: View {
    @EnvironmentObject private var model: BatteryModel

    var body: some View {
        if model.isTopUpActive {
            Button {
                model.cancelTopUp()
            } label: {
                Label("Cancelar carga completa", systemImage: "xmark")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
        } else if model.settings.chargeLimit < 100 {
            Button {
                model.requestTopUp()
            } label: {
                Label("Carregar até 100% agora", systemImage: "bolt")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .help("Carrega até 100% uma vez, por exemplo antes de uma viagem. Depois volta ao seu limite.")
        }
    }
}

private struct BatteryDetails: View {
    @EnvironmentObject private var model: BatteryModel

    var body: some View {
        VStack(spacing: 8) {
            DetailRow(icon: "heart", title: "Saúde da bateria", value: StatusPresenter.healthText(for: model.battery))
            DetailRow(icon: "arrow.triangle.2.circlepath", title: "Ciclos", value: StatusPresenter.cyclesText(for: model.battery))
            DetailRow(
                icon: "thermometer.medium",
                title: "Temperatura",
                value: StatusPresenter.temperatureText(for: model.battery),
                isHighlighted: StatusPresenter.isHot(model.battery)
            )
            if StatusPresenter.isHot(model.battery) {
                Text("Bateria quente. Use o Mac numa superfície rígida e ventilada.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct DetailRow: View {
    let icon: String
    let title: String
    let value: String
    var isHighlighted = false

    var body: some View {
        HStack {
            Label(title, systemImage: icon)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .monospacedDigit()
                .foregroundStyle(isHighlighted ? Color.orange : Color.primary)
        }
        .font(.callout)
    }
}

// MARK: - Mais opções

private struct MoreOptionsView: View {
    @EnvironmentObject private var model: BatteryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            customLimit

            restMode

            heatPause

            ReadyScheduleControls()

            Divider()

            Toggle("Proteção ativa", isOn: Binding(
                get: { model.settings.isEnabled },
                set: { model.setProtectionEnabled($0) }
            ))

            Toggle("Abrir ao iniciar o Mac", isOn: Binding(
                get: { model.launchesAtLogin },
                set: { model.setLaunchesAtLogin($0) }
            ))

            OptimizedChargingTip()

            Text("Para remover o serviço do Brizza Care, use Ajustes.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }

    private var customLimit: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Limite personalizado")
                Spacer()
                Text("\(model.settings.chargeLimit)%").monospacedDigit()
            }
            Slider(
                value: Binding(
                    get: { Double(model.settings.chargeLimit) },
                    set: { model.selectLimit(Int($0.rounded())) }
                ),
                in: Double(ChargeSettings.limitRange.lowerBound)...Double(ChargeSettings.limitRange.upperBound),
                step: 5
            )
        }
        .disabled(!model.settings.isEnabled)
    }

    private var heatPause: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Pausar a carga se a bateria esquentar", isOn: Binding(
                get: { model.settings.pausesWhenHot },
                set: { model.setPausesWhenHot($0) }
            ))
            Text("Para em \(Int(HeatPausePolicy.pauseAt)) °C e volta abaixo de \(Int(HeatPausePolicy.resumeBelow)) °C. Com menos de \(HeatPausePolicy.minimumPercent)% de carga, carrega mesmo quente.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .disabled(!model.settings.isEnabled)
    }

    private var restMode: some View {
        let limit = model.settings.chargeLimit
        let highestRecharge = limit - ChargeSettings.minimumRestGap
        return VStack(alignment: .leading, spacing: 4) {
            Toggle("Modo repouso", isOn: Binding(
                get: { model.settings.isRestModeEnabled },
                set: { model.setRestMode($0) }
            ))
            Text("Depois de chegar ao limite, só volta a carregar quando cair abaixo do valor escolhido. Evita pequenas recargas seguidas.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if model.settings.isRestModeEnabled && limit < 100 {
                Stepper(
                    "Recarregar abaixo de \(model.settings.rechargeBelow)%",
                    value: Binding(
                        get: { model.settings.rechargeBelow },
                        set: { model.setRechargeBelow($0) }
                    ),
                    in: ChargeSettings.lowestRecharge...max(ChargeSettings.lowestRecharge, highestRecharge),
                    step: 5
                )
            }
        }
        .disabled(!model.settings.isEnabled || limit == 100)
    }
}

/// O "Carregamento otimizado" do macOS pode brigar com o limite. Mostra como desligar.
private struct OptimizedChargingTip: View {
    @EnvironmentObject private var model: BatteryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Dica: desligue o \"Carregamento otimizado\" em Ajustes > Bateria > Saúde da Bateria para não ter conflito.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Abrir ajustes de bateria") { model.openBatterySettings() }
                .buttonStyle(.link)
                .font(.caption)
        }
    }
}
