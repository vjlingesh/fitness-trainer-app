import Foundation
import SwiftData

/// Bridges the pure engine to the views: turns logged sessions into the history the engine
/// wants, and asks it the question.
///
/// Takes the logs as an argument rather than fetching them. A view passes its `@Query`
/// results in, so SwiftUI knows the answer depends on them — fetching in here off a
/// computed property would only redraw by luck, when some other query on the same screen
/// happened to invalidate the body.
@MainActor
enum SessionResolver {

    /// Completed training within a window, flattened for the engine.
    static func history(from logs: [SessionLog], since: Date) -> [TrainingRecord] {
        logs
            .filter { $0.countsAsTraining && $0.date >= since }
            .map { TrainingRecord(date: $0.date, muscles: $0.muscles) }
    }

    /// Completed work that put load through a muscle, for the heatmap.
    ///
    /// A sibling of `history` rather than a parameter on it: the two filters answer
    /// different questions and a Bool argument at the call site would say which one only
    /// by luck. Both still take the logs rather than fetching, so a view under `@Query`
    /// redraws when they change.
    /// Carries `intensity`, which `history` doesn't: recovery debt is the one question
    /// where an hour of yin and an hour under the bar are not the same event.
    ///
    /// **Sets win over the session's own muscle list where sets exist.** A session's stored
    /// `muscles` is the *plan's* claim, fixed when the row was created; the sets are what
    /// was actually performed. Skipping the tibialis raises in a lower day should leave the
    /// tibialis cold, and a rest day interrupted with real lifting should light up the ten
    /// groups it worked even though the rest slot names none. Rows that log no sets — every
    /// class, every ticked mobility slot — keep falling back to the stored list, which is
    /// the only thing they have.
    static func loadHistory(
        from logs: [SessionLog],
        sets: [SetLog],
        exercises: [String: Exercise],
        customExercises: [CustomExercise] = [],
        since: Date
    ) -> [TrainingRecord] {
        let resolved = exercises.merging(
            customExercises.map { ($0.id, $0.asExercise) }, uniquingKeysWith: { catalog, _ in catalog }
        )

        var performed: [UUID: Set<String>] = [:]
        for set in sets {
            guard let exercise = resolved[set.exerciseID], !exercise.muscles.isEmpty else { continue }
            performed[set.sessionID, default: []].formUnion(exercise.muscles)
        }

        return logs.compactMap { log in
            guard log.done, log.date >= since else { return nil }
            let logged = performed[log.id] ?? []
            let muscles = logged.isEmpty ? log.muscles : Array(logged)
            // Stands in for `countsAsLoad`, which can't see the sets: a row naming no
            // muscles and logging no sets (massage, meditation, the plunge) is still not
            // load, and the same predicate is what drops a `rest` row that stayed rest.
            guard !muscles.isEmpty else { return nil }
            return TrainingRecord(
                date: log.date,
                muscles: muscles,
                intensity: TrainingRecord.intensity(forKind: log.kind)
            )
        }
    }

    /// Worst pain per exercise out of flattened rows.
    ///
    /// Worst, not latest: a mild row logged an hour after a sharp one must not cancel it —
    /// the joint did not stop having been hurt.
    static func worstPain(
        _ rows: [(exerciseID: String, severity: String, date: Date)]
    ) -> [String: ExerciseAdvisory.PainSignal] {
        var out: [String: ExerciseAdvisory.PainSignal] = [:]
        for row in rows {
            let candidate = ExerciseAdvisory.PainSignal(severity: row.severity, date: row.date)
            guard let existing = out[row.exerciseID] else {
                out[row.exerciseID] = candidate
                continue
            }
            if PainLog.isWorse(candidate.severity, than: existing.severity) {
                out[row.exerciseID] = candidate
            }
        }
        return out
    }

