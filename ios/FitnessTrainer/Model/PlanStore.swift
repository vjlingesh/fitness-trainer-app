import Foundation

/// Loads the bundled `plan.json` once and answers questions about it.
///
/// A decode failure is fatal on purpose: the file ships inside the app bundle, so if it
/// cannot be read the build is broken and silently showing an empty plan would hide that.
@MainActor
final class PlanStore: ObservableObject {
    let plan: Plan

    /// The catalog with each ladder anchor's key serving the rung the user is currently on.
    ///
    /// Every lookup in the app goes through here rather than `plan.exercisesByID`, which is
    /// the whole mechanism: a screen that read the raw catalog would show the anchor's
    /// default rung while the rest of the app showed the real one, and nothing would say so.
    /// With no ladders authored, or no state stored, this *is* `plan.exercisesByID`.
    ///
    /// Every key survives, including rungs that aren't current — `MuscleHeat` looks a logged
    /// set's `exerciseID` up in this map and a missing key contributes no muscles, which is
    /// indistinguishable from "trained nothing". See `swappableCatalog` for the narrower one.
    @Published private(set) var catalog: [String: Exercise]

    /// The subset `AdaptiveEngine` may build a session from: `catalog` without the non-anchor
    /// rungs, so a rebuilt session can't offer three versions of the same movement.
    @Published private(set) var swappableCatalog: [String: Exercise]

    /// The stored rungs this catalog was resolved against. Written by `RootView`, which holds
    /// the `@Query`; `PlanStore` never touches SwiftData itself.
    private(set) var ladderStates: [ExerciseProgressState] = []

    /// Overrides the date-derived phase. Nil means "follow the calendar".
    @Published var phaseOverride: String? {
        didSet { UserDefaults.standard.set(phaseOverride, forKey: Self.overrideKey) }
    }

    private static let overrideKey = "phaseOverride"

    init(plan: Plan) {
        self.plan = plan
        self.catalog = plan.exercisesByID
        self.swappableCatalog = LadderResolution.swappable(exercises: plan.exercisesByID, states: [])
        // SCREENSHOT_PHASE forces a phase when capturing simulator screenshots.
        self.phaseOverride = ProcessInfo.processInfo.environment["SCREENSHOT_PHASE"]
            ?? UserDefaults.standard.string(forKey: Self.overrideKey)
    }

    convenience init() {
        guard let url = Bundle.main.url(forResource: "plan", withExtension: "json") else {
            fatalError("plan.json missing from the app bundle - run `plan export` and rebuild")
        }
        self.init(plan: Self.decode(contentsOf: url))
    }

    static func decode(contentsOf url: URL) -> Plan {
        do {
            return try JSONDecoder().decode(Plan.self, from: Data(contentsOf: url))
        } catch {
            fatalError("plan.json failed to decode: \(error)")
        }
    }

    // MARK: - Phase

    func phase(on date: Date = .now) -> Phase {
        if let override = phaseOverride, let picked = plan.phases.first(where: { $0.id == override }) {
            return picked
        }
        let today = PlanDates.isoDay.string(from: date)
        let started = plan.phases.filter { !$0.startsOn.isEmpty && $0.startsOn <= today }
        return started.max { $0.startsOn < $1.startsOn } ?? plan.phases[0]
    }

    // MARK: - Ladders

    /// Re-resolve the catalog against the stored rungs.
    ///
    /// Idempotent and cheap, and a no-op when nothing changed, because `RootView` calls it on
    /// every delivery of its `@Query` — including the ones where the rows are identical.
    func applyLadderStates(_ states: [ExerciseProgressState]) {
        let fingerprint = states.map { "\($0.exerciseID):\($0.rung)" }.sorted()
        guard fingerprint != ladderStates.map({ "\($0.exerciseID):\($0.rung)" }).sorted()
        else { return }
        ladderStates = states
        catalog = LadderResolution.resolve(exercises: plan.exercisesByID, states: states)
        swappableCatalog = LadderResolution.swappable(exercises: plan.exercisesByID, states: states)
    }

    // MARK: - Lookups

    func exercise(_ id: String) -> Exercise? { catalog[id] }

    func exercises(for slot: Slot) -> [Exercise] {
        slot.exerciseIds.compactMap { catalog[$0] }
    }

    func slots(on date: Date) -> [Slot] {
        phase(on: date).day(PlanDates.dayKey(date))?.slots ?? []
    }

