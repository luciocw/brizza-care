import ChargeCapCore
import SwiftUI

/// "Pronto em horário marcado", em Mais opções.
struct ReadyScheduleControls: View {
    @EnvironmentObject private var model: BatteryModel

    private var schedule: ReadySchedule { model.settings.readySchedule }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Pronto em horário marcado", isOn: Binding(
                get: { schedule.isEnabled },
                set: { isEnabled in change { $0.isEnabled = isEnabled } }
            ))
            Text("Completa até 100% a tempo do horário e depois volta ao limite. O Mac precisa estar na tomada e acordado.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if schedule.isEnabled {
                DatePicker("Pronto às", selection: time, displayedComponents: .hourAndMinute)
                HStack(spacing: 6) {
                    ForEach(StatusPresenter.weekdays, id: \.number) { day in
                        DayButton(day: day, isSelected: schedule.weekdays.contains(day.number)) {
                            change { $0.weekdays.formSymmetricDifference([day.number]) }
                        }
                    }
                }
                if schedule.weekdays.isEmpty {
                    Text("Escolha pelo menos um dia.")
                        .font(.caption)
                        .foregroundStyle(Theme.warning)
                }
            }
        }
        .disabled(!model.settings.isEnabled || model.settings.chargeLimit == 100)
    }

    private var time: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(bySettingHour: schedule.hour, minute: schedule.minute, second: 0, of: Date()) ?? Date()
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                guard let hour = parts.hour, let minute = parts.minute else { return }
                change {
                    $0.hour = hour
                    $0.minute = minute
                }
            }
        )
    }

    private func change(_ edit: (inout ReadySchedule) -> Void) {
        var next = schedule
        edit(&next)
        model.setReadySchedule(next)
    }
}

private struct DayButton: View {
    let day: (number: Int, short: String, name: String)
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(day.short)
                .font(.caption.weight(isSelected ? .bold : .regular))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isSelected ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 1.5)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