    /// Everything `ExerciseAdvisory` reads, gathered once per screen rather than per exercise.
    ///
    /// `recovery` is `recoveryDebt`'s clamped 0...1 output and deliberately not the body map's
    /// graded value: a `muscle_hot` threshold is authored against the engine's number, which
    /// has meant "fraction of the recovery window still owed" all along.
    static func daySignals(
        on date: Date, plan: PlanStore, logs: [SessionLog], sets: [SetLog],
        pain: [PainLog] = [], states: [ExerciseProgressState] = [],
        customExercises: [CustomExercise] = []
    ) -> ExerciseAdvisory.DaySignals {
        ExerciseAdvisory.DaySignals(
            recovery: recoveryDebt(
                on: date, plan: plan, logs: logs, sets: sets, customExercises: customExercises
            ),
            phaseID: plan.phase(on: date).id,
            pain: worstPain(pain.map { ($0.exerciseID, $0.severity, $0.date) }),
            held: Set(
                states.filter { $0.status == ExerciseProgressState.held }.map(\.exerciseID)
            ),
            // ios has no cycle signal, so `cycle_heavy` stays silent here rather than being
            // read as unmet-and-therefore-firing. Droid populates it from `CycleSymptoms`.
            cycle: nil
        )
    }

    /// Exercise ids with at least one advisory firing today, which is what the engine
    /// discounts. Computed over the whole catalog because the swap pool is.
    static func advisedAgainst(
        on date: Date, plan: PlanStore, signals: ExerciseAdvisory.DaySignals
    ) -> Set<String> {
        Set(
            plan.catalog.values
                .filter { !ExerciseAdvisory.reasons(for: $0, signals: signals, now: date).isEmpty }
                .map(\.id)
        )
    }

    static func session(
        on date: Date, plan: PlanStore, logs: [SessionLog], sets: [SetLog],
        pain: [PainLog] = [], states: [ExerciseProgressState] = [],
        customExercises: [CustomExercise] = [],
        minutes: Int? = nil
    ) -> AdaptiveEngine.Session {
        let signals = daySignals(
            on: date, plan: plan, logs: logs, sets: sets, pain: pain, states: states,
            customExercises: customExercises
        )
        return AdaptiveEngine.session(
            for: date,
            phase: plan.phase(on: date),
            // The narrower map: `swappableCatalog` drops the non-anchor ladder rungs, so a
            // deficit-driven rebuild can't offer three variants of the same movement. This
            // is also what makes a time box ladder-safe for free — the box changes the target
            // count, never the pool, so it cannot cross a rung or reset progression.
            exercises: plan.swappableCatalog,
            history: history(from: logs, since: PlanDates.weekStart(date)),
            // The same clamped debt the advisory conditions read — `daySignals` computed it
            // already, and computing it twice invites the two answers to drift.
            recovery: signals.recovery,
            completed: completedRotationTitles(on: date, plan: plan, logs: logs),
            advisedAgainst: advisedAgainst(on: date, plan: plan, signals: signals),
            timeBudget: minutes,
            protected: plan.plan.metrics.protectedExerciseIds,
            chosen: SessionChoice.active(on: date)
        )
    }

    /// Which of the phase's movable sessions have already been done this week, by title.
    ///
    /// The question is "did I do this session", not "did it credit a training dose", so
    /// this filters on `done` rather than on `countsAsTraining`: a movable slot naming
    /// exercise ids can be `kind: mobility` (the shoulder prehab day), and its log row is
    /// mobility too. Filtering on the training predicate would leave that session forever
    /// pending and the rotation would offer it every day of the week.
    ///
    /// Titles, because that is the only identity a `SessionLog` and a `Slot` share — see
    /// the `LogStore.session` keying note in CLAUDE.md.
    static func completedRotationTitles(
        on date: Date, plan: PlanStore, logs: [SessionLog]
    ) -> Set<String> {
        let phase = plan.phase(on: date)
        let titles = Set(Rotation.movable(in: phase).map(\.slot.title))
        let weekStart = PlanDates.weekStart(date)
        let done = logs.filter { $0.done && $0.date >= weekStart && titles.contains($0.slotTitle) }
        return Set(done.map(\.slotTitle))
    }

