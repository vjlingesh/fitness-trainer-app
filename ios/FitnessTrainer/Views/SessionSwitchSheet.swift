import SwiftUI

/// Pick which of the phase's sessions to run today, over the rotation's own answer.
///
/// Lists the movable sessions only — a booked class is at a clock time in a room and is not
/// something to switch *to*. The choice lasts for the day it was made (`SessionChoice`), so it
/// never leaks into tomorrow. "Back to suggested" clears it and hands the day back to the
/// rotation.
struct SessionSwitchSheet: View {
    let date: Date
    /// The title the screen is showing right now, whoever chose it.
    let current: String?
    /// Movable session titles already done this week.
    let completed: Set<String>

    @EnvironmentObject private var plan: PlanStore
    @Environment(\.dismiss) private var dismiss

    @AppStorage(SessionChoice.key) private var stored = ""

    private var options: [Rotation.Candidate] {
        Rotation.movable(in: plan.phase(on: date))
    }

    private var hasChoice: Bool {
        SessionChoice.active(stored: stored, today: date) != nil
    }

    var body: some View {
        Screen(title: "Switch session", subtitle: date.formatted(.dateTime.weekday(.wide).day().month(.wide))) {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                RuledHeader(title: "This week's sessions")
                VStack(spacing: 0) {
                    ForEach(Array(options.enumerated()), id: \.element.slot.id) { index, option in
                        if index > 0 { RowRule(inset: 0) }
                        Button { choose(option.slot.title) } label: { row(option) }
                            .buttonStyle(.plain)
                    }
                }
                if hasChoice {
                    InstrumentButton(
                        title: "Back to suggested",
                        systemImage: "arrow.uturn.backward",
                        filled: false
                    ) {
                        stored = ""
                        dismiss()
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private func row(_ option: Rotation.Candidate) -> some View {
        let isCurrent = option.slot.title == current
        return HStack(alignment: .firstTextBaseline, spacing: Theme.Space.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(option.slot.title)
                    .font(Theme.text(.callout, weight: isCurrent ? .semibold : .medium))
                    .foregroundStyle(Theme.ink)
                Text(status(option))
                    .font(Theme.text(.caption))
                    .foregroundStyle(Theme.inkFaint)
            }
            Spacer(minLength: Theme.Space.sm)
            if isCurrent {
                Image(systemName: "checkmark")
                    .font(Theme.text(.caption, weight: .bold))
                    .foregroundStyle(Theme.ink)
                    .accessibilityLabel("Showing now")
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, Theme.Space.sm)
        .contentShape(Rectangle())
    }

    private func status(_ option: Rotation.Candidate) -> String {
        var parts = [PlanDates.dayKey(date) == option.dayKey ? "\(option.dayKey) · today's plan" : option.dayKey]
        if completed.contains(option.slot.title) { parts.append("done this week") }
        return parts.joined(separator: " · ")
    }

    private func choose(_ title: String) {
        stored = SessionChoice.encode(title, on: date)
        dismiss()
    }
}
