import Foundation

/// Whether one exercise has earned a rung on its own ladder, or lost one.
///
/// Pure, on the same terms as `AdaptiveEngine` and `Rotation`: no SwiftData, no clock of its
/// own, everything by argument. It asks about one exercise at a time and knows nothing about
/// any other — which is the whole point of the design. The knee and the shoulder are at
/// different stages, and a single plan-wide phase could never let one move without the other.
///
/// A verdict is **proposed, never applied.** Nothing here writes state; the caller decides
/// whether to act on it, and the user decides whether the caller may. That is deliberate in
/// both directions — `monthly.yaml`'s own checklist warns that advancing early costs a
/// re-injury, and a false "you're getting worse" is demoralising enough to be its own harm.
///
/// Mirrors `ExerciseProgression.kt` in the Android app.
enum ExerciseProgression {

    enum Action { case advance, regress, hold }

    struct Verdict: Equatable {
        let exerciseID: String
        let action: Action
        /// What to tell the user. Empty when nothing is being proposed.
        let reason: String
    }

    /// Where this exercise currently sits on its ladder.
    ///
    /// With no stored state the answer is the exercise's **own index in its own ladder**, not
    /// zero. `split_squat` is the middle of its three rungs because the anchor is the version
    /// the catalog schedules today; defaulting to the bottom would silently demote the user on day
    /// one. Falls back to the bottom only when the catalog is malformed — the Python loader
    /// rejects that case, so this is belt and braces.
    static func currentRung(_ exercise: Exercise, state: ExerciseProgressState?) -> Int {
        if let state { return state.rung }
        return max(exercise.ladder.firstIndex(of: exercise.id) ?? 0, 0)
    }

    /// `recentSets` and `recentPain` must already be filtered to this exercise's ladder and to
    /// whatever lookback window the caller considers current — this function windows nothing
    /// itself, the same way `AdaptiveEngine.rebuild` takes its deficit pre-computed rather
    /// than deriving it. `verdicts(...)` below is the caller that does the filtering.
    static func evaluate(
        exercise: Exercise,
        pattern: ProgressionPattern,
        state: ExerciseProgressState?,
        recentSets: [SetLog],
        recentPain: [PainLog]
    ) -> Verdict {
        let hold = Verdict(exerciseID: exercise.id, action: .hold, reason: "")

        // Nothing to move along. The loader forbids a progressionPattern without a ladder, but
        // a hand-built Exercise in a test can still get here.
        guard exercise.ladder.count >= 2 else { return hold }

        let rung = currentRung(exercise, state: state)

        // Regression outranks progression. A window that both hit its rep target and produced
        // real pain is not a window that earned anything — reading the reps first would
        // advance the user straight through the signal that says stop.
        let worst = recentPain.max {
            (PainLog.severityOrder.firstIndex(of: $0.severity) ?? 0)
                < (PainLog.severityOrder.firstIndex(of: $1.severity) ?? 0)
        }
        if let worst, PainLog.isWorse(worst.severity, than: pattern.advanceMaxPain) {
            let painful = recentPain.filter { PainLog.isWorse($0.severity, than: pattern.advanceMaxPain) }.count
            if painful >= pattern.regressPainfulSessions {
                return regress(exercise, rung: rung, reason: painReason(worst.severity)) ?? hold
            }
            // Under the count that would pull back, but still not a window to advance on.
            return hold
        }

        let sessions = Dictionary(grouping: recentSets, by: \.sessionID)
        let minReps = pattern.advanceMinReps

        // A session counts by its BEST set, not its worst: a lighter opening set before a
        // working set at target is a normal session, not a missed one.
        if let minReps, let allowed = pattern.regressMissedSessions {
            let missed = sessions.values.filter { ($0.map(\.reps).max() ?? 0) < minReps }.count
            if missed >= allowed {
                return regress(exercise, rung: rung, reason: missedReason) ?? hold
            }
        }

        let atTarget = sessions.values.filter { sets in
            guard let minReps else { return true }
            return (sets.map(\.reps).max() ?? 0) >= minReps
        }.count
        if atTarget >= pattern.advanceSessions {
            guard rung < exercise.ladder.count - 1 else { return hold }
            return Verdict(
                exerciseID: exercise.id,
                action: .advance,
                reason: "Clean and pain-free for \(pattern.advanceSessions) sessions."
            )
        }

        return hold
    }