    /// The day's slots as they actually stand, with the rotation's answer folded in.
    ///
    /// One seam, so the timeline, the training-day supplement test and the session screen
    /// all describe the same day. A rolled session replaces the day's own movable slot
    /// where there is one, and is appended where there isn't — which is how it reaches
    /// `DayPlanner`, and so the timeline, on a day the template gave no session at all.
    static func effectiveSlots(
        on date: Date, plan: PlanStore, logs: [SessionLog], sets: [SetLog],
        customExercises: [CustomExercise] = []
    ) -> [Slot] {
        let slots = plan.slots(on: date)
        guard let chosen = session(
            on: date, plan: plan, logs: logs, sets: sets, customExercises: customExercises
        ).slot else {
            return slots
        }
        guard !slots.contains(where: { $0.id == chosen.id }) else { return slots }
        guard let index = slots.firstIndex(where: { $0.creditsExposure && $0.isMovable }) else {
            return slots + [chosen]
        }
        var out = slots
        out[index] = chosen
        return out
    }

    /// Whether `date` should be treated as a training day for supplement purposes — which
    /// a rolled session makes true on a day the template calls light. The pre- and
    /// post-workout doses hang off a session existing, not off the weekday.
    static func isTrainingDay(
        on date: Date, plan: PlanStore, logs: [SessionLog], sets: [SetLog],
        customExercises: [CustomExercise] = []
    ) -> Bool {
        effectiveSlots(on: date, plan: plan, logs: logs, sets: sets, customExercises: customExercises)
            .contains { $0.creditsExposure }
    }

    /// How far back a rotation answer has to see: this week (for what's been completed) and
    /// the longest recovery window (for the heat that picks between what hasn't).
    static func rotationWindowStart(before date: Date, plan: PlanStore) -> Date {
        min(PlanDates.weekStart(date), recoveryWindowStart(before: date, plan: plan))
    }

