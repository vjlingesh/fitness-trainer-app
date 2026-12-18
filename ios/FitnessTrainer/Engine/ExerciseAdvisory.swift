import Foundation

/// Whether a movement is wrong *today*, and why — computed, unlike `Exercise.caution`.
///
/// Pure in the same sense as `Rotation` and `AdaptiveEngine`: everything it needs is an argument,
/// it has no clock of its own, and it never touches SwiftData. That is what lets each condition
/// be tested one at a time.
///
/// It returns **reasons, never a verdict**. There is deliberately no `isBlocked`: a boolean is
/// the shape a caller reaches for when it wants to hide something, and hiding is the one thing
/// this must not do. The strings are authored in the catalog; nothing here writes prose.
///
/// Mirrors `ExerciseAdvisory` in the Android app's `engine/ExerciseAdvisory.kt`.
enum ExerciseAdvisory {

    /// The worst pain reported against one exercise recently, flattened out of `PainLog`.
    struct PainSignal: Equatable {
        let severity: String
        let date: Date
    }

    /// Everything the conditions read, gathered once per screen rather than once per exercise.
    struct DaySignals {
        /// muscle -> outstanding recovery debt, 0...1, as `MuscleHeat.debtByMuscle` gives it.
        /// The engine's clamped number, not the body map's graded one — a `threshold` is
        /// authored against "fraction of the recovery window still owed".
        let recovery: [String: Double]
        let phaseID: String
        /// exercise id -> worst recent pain row.
        let pain: [String: PainSignal]
        /// Exercise ids whose ladder rung is currently held.
        let held: Set<String>
        /// Reported cycle symptoms, or nil where the app has no such signal — which is always,
        /// on ios. Nil means the condition is silent, not that it is unmet.
        let cycle: String?

        init(
            recovery: [String: Double] = [:],
            phaseID: String = "",
            pain: [String: PainSignal] = [:],
            held: Set<String> = [],
            cycle: String? = nil
        ) {
            self.recovery = recovery
            self.phaseID = phaseID
            self.pain = pain
            self.held = held
            self.cycle = cycle
        }
    }

    /// Cycle symptom levels heavy enough to advise against, matching droid's `CycleSymptoms`.
    /// Named here so this side can read a plan authored for either app rather than crashing on
    /// a condition it has no enum for.
    private static let heavyCycle: Set<String> = ["MODERATE", "HEAVY"]

    /// The authored `say` of every condition that fires, in catalog order. Empty is the common
    /// case and means there is nothing to show.
    static func reasons(for exercise: Exercise, signals: DaySignals, now: Date = .now) -> [String] {
        exercise.advisories.filter { fires($0, exercise, signals, now) }.map(\.say)
    }

    private static func fires(
        _ advisory: Advisory, _ exercise: Exercise, _ signals: DaySignals, _ now: Date
    ) -> Bool {
        switch advisory.when {
        case "muscle_hot":
            return exercise.muscles.contains { (signals.recovery[$0] ?? 0) >= advisory.threshold }
        case "pain_recent":
            guard let reported = signals.pain[exercise.id] else { return false }
            let cutoff = now.addingTimeInterval(-Double(advisory.withinDays) * 86_400)
            guard reported.date >= cutoff else { return false }
            // At or worse than the named severity. `PainLog.isWorse` is strict, so equality is
            // its own check — and equality is the case that matters most, since `mild` named
            // against `mild` reported is what most of these are authored for.
            return reported.severity == advisory.severity
                || PainLog.isWorse(reported.severity, than: advisory.severity)
        case "ladder_held":
            return signals.held.contains(exercise.id)
        case "phase_in":
            return advisory.phases.contains(signals.phaseID)
        case "cycle_heavy":
            guard let cycle = signals.cycle else { return false }
            return heavyCycle.contains(cycle)
        default:
            // A plan written by a newer catalog than this build. Silence, because an advisory
            // that cannot be evaluated must not become one that always fires — it would
            // discount the exercise's score and show no reason for it.
            return false
        }
    }
}
