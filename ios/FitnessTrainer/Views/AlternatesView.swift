import SwiftData
import SwiftUI

/// Something else for this slot.
///
/// A curated list, not a search and not an estimate: every number here was written in the
/// catalog, so this works with no network, no API key and no allowance left — which is
/// exactly when the planned meal is least likely to appeal. Picking one logs it as the meal
/// for that slot, with the catalog's own macros rather than a guess.
struct AlternatesView: View {
    let planned: Meal
    let date: Date
    /// Today's computed targets, passed in from `TodayView` rather than read from the flat
    /// catalog value here: the ordering is against what is left of *today's* target, and a
    /// screen ranking alternates against 2050 kcal while Today shows 1600 would be ordering
    /// by the wrong remainder.
    let targets: Nutrients

    @EnvironmentObject private var plan: PlanStore
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var mealLogs: [MealLog]
    @Query private var mealTicks: [MealTick]
    @Query private var supplementTicks: [SupplementTick]

    var body: some View {
        Screen(title: "Something else", subtitle: planned.slot) {
            Text("Instead of \(planned.name) · \(planned.kcal) kcal, \(planned.nutrients.macros.protein) g protein")
                .font(Theme.text(.detail))
                .foregroundStyle(Theme.inkFaint)
                .fixedSize(horizontal: false, vertical: true)

            let options = MealChoice.forSlot(
                plan.plan.nutrition.alternates,
                slot: planned.slot,
                planned: planned,
                remaining: remaining
            )

            if options.isEmpty {
                Text("Nothing else written down for this slot yet.")
                    .font(Theme.text(.body))
                    .foregroundStyle(Theme.inkMuted)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    RuledHeader(title: "Options", trailing: "\(options.count)")
                    ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                        if index > 0 { RowRule(inset: 0) }
                        Button { pick(option.meal) } label: {
                            row(option)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func row(_ option: MealChoice.Option) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Theme.Space.md) {
                Text(option.meal.name)
                    .font(Theme.text(.rowTitle, weight: .medium))
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: Theme.Space.sm)
                Text("\(option.meal.kcal) kcal · \(option.meal.nutrients.macros.protein)p")
                    .font(Theme.figure(11))
                    .foregroundStyle(Theme.inkFaint)
            }
            // What choosing it costs, and only when that's worth saying.
            if let caption = option.caption {
                Text(caption).font(Theme.text(.caption)).foregroundStyle(Theme.inkFaint)
            }
            if !option.meal.tags.isEmpty {
                Text(option.meal.tags.joined(separator: " · "))
                    .font(Theme.text(.caption))
                    .foregroundStyle(Theme.inkFaint)
            }
            ForEach(option.meal.items, id: \.self) { item in
                Text("· \(item)").font(Theme.text(.detail)).foregroundStyle(Theme.inkFaint)
            }
            if !option.meal.method.isEmpty {
                Text(option.meal.method)
                    .font(Theme.text(.detail))
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .padding(.vertical, Theme.Space.md)
        .contentShape(Rectangle())
    }

    /// What's left of the day's targets — the thing the ordering is actually against.
    ///
    /// Reads the combined intake rather than the logs alone: ticks and logs are two ways of
    /// recording food and any screen reading one is wrong.
    private var remaining: Nutrients {
        let intake = LogStore.dayNutrients(
            logs: mealLogs,
            ticks: mealTicks,
            planned: plan.meals(on: date),
            supplements: plan.plan.supplements,
            supplementTicks: supplementTicks,
            on: date
        )
        return intake.total.remaining(of: targets)
    }

    /// Logged as the meal for this slot, so it replaces the planned one in the day's totals
    /// rather than adding to it. The macros are the catalog's — nothing here was guessed, which
    /// is the difference between this and the estimator.
    private func pick(_ meal: Meal) {
        let existing = LogStore.mealLogs(on: date, in: context)
            .first { $0.slot == planned.slot }
        let row = existing ?? MealLog(dayKey: PlanDates.isoDay.string(from: date), slot: planned.slot)
        if existing == nil { context.insert(row) }

        row.mealID = planned.id
        row.note = meal.name
        row.nutrients = meal.nutrients
        // `manual` rather than `ai`, and no `estimateJSON`: nothing was estimated. The pair of
        // "what the model said" and "what it was corrected to" is meaningless here because
        // there was no model — these numbers came out of the catalog.
        row.source = "manual"
        row.modelID = ""
        row.edited = false
        try? context.save()
        dismiss()
    }
}
