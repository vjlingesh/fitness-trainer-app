import Foundation

/// Which training session comes next, when the week is a circle rather than a grid.
///
/// The weekday template says *what a good week looks like*, not *what today is*. Miss
/// Monday's lower day and the work does not disappear: it stays pending and is offered
/// again on the first day the muscles it needs have recovered. When every movable session
/// has been done the set re-opens, which is the wrap.
///
/// Position is derived, never stored. The pending set is the phase's movable sessions minus
/// the ones already completed this week, read off the log rows a caller passes in. That is
/// what keeps this pure — and it survives a log export and re-import, which a stored cursor
/// would not.
///
/// Pure like `AdaptiveEngine` and `DayPlanner`: no SwiftData, no clock of its own.
enum Rotation {

    /// A session in the rotation, with the weekday the template files it under. The day is
    /// kept so the reason line can say where it rolled from.
    struct Candidate: Hashable {
        let slot: Slot
        /// "Mon" ... "Sun" — the day the template plans this session for.
        let dayKey: String
    }

    struct Pick: Hashable {
        let slot: Slot
        /// The day the template plans it for.
        let plannedDay: String
        /// True when this is not the day the template plans it for.
        let isRolled: Bool
        /// The rotation's own account of why this session and not another.
        let reason: String
    }

    // MARK: - The set

    /// Sessions that can move: they credit a weekly exposure and are not booked at a clock
    /// time. A `ref:` slot with a `time:` is a booking at the studio and stays on its day —
    /// rolling it would offer a class that cannot be attended.
    static func movable(in phase: Phase) -> [Candidate] {
        PlanDates.weekOrder.flatMap { key -> [Candidate] in
            (phase.day(key)?.slots ?? [])
                .filter { $0.creditsExposure && $0.isMovable }
                .map { Candidate(slot: $0, dayKey: key) }
        }
    }

    /// The movable sessions still owed. Empty completions means the whole set is pending;
    /// a full sweep re-opens it, which is the circle closing rather than the week ending.
    static func pending(in phase: Phase, completed: Set<String>) -> [Candidate] {
        let all = movable(in: phase)
        let outstanding = all.filter { !completed.contains($0.slot.title) }
        return outstanding.isEmpty ? all : outstanding
    }

    // MARK: - Choosing

    /// What a session is worth today: how far behind its muscles are, discounted by how
    /// much recovery they still owe.
    ///
    /// The mean rather than the sum, which is the one thing that has to be right here — a
    /// session naming ten muscles would otherwise beat a sharper one every time regardless
    /// of what either is worth. `(1 + deficit)` rather than `deficit` so a session with
    /// nothing behind still scores on how recovered it is, which is what makes the pick
    /// sane in a week that is entirely on schedule.
    static func score(
        _ candidate: Candidate,
        exercises: [String: Exercise],
        deficit: [String: Int],
        recovery: [String: Double]
    ) -> Double {
        let muscles = candidate.slot.trainedMuscles(exercises)
        guard !muscles.isEmpty else { return 0 }
        let total = muscles.reduce(0.0) { running, muscle in
            let behind = Double(deficit[muscle] ?? 0)
            let debt = recovery[muscle] ?? 0
            return running + (1 + behind) * (1 - debt)
        }
        return total / Double(muscles.count)
    }

    /// Whether enough of a session's muscles have recovered to be worth loading. A session
    /// every one of whose muscles is still over `AdaptiveEngine.restingThreshold` is one
    /// that would be trained into a debt it cannot use.
    static func isReady(
        _ candidate: Candidate,
        exercises: [String: Exercise],
        recovery: [String: Double]
    ) -> Bool {
        let muscles = candidate.slot.trainedMuscles(exercises)
        guard !muscles.isEmpty else { return true }
        return muscles.contains { (recovery[$0] ?? 0) < AdaptiveEngine.restingThreshold }
    }

    /// The session to offer, or nil when everything pending is still recovering.
    ///
    /// - Parameters:
    ///   - completed: titles of movable sessions already finished this week.
    ///   - deficit: muscle -> weekly exposures behind, from `AdaptiveEngine.deficits`.
    ///   - recovery: muscle -> outstanding recovery debt, from `MuscleHeat.debtByMuscle`.
    ///   - todayKey: the weekday being asked about, so the pick knows if it rolled.
    static func pick(
        phase: Phase,
        exercises: [String: Exercise],
        completed: Set<String>,
        deficit: [String: Int],
        recovery: [String: Double],
        todayKey: String
    ) -> Pick? {
        let candidates = pending(in: phase, completed: completed)
            .filter { isReady($0, exercises: exercises, recovery: recovery) }
        guard !candidates.isEmpty else { return nil }

        // Today's own session wins a tie, then the template's order. Rolling has to be an
        // improvement, never a coin toss: an on-plan week where nothing is behind and
        // nothing is hot scores every candidate identically, and in that week the answer
        // must be "do what today says" rather than whichever session sorts first.
        let best = candidates.enumerated().max { a, b in
            let left = score(a.element, exercises: exercises, deficit: deficit, recovery: recovery)
            let right = score(b.element, exercises: exercises, deficit: deficit, recovery: recovery)
            guard left == right else { return left < right }
            let aIsToday = a.element.dayKey == todayKey
            let bIsToday = b.element.dayKey == todayKey
            guard aIsToday == bIsToday else { return bIsToday }
            return a.offset > b.offset
        }
        guard let chosen = best?.element else { return nil }

        let rolled = chosen.dayKey != todayKey
        return Pick(
            slot: chosen.slot,
            plannedDay: chosen.dayKey,
            isRolled: rolled,
            reason: rolled ? rolledReason(chosen, recovery: recovery, exercises: exercises) : ""
        )
    }

    /// Why a session appears on a day that didn't plan it. Names the coldest muscle it
    /// covers, since that is the actual argument for doing this one now.
    private static func rolledReason(
        _ candidate: Candidate,
        recovery: [String: Double],
        exercises: [String: Exercise]
    ) -> String {
        let muscles = candidate.slot.trainedMuscles(exercises)
        let coldest = muscles
            .sorted { (recovery[$0] ?? 0, $0) < (recovery[$1] ?? 0, $1) }
            .prefix(2)
            .map { $0.replacingOccurrences(of: "_", with: " ") }
            .joined(separator: " and ")
        guard !coldest.isEmpty else {
            return "Rolled from \(candidate.dayKey) — still owed this week."
        }
        return "Rolled from \(candidate.dayKey): \(coldest) are the most recovered of what's still owed."
    }

    /// Why nothing was offered, for the day the pending set is real but all of it is hot.
    static func restingReason(
        phase: Phase,
        exercises: [String: Exercise],
        completed: Set<String>
    ) -> String {
        let names = pending(in: phase, completed: completed)
            .prefix(2)
            .map(\.slot.title)
            .joined(separator: " and ")
        guard !names.isEmpty else { return "" }
        return "\(names) still owed, but the muscles they need are still recovering. Rest is the work today."
    }
}
