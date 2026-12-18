import Foundation
import SwiftData

/// Fills the store with a plausible half-week so screens can be reviewed with real-looking
/// data instead of empty states. Only runs when `SCREENSHOT_SEED=1` is set in the launch
/// environment, which never happens on a device.
@MainActor
enum ScreenshotSeed {

    static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["SCREENSHOT_SEED"] == "1"
    }

    static func populate(_ context: ModelContext, plan: Plan) {
        guard isEnabled else { return }
        guard ((try? context.fetch(FetchDescriptor<SessionLog>())) ?? []).isEmpty else { return }

        let calendar = Calendar.current
        let weekStart = PlanDates.weekStart()
        let phase = plan.phases.first { $0.startsOn <= PlanDates.isoDay.string(from: .now) } ?? plan.phases[0]
        let byID = plan.exercisesByID

        // Monday and Tuesday done, Wednesday (today) part-logged.
        for offset in 0...1 {
            guard let date = calendar.date(byAdding: .day, value: offset, to: weekStart),
                  let day = phase.day(PlanDates.dayKey(date)),
                  let slot = day.slots.first(where: { $0.creditsExposure })
            else { continue }

            let session = SessionLog(
                date: date.addingTimeInterval(9 * 3600),
                slotTitle: slot.title,
                kind: slot.kind,
                muscles: slot.muscles,
                done: true
            )
            context.insert(session)

            for (index, id) in slot.exerciseIds.prefix(4).enumerated() {
                guard let exercise = byID[id] else { continue }
                for set in 1...3 {
                    context.insert(SetLog(
                        sessionID: session.id,
                        exerciseID: exercise.id,
                        exerciseName: exercise.name,
                        setIndex: set,
                        weight: Double(65 + index * 20),
                        reps: 10 - set,
                        date: date.addingTimeInterval(9 * 3600)
                    ))
                }
            }

            if offset == 0 {
                context.insert(ExerciseNote(
                    sessionID: session.id,
                    exerciseID: slot.exerciseIds.first ?? "rdl",
                    text: "Left hamstring tight on the last set — dropped 10 lb and it was fine.",
                    date: date
                ))
            }
        }

        // A few of today's ticks.
        for supplement in plan.supplements.filter({ $0.daySlot == "morning" }).prefix(3) {
            context.insert(SupplementTick(supplementID: supplement.id))
        }
        if let breakfast = plan.nutrition.week[PlanDates.dayKey(.now)]?.first {
            context.insert(MealTick(mealID: breakfast.id))
        }

        // Last night, so the timeline has a real wake anchor to hang off.
        let today = calendar.startOfDay(for: .now)
        context.insert(SleepLog(
            dayKey: PlanDates.isoDay.string(from: today),
            sleepAt: today.addingTimeInterval(-1.5 * 3600),      // 22:30 yesterday
            wakeAt: today.addingTimeInterval(6.6 * 3600)         // 06:36
        ))

        try? context.save()
    }
}