    /// An `effectiveSlots` answer for any date, for the callers that have a `ModelContext`
    /// rather than a view's `@Query` results — the notification scheduler above all.
    ///
    /// Fetches once and closes over the rows, so arming seven days doesn't mean fourteen
    /// fetches. The rows are read at the moment the queue is built, which is the whole
    /// premise of rebuilding it: a future day's answer is only as good as the state it was
    /// computed from, and the rebuild on day rollover is what refreshes it.
    static func slotResolver(plan: PlanStore, context: ModelContext, now: Date = .now) -> (Date) -> [Slot] {
        let since = rotationWindowStart(before: now, plan: plan)
        let sessionDescriptor = FetchDescriptor<SessionLog>(predicate: #Predicate { $0.date >= since })
        let setDescriptor = FetchDescriptor<SetLog>(predicate: #Predicate { $0.date >= since })
        let logs = (try? context.fetch(sessionDescriptor)) ?? []
        let sets = (try? context.fetch(setDescriptor)) ?? []
        let customExercises = (try? context.fetch(FetchDescriptor<CustomExercise>())) ?? []
        return { date in
            effectiveSlots(on: date, plan: plan, logs: logs, sets: sets, customExercises: customExercises)
        }
    }

    /// Outstanding recovery per muscle name, which is what steers the engine's swaps away
    /// from a group that was hammered yesterday.
    static func recoveryDebt(
        on date: Date, plan: PlanStore, logs: [SessionLog], sets: [SetLog],
        customExercises: [CustomExercise] = []
    ) -> [String: Double] {
        MuscleHeat.debtByMuscle(
            records: loadHistory(
                from: logs,
                sets: sets,
                exercises: plan.catalog,
                customExercises: customExercises,
                since: recoveryWindowStart(before: date, plan: plan)
            ),
            body: plan.plan.body,
            now: date
        )
    }

    /// How far back the heat calculation has to look: the longest recovery window on the
    /// map. Anything older than that has fully recovered and contributes nothing.
    private static func recoveryWindowStart(before date: Date, plan: PlanStore) -> Date {
        date.addingTimeInterval(-MuscleHeat.lookback(plan.plan.body))
    }

    /// The other slots of the day — mobility, yin, cardio, rest — which are ticked off
    /// rather than logged set by set.
    ///
    /// Takes the primary rather than deriving it. It used to assume the day's first
    /// `creditsExposure` slot was what the session panel showed, and blind-dropped the
    /// first slot on days that had none. Under rotation neither holds: the panel can show a
    /// session rolled in from another day, and dropping today's first mobility slot would
    /// hide it from the screen entirely.
    static func secondarySlots(on date: Date, plan: PlanStore, primary: Slot?) -> [Slot] {
        let slots = plan.slots(on: date)
        guard let primary else { return slots }
        return slots.filter { $0.id != primary.id }
    }

    /// Outstanding recovery per body-map group, which is what the map fills.
    static func heat(
        on date: Date, plan: PlanStore, logs: [SessionLog], sets: [SetLog],
        customExercises: [CustomExercise] = []
    ) -> [String: Double] {
        let since = recoveryWindowStart(before: date, plan: plan)
        // The body map's value, not the engine's: `MuscleHeat.heat` is raw debt, and the
        // plates want it graded. `debtByMuscle` is the other path, and it clamps instead.
        return MuscleHeat.heat(
            records: loadHistory(
                from: logs, sets: sets, exercises: plan.catalog,
                customExercises: customExercises, since: since
            ),
            body: plan.plan.body,
            now: date
        ).mapValues(MuscleHeat.shown)
    }

    static func lastTrained(
        on date: Date, plan: PlanStore, logs: [SessionLog], sets: [SetLog],
        customExercises: [CustomExercise] = []
    ) -> [String: Int] {
        let since = Calendar.current.date(
            byAdding: .day, value: -MuscleHeat.lastTrainedLookbackDays, to: date
        ) ?? date
        return MuscleHeat.lastTrained(
            records: loadHistory(
                from: logs, sets: sets, exercises: plan.catalog,
                customExercises: customExercises, since: since
            ),
            body: plan.plan.body,
            now: date
        )
    }

    /// The exercise blocks a workout screen shows, beyond the plan's own list: whatever is
    /// pinned to this slot, plus anything already logged this session that isn't covered by
    /// either the plan or a pin — a one-off add that was never pinned.
    ///
    /// Pure and pin-order-then-log-order, so a screen re-rendering from the same inputs
    /// never reorders itself. `exercises` is the static catalog; `customExercises` extends
    /// it with hand-typed entries the same way `loadHistory` does.
    static func extraExercises(
        slotTitle: String,
        sessionID: UUID,
        planned: [Exercise],
        exercises: [String: Exercise],
        customExercises: [CustomExercise],
        pins: [PinnedExercise],
        setLogs: [SetLog]
    ) -> [Exercise] {
        let resolved = exercises.merging(
            customExercises.map { ($0.id, $0.asExercise) }, uniquingKeysWith: { catalog, _ in catalog }
        )
        let plannedIDs = Set(planned.map(\.id))

        let pinned = pins
            .filter { $0.slotTitle == slotTitle }
            .sorted { $0.createdAt < $1.createdAt }
            .compactMap { resolved[$0.exerciseID] }
            .filter { !plannedIDs.contains($0.id) }
        let pinnedIDs = Set(pinned.map(\.id))

        var seen: [String] = []
        let ordered = setLogs.filter { $0.sessionID == sessionID }.sorted { $0.date < $1.date }
        for set in ordered where !seen.contains(set.exerciseID) {
            seen.append(set.exerciseID)
        }
        let sessionOnly = seen
            .compactMap { resolved[$0] }
            .filter { !plannedIDs.contains($0.id) && !pinnedIDs.contains($0.id) }

        return pinned + sessionOnly
    }
}