    /// Every ladder this session touched, judged. Only `.advance` and `.regress` come back — a
    /// hold is not something to interrupt the user with.
    ///
    /// Two things here are easy to get wrong and are what this function exists to centralise.
    ///
    /// **Sets are attributed to the anchor, not the rung.** A set is logged against the
    /// *substituted* exercise, so work on `split_squat_supported` has to count toward
    /// `split_squat`'s ladder or the ladder never advances at all.
    ///
    /// **History is counted from the last rung change**, via `ExerciseProgressState.since`.
    /// Moving a rung resets the clock: three sessions earned at the old rung should not
    /// immediately earn the next one too.
    static func verdicts(
        sessionID: UUID,
        exercises: [String: Exercise],
        patterns: [String: ProgressionPattern],
        states: [ExerciseProgressState],
        sets: [SetLog],
        pain: [PainLog]
    ) -> [Verdict] {
        let anchors = LadderResolution.anchorsByRung(exercises)
        let stateByID = Dictionary(states.map { ($0.exerciseID, $0) }, uniquingKeysWith: { a, _ in a })

        let touched = Set(
            sets.filter { $0.sessionID == sessionID }.compactMap { anchors[$0.exerciseID] }
        ).sorted()

        return touched.compactMap { anchorID -> Verdict? in
            guard let anchor = exercises[anchorID],
                  let pattern = patterns[anchor.progressionPattern]
            else { return nil }
            let state = stateByID[anchorID]
            let since = state?.since ?? .distantPast

            // Any rung of this ladder counts toward it, since the last rung change.
            let rungIDs = Set(anchor.ladder)
            let mine = sets.filter { rungIDs.contains($0.exerciseID) && $0.date >= since }
            let myPain = pain.filter { rungIDs.contains($0.exerciseID) && $0.date >= since }

            let verdict = evaluate(
                exercise: anchor, pattern: pattern, state: state,
                recentSets: mine, recentPain: myPain
            )
            return verdict.action == .hold ? nil : verdict
        }
    }

    /// Ladder exercises this session logged short of their rung's rep target — the ones worth
    /// asking about, and only those.
    ///
    /// The prompt is not a per-session ritual. Asking after every set trains the user to dismiss it,
    /// and a dismissed prompt is worth less than no prompt: the engine reads an absent answer
    /// as "never asked", which is the honest reading, but only if the asking meant something.
    ///
    /// Returns anchor ids, since that is what a ladder is keyed by.
    static func needsPainCheck(
        sessionID: UUID,
        exercises: [String: Exercise],
        patterns: [String: ProgressionPattern],
        sets: [SetLog]
    ) -> [String] {
        let anchors = LadderResolution.anchorsByRung(exercises)
        let logged = Dictionary(grouping: sets.filter { $0.sessionID == sessionID }) {
            anchors[$0.exerciseID]
        }
        return logged.compactMap { anchorID, rows -> String? in
            guard let anchorID,
                  let anchor = exercises[anchorID],
                  let target = patterns[anchor.progressionPattern]?.advanceMinReps
            else { return nil }
            return (rows.map(\.reps).max() ?? 0) < target ? anchorID : nil
        }.sorted()
    }

    /// The rung `verdict` moves to, clamped to the ladder. Returns the current rung unchanged
    /// when there is nowhere left to go, so a caller can always write the result.
    static func rung(after verdict: Verdict, from current: Int, on exercise: Exercise) -> Int {
        let step: Int
        switch verdict.action {
        case .advance: step = 1
        case .regress: step = -1
        case .hold: step = 0
        }
        let top = max(exercise.ladder.count - 1, 0)
        return min(max(current + step, 0), top)
    }

    /// Nil when there is no rung left to step back to, which is not a failure.
    private static func regress(_ exercise: Exercise, rung: Int, reason: String) -> Verdict? {
        guard rung > 0 else { return nil }
        return Verdict(exerciseID: exercise.id, action: .regress, reason: reason)
    }

    private static let missedReason =
        "Short of the rep target more than once. Dropping a rung to build it back."

    private static func painReason(_ severity: String) -> String {
        severity == PainLog.sharp
            ? "Sharp pain reported. Stepping back is the faster way forward."
            : "Pain reported on a movement that shouldn't produce any."
    }
}
