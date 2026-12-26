import AppKit
import BrizzaCore
import SwiftUI

/// Os 5 apps que mais usam processador e os 5 que mais usam memória.
struct AppUsageSection: View {
    @StateObject private var model = AppUsageModel()

    var body: some View {
        Card(tint: Theme.surface) {
            CardTitle(symbol: "square.stack.3d.up", title: "Apps que mais gastam")
            if let apps = model.apps {
                HStack(alignment: .top, spacing: 32) {
                    AppUsageList(
                        title: "Processador",
                        apps: AppUsageCalculator.topByCPU(apps),
                        value: { "\(Int($0.cpuPercent.rounded()))%" }
                    )
                    AppUsageList(
                        title: "Memória",
                        apps: AppUsageCalculator.topByMemory(apps),
                        value: { Formatting.bytes(Int64($0.memoryBytes)) }
                    )
                }
                Text("Conta os processos do seu usuário; os do sistema ficam de fora. No processador, 100% é um núcleo inteiro, então um app pode passar disso.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Medindo…").font(.system(size: 13)).foregroundStyle(Theme.secondaryText)
            }
        }
        .task { await model.watch() }
    }
}

private struct AppUsageList: View {
    let title: String
    let apps: [AppUsage]
    let value: (AppUsage) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.secondaryText)
            if apps.isEmpty {
                Text("Nada pesando agora.").font(.system(size: 13))
            }
            ForEach(apps) { app in
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.id))
                        .resizable()
                        .frame(width: 18, height: 18)
                        .accessibilityHidden(true)
                    Text(app.name).lineLimit(1).truncationMode(.middle).help(app.name)
                    Spacer(minLength: 8)
                    Text(value(app)).monospacedDigit().fontWeight(.semibold)
                }
                .font(.system(size: 13))
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
