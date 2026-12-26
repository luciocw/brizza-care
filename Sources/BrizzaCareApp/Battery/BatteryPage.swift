import ChargeCapCore
import BrizzaCore
import SwiftUI

/// Tela Bateria: o antigo ChargeCap dentro do app.
struct BatteryPage: View {
    @EnvironmentObject private var model: BatteryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            hero
            HStack(alignment: .top, spacing: 16) {
                Card(tint: Theme.aquaTint) {
                    Text("Capacidade máxima").font(.system(size: 13, weight: .semibold))
                    Text(model.battery?.healthPercent.map { "\($0)%" } ?? "—").font(.system(size: 34, weight: .heavy))
                    Text(StatusPresenter.healthText(for: model.battery)).font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                }
                Card(tint: Theme.sunTint) {
                    Text("Ciclos de carga").font(.system(size: 13, weight: .semibold))
                    Text(model.battery?.cycleCount.map(String.init) ?? "—").font(.system(size: 34, weight: .heavy))
                    Text(StatusPresenter.cyclesText(for: model.battery)).font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                }
                Card(tint: Theme.coralTint) {
                    Text("Temperatura").font(.system(size: 13, weight: .semibold))
                    Text(StatusPresenter.temperatureText(for: model.battery)).font(.system(size: 34, weight: .heavy))
                    Text(StatusPresenter.isHot(model.battery) ? "Quente. Evite carregar no colo ou no sol." : "Boa para carregar.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            if model.status?.controlKind == .appleSiliconInhibit {
                Label(
                    "Controle de carga em teste neste Mac (Apple Silicon). Se notar algo estranho, pause a proteção e conte para a gente.",
                    systemImage: "flask"
                )
                .font(.system(size: 12))
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.skyTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            // Em andamento, a calibração vem antes dos controles; parada, vem depois.
            if showsCalibration, model.activeCalibration != nil { CalibrationSection() }
            BatteryPanel()
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.surfaceBorder))
            if model.serviceState != .notInstalled { HealthHistorySection() }
            if showsCalibration, model.activeCalibration == nil { CalibrationSection() }
        }
    }

    /// Só com o serviço instalado e num Mac que aceita controlar a carga.
    private var showsCalibration: Bool {
        model.serviceState != .notInstalled && model.status?.controlKind != .unsupported
    }

    private var hero: some View {
        HStack(spacing: 28) {
            BatteryGlyph(percent: model.battery?.percent, limit: model.settings.isEnabled ? model.settings.chargeLimit : nil)
            VStack(alignment: .leading, spacing: 6) {
                Text(model.battery?.isPluggedIn == true ? "Ligado na tomada" : "Usando a bateria")
                    .font(.system(size: 12, weight: .bold))
                    .textCase(.uppercase)
                    .kerning(0.8)
                    .foregroundStyle(Theme.aqua)
                Text(headline)
                    .font(.system(size: 28, weight: .heavy))
                    .foregroundStyle(.white)
                Text(StatusPresenter.subtitle(mode: model.status?.mode, settings: model.settings, isPluggedIn: model.battery?.isPluggedIn))
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.heroSecondaryText)
            }
            Spacer()
        }
        .padding(28)
        .background(Theme.hero, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var headline: String {
        let percent = model.battery.map { "\($0.percent)%" } ?? "—"
        return "Bateria em \(percent) · \(StatusPresenter.title(mode: model.status?.mode, settings: model.settings))"
    }
}

/// Bateria desenhada com a marca amarela do limite.
struct BatteryGlyph: View {
    let percent: Int?
    let limit: Int?
    @State private var shown = false

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white, lineWidth: 3)
            GeometryReader { proxy in
                let width = (proxy.size.width) * CGFloat(shown ? Double(percent ?? 0) / 100 : 0)
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.aqua)
                    .frame(width: max(0, width))
                if let limit, limit < 100 {
                    Capsule()
                        .fill(Theme.sun)
                        .frame(width: 3, height: proxy.size.height + 20)
                        .offset(x: proxy.size.width * CGFloat(limit) / 100, y: -10)
                }
            }
            .padding(6)
        }
        .frame(width: 150, height: 64)
        .overlay(alignment: .trailing) {
            RoundedRectangle(cornerRadius: 3).fill(Color.white).frame(width: 6, height: 22).offset(x: 10)
        }
        .onAppear { withAnimation(.spring(response: 1.2, dampingFraction: 0.85)) { shown = true } }
        .accessibilityElement()
        .accessibilityLabel(percent.map { "Bateria em \($0)%" } ?? "Bateria")
    }
}
