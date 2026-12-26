import ChargeCapCore
import Charts
import SwiftUI

/// Como a capacidade da bateria mudou com o tempo.
struct HealthHistorySection: View {
    @EnvironmentObject private var model: BatteryModel

    var body: some View {
        let history = model.healthHistory
        Card(tint: Theme.surface) {
            HStack(spacing: 12) {
                IconTile(systemName: "chart.xyaxis.line")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Capacidade ao longo do tempo").font(.system(size: 16, weight: .bold))
                    Text(StatusPresenter.healthHistoryText(history))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if history.records.count > 1 {
                HealthChart(records: history.records)
                DetailsDisclosure { HealthTable(records: history.monthly()) }
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.surfaceBorder))
    }
}

private struct HealthChart: View {
    let records: [HealthRecord]
    @State private var selected: HealthRecord?

    /// Folga em volta dos dados, para uma variação de 1% não parecer uma queda.
    private var range: ClosedRange<Int> {
        let values = records.map(\.healthPercent)
        return max(0, (values.min() ?? 0) - 5)...((values.max() ?? 100) + 5)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // A linha existe sempre, para o gráfico não pular ao passar o mouse.
            Text((selected ?? records.last).map(StatusPresenter.healthRecordText) ?? "")
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()

            Chart {
                ForEach(records) { record in
                    LineMark(x: .value("Dia", record.date), y: .value("Capacidade", record.healthPercent))
                        .foregroundStyle(Theme.link)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                if let selected {
                    RuleMark(x: .value("Dia", selected.date))
                        .foregroundStyle(Theme.secondaryText.opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                }
                if let marked = selected ?? records.last {
                    PointMark(x: .value("Dia", marked.date), y: .value("Capacidade", marked.healthPercent))
                        .foregroundStyle(Theme.link)
                        .symbolSize(64)
                }
            }
            .chartYScale(domain: range)
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(Theme.surfaceBorder)
                    AxisValueLabel {
                        if let percent = value.as(Int.self) { Text("\(percent)%") }
                    }
                }
            }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                let x = location.x - geometry[proxy.plotAreaFrame].minX
                                selected = proxy.value(atX: x, as: Date.self).flatMap(nearest)
                            case .ended:
                                selected = nil
                            }
                        }
                }
            }
            .frame(height: 170)
            .environment(\.locale, Locale(identifier: "pt_BR"))
            .accessibilityLabel("Gráfico da capacidade da bateria")
        }
    }

    private func nearest(to date: Date) -> HealthRecord? {
        records.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }
}

/// Os mesmos dados em texto: o último registro de cada mês.
private struct HealthTable: View {
    let records: [HealthRecord]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(records) { record in
                Text(StatusPresenter.healthRecordText(record))
                    .font(.system(size: 12))
                    .monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
