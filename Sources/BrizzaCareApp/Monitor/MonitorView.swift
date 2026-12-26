import BrizzaCore
import SwiftUI

struct MonitorView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        MonitorContent(model: state.monitor, battery: state.battery, hasBattery: state.hasBattery)
            .onAppear { state.monitor.start() }
            .onDisappear { state.monitor.stop() }
    }
}

private struct MonitorContent: View {
    @ObservedObject var model: MonitorModel
    @ObservedObject var battery: BatteryModel
    let hasBattery: Bool

    var body: some View {
        let snapshot = model.snapshot
        VStack(alignment: .leading, spacing: 20) {
            PageHeader(title: "Monitor", subtitle: "Como o Mac está agora. Atualiza a cada 2 segundos.")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 16) {
                Card(tint: Theme.aquaTint) {
                    CardTitle(symbol: "cpu", title: "Processador")
                    Text(Formatting.percent(snapshot.cpuUsage)).font(.system(size: 34, weight: .heavy)).monospacedDigit()
                    Sparkline(values: model.cpuHistory.values).frame(height: 44)
                    Text(cpuHint(snapshot.cpuUsage)).font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                }
                Card(tint: Theme.sunTint) {
                    CardTitle(symbol: "memorychip", title: "Memória", color: Theme.sun)
                    Text("\(Formatting.bytes(Int64(snapshot.memory.used))) de \(Formatting.bytes(Int64(snapshot.memory.total)))")
                        .font(.system(size: 28, weight: .heavy))
                        .monospacedDigit()
                    Sparkline(values: model.memoryHistory.values, color: Theme.inkFixed).frame(height: 44)
                    Text(memoryHint(snapshot.memory.usedFraction)).font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                }
                Card(tint: Theme.coralTint) {
                    CardTitle(symbol: "internaldrive", title: "Disco", color: Theme.coral)
                    Text("\(Formatting.bytes(snapshot.diskAvailable)) livres")
                        .font(.system(size: 28, weight: .heavy))
                    GrowingBar(fraction: snapshot.diskUsedFraction)
                    Text("de \(Formatting.bytes(snapshot.diskTotal)) no total").font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                }
                Card(tint: Theme.skyTint) {
                    CardTitle(symbol: "thermometer.medium", title: "Temperatura", color: Theme.aqua)
                    Text(snapshot.cpuTemperature.map { "\(Int($0.rounded())) °C" } ?? "—")
                        .font(.system(size: 34, weight: .heavy))
                    if let fan = snapshot.fanRPM, fan > 0 {
                        Text("Ventoinha a \(Int(fan)) rpm").font(.system(size: 13))
                    }
                    Text(temperatureHint(snapshot.cpuTemperature)).font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                }
            }
            Card(tint: Theme.surface) {
                CardTitle(symbol: "network", title: "Rede")
                HStack(spacing: 40) {
                    Label("\(Formatting.bytes(Int64(snapshot.networkDownPerSecond)))/s", systemImage: "arrow.down")
                    Label("\(Formatting.bytes(Int64(snapshot.networkUpPerSecond)))/s", systemImage: "arrow.up")
                }
                .font(.system(size: 18, weight: .bold))
                .monospacedDigit()
            }
            AppUsageSection()
            DetailsDisclosure {
                VStack(alignment: .leading, spacing: 6) {
                    detail("Memória de apps", Formatting.bytes(Int64(snapshot.memory.app)))
                    detail("Memória fixa (sistema)", Formatting.bytes(Int64(snapshot.memory.wired)))
                    detail("Memória comprimida", Formatting.bytes(Int64(snapshot.memory.compressed)))
                    detail("Processador", SystemInfo.chipDescription)
                    if hasBattery, let battery = battery.battery {
                        detail("Ciclos da bateria", battery.cycleCount.map(String.init) ?? "—")
                        detail("Temperatura da bateria", battery.temperatureCelsius.map { "\(Int($0)) °C" } ?? "—")
                    }
                }
                .font(.system(size: 12))
            }
        }
    }

    private func detail(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Theme.secondaryText)
            Spacer()
            Text(value).monospacedDigit()
        }
    }

    private func cpuHint(_ usage: Double) -> String {
        switch usage {
        case ..<0.5: return "Tranquilo."
        case ..<0.85: return "Trabalhando bastante."
        default: return "No limite. Veja abaixo qual app está pesando."
        }
    }

    private func memoryHint(_ fraction: Double) -> String {
        fraction > 0.92 ? "Quase cheia. Fechar apps que você não está usando ajuda." : "Folgada. O macOS usa a memória livre como reserva."
    }

    private func temperatureHint(_ value: Double?) -> String {
        guard let value else { return "Este Mac não informa a temperatura por aqui." }
        switch value {
        case ..<70: return "Temperatura normal."
        case ..<90: return "Quente, normal sob uso pesado."
        default: return "Muito quente. Deixe as saídas de ar livres."
        }
    }
}

/// Mini gráfico de linha que se desenha ao aparecer.
struct Sparkline: View {
    let values: [Double]
    var color: Color = Theme.inkFixed

    var body: some View {
        GeometryReader { proxy in
            Path { path in
                guard values.count > 1 else { return }
                let step = proxy.size.width / CGFloat(values.count - 1)
                for (index, value) in values.enumerated() {
                    let point = CGPoint(
                        x: CGFloat(index) * step,
                        y: proxy.size.height * (1 - CGFloat(min(max(value, 0), 1)))
                    )
                    if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            .animation(.easeOut(duration: 0.4), value: values)
        }
        .accessibilityHidden(true)
    }
}
