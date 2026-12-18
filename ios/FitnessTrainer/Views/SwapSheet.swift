import SwiftData
import SwiftUI

/// Record what was actually done: a class instead of the planned one, or a session on top
/// of the plan.
///
/// Both write the same thing — a `SessionLog` the user authored rather than one the plan
/// seeded. There is no separate model for off-plan work, because a second producer is what
/// makes a screen read one and miss the other. The only difference between a swap and a
/// bonus is whether a planned slot is being replaced.
///
/// Muscles come from `classes.yaml` rather than being picked here. A typo'd muscle name
/// lands the exposure nowhere, and the catalog is what the body map is keyed on.
struct SwapSheet: View {
    /// The planned slot being replaced, or nil when this session is simply extra.
    var replacing: Slot?
    var date: Date

    @EnvironmentObject private var plan: PlanStore
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    /// The day's own planned slots, by title. A class that's already on today's template
    /// can't be offered here — logging it would collide with its own planned row, since
    /// `LogStore.session` keys a `SessionLog` by (date, title) alone.
    private var plannedTitles: Set<String> {
        Set(plan.slots(on: date).map(\.title))
    }

    private var offered: [StudioClass] {
        let rooms = plan.phase(on: date).rooms
        return plan.plan.classes.filter {
            rooms.contains($0.room) && $0.name != replacing?.title && !plannedTitles.contains($0.name)
        }
    }

    var body: some View {
        Screen(title: replacing == nil ? "Log a session" : "Did something else", subtitle: subtitle) {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                RuledHeader(title: "Classes")
                if offered.isEmpty {
                    Text("Nothing else to offer — every class today is already on the plan.")
                        .font(Theme.text(.callout))
                        .foregroundStyle(Theme.inkFaint)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(offered.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 { RowRule(inset: 0) }
                            Button { record(entry) } label: { row(entry) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private var subtitle: String {
        guard let replacing else { return date.formatted(.dateTime.day().month(.wide)) }
        return "instead of \(replacing.title)"
    }

    private func row(_ entry: StudioClass) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(Theme.text(.callout, weight: .medium))
                    .foregroundStyle(Theme.ink)
                Text(entry.room)
                    .font(Theme.text(.caption))
                    .foregroundStyle(Theme.inkFaint)
            }
            Spacer(minLength: Theme.Space.sm)
            Text(entry.muscles.count == 1 ? "1 group" : "\(entry.muscles.count) groups")
                .font(Theme.figure(11))
                .foregroundStyle(Theme.inkFaint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Theme.Space.sm)
    }

    /// Write the session, mark it done, and stand the planned slot down if this replaces one.
    private func record(_ entry: StudioClass) {
        guard entry.name != replacing?.title else { return }
        guard let log = LogStore.session(
            for: date,
            title: entry.name,
            kind: entry.kind,
            muscles: entry.muscles,
            reason: replacing.map { "instead of \($0.title)" } ?? "extra",
            wasSwapped: replacing != nil,
            in: context
        ) else { return }
        log.done = true

        // The planned slot didn't happen. Its own row reads as skipped rather than pending,
        // and it credits nothing, because `done` stays false. `wasSwapped` is set here too —
        // not just on the replacement — so the Week view can tell a deliberate swap apart
        // from a plain miss rather than reading the false deficit that `done == false` alone
        // would otherwise assert.
        //
        // Known limitation: swapping the same planned slot again later the same day
        // (Flow Yoga -> Burn, then Flow Yoga -> Pilates) leaves Burn's row with its
        // original "instead of Flow Yoga" reason, now stale — Flow Yoga's row points at
        // Pilates instead. Harmless for done-ness (both still count as training), but a
        // detail view that ever surfaces a replacement's own reason would show a lie.
        if let replacing,
           let planned = LogStore.session(
               for: date, title: replacing.title, kind: replacing.kind,
               muscles: replacing.muscles, in: context
           ) {
            planned.done = false
            planned.wasSwapped = true
            planned.reason = "swapped for \(entry.name)"
        }

        try? context.save()
        dismiss()
    }
}