    /// Today's macro targets: `EnergyTarget` when the catalog has a measured RMR, the flat
    /// catalog value otherwise. `readings` is whatever the caller's `@Query` already holds —
    /// `PlanStore` never touches `ModelContext` itself.
    ///
    /// The lean figure that scales the RMR comes from `BodyComposition` — the newest DEXA scan
    /// projected forward at the catalog's measured lean drift — or from nothing at all. It
    /// must never come from a raw scale reading: a scale's body-fat error (often several points)
    /// would ride straight into the calorie target as a lean-mass error worth hundreds of
    /// kcal/day. That invariant is why this reads the projection and not the reading; the
    /// newest scan is carried forward instead of frozen at its own date.
    ///
    /// Nil means no scaling: `EnergyTarget` falls back to `rmr.leanLbAtTest`. That is the state of
    /// any catalog that ships `scans: []` and authors no `calibration:`, so there is nothing to
    /// project and nothing to project it at.
    func targets(readings: [ScaleReading], sessionKinds: [String], on date: Date = .now) -> Nutrition.Targets {
        // Bail before anything else, mirroring `EnergyTarget`'s own guard: `rmr` is then
        // non-nil for the rest of this function and `bodyweightLb` below needs no literal
        // standing in for a guarantee the type system can carry (droid's 525db95).
        guard let rmr = plan.metrics.rmr else { return plan.nutrition.targets }
        let latest = readings.max { $0.date < $1.date }
        // Deliberately the lean *projection* and not the full estimate: a morning with nothing
        // weighed still has a lean figure, and making the calorie target depend on whether a
        // reading was logged would be a new way for the scale to move it.
        let projection = BodyComposition.projectedLean(
            scans: plan.metrics.scans, calibration: plan.metrics.calibration, on: date
        )

        return EnergyTarget.targets(.init(
            rmr: rmr,
            currentLeanLb: projection?.leanLb,
            sessionKindsToday: sessionKinds,
            deficitKcal: phase(on: date).deficitKcal,
            bodyweightLb: latest?.weightLb ?? rmr.weightLbAtTest,
            fallback: plan.nutrition.targets
        ))
    }

    func meals(on date: Date) -> [Meal] {
        plan.nutrition.week[PlanDates.dayKey(date)] ?? []
    }

    /// Supplements due on a date, minus the ones whose preconditions don't hold.
    ///
    /// Training-day and workout-bound supplements are dropped on non-training days — all
    /// three workout slots, since a rest day has no post-workout for the whey to follow and
    /// `day.yaml` anchors those events to the session, so they'd otherwise be listed as due
    /// and never placed. Standby items are never due.
    /// - Parameter tickDays: which days each supplement was actually taken, so a weekly
    ///   quota can be spread and caught up. Pass `[:]` to ignore quotas (the plan's shape
    ///   rather than today's obligations).
    /// - Parameter training: overrides the weekday template's answer to "is today a
    ///   training day". A session rolled onto a light day makes it one, and the pre- and
    ///   post-workout doses hang off a session existing rather than off the weekday. Nil
    ///   means read the template, which is what a caller with no log rows can do.
    func supplements(
        on date: Date,
        tickDays: [String: Set<String>] = [:],
        training: Bool? = nil
    ) -> [Supplement] {
        let isTrainingDay = training ?? slots(on: date).contains { $0.creditsExposure }
        let workoutSlots = ["pre_workout", "around_training", "post_workout"]
        return plan.supplements.filter { supplement in
            if supplement.standby { return false }
            if supplement.frequency == "training_days" && !isTrainingDay { return false }
            if workoutSlots.contains(supplement.daySlot) && !isTrainingDay { return false }
            guard let target = weeklyTarget(supplement, on: date, tickDays: tickDays) else { return false }
            guard target > 0, !tickDays.isEmpty else { return true }
            return WeeklyQuota.status(
                target: target,
                on: date,
                takenDays: tickDays[supplement.id] ?? []
            ).due
        }
    }

    /// Where a quota supplement stands this week, for the row under its name.
    func quota(for supplement: Supplement, on date: Date, tickDays: [String: Set<String>]) -> WeeklyQuota.Status? {
        guard let target = weeklyTarget(supplement, on: date, tickDays: tickDays), target > 0 else { return nil }
        return WeeklyQuota.status(
            target: target,
            on: date,
            takenDays: tickDays[supplement.id] ?? []
        )
    }

    /// The week's dose target: the course's current step when it has one, else `perWeek`
    /// (0 = every day). Nil means the course has finished and the supplement is never due.
    private func weeklyTarget(_ supplement: Supplement, on date: Date, tickDays: [String: Set<String>]) -> Int? {
        guard !supplement.course.isEmpty else { return supplement.perWeek }
        return SupplementCourse.perWeek(supplement.course, on: date, takenDays: tickDays[supplement.id] ?? [])
    }

}
