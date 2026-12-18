import Foundation

/// Serves the rung the user is actually on, under the id the plan asks for.
///
/// A lookup in front of the engine rather than a change to it: `AdaptiveEngine`, `Rotation`
/// and `MuscleHeat` keep working with exercise ids exactly as they always have. A slot still
/// names `split_squat`; that id just now resolves to `split_squat_supported`'s content when
/// that is the current rung.
///
/// **Only the anchor carries a ladder** (the Python loader enforces it), which is what gives a
/// ladder one identity. State is stored against the anchor, and `anchorsByRung` maps any rung
/// id back to it — a set is logged against the *substituted* exercise, so without that mapping
/// progress would be recorded against the rung and the ladder would never advance.
///
/// Mirrors `LadderResolution.kt` in the Android app.
enum LadderResolution {

    /// The catalog with each anchor's key serving its current rung's content.
    ///
    /// **Every key survives**, including rungs that aren't current. `MuscleHeat` looks a
    /// logged set's `exerciseID` up in this map, and a missing key contributes no muscles —
    /// which is indistinguishable from "trained nothing" and is how real work vanishes from
    /// the body map. For the narrower map the swap pool wants, see `swappable`.
    static func resolve(
        exercises: [String: Exercise],
        states: [ExerciseProgressState]
    ) -> [String: Exercise] {
        let anchors = exercises.values.filter { !$0.ladder.isEmpty }
        guard !anchors.isEmpty else { return exercises }

        let stateByID = Dictionary(states.map { ($0.exerciseID, $0) }, uniquingKeysWith: { a, _ in a })
        var substitutions: [String: Exercise] = [:]
        for anchor in anchors {
            let rung = ExerciseProgression.currentRung(anchor, state: stateByID[anchor.id])
            guard anchor.ladder.indices.contains(rung),
                  let target = exercises[anchor.ladder[rung]]
            else { continue }
            substitutions[anchor.id] = target
        }
        guard !substitutions.isEmpty else { return exercises }

        return exercises.mapValues { substitutions[$0.id] ?? $0 }
    }

    /// The subset `AdaptiveEngine` may build a session from: the resolved catalog with every
    /// non-anchor rung dropped.
    ///
    /// Without this, adding rungs to the catalog also adds them to the swap-in pool, where
    /// three entries all working quads let one rebuilt session offer the supported split squat
    /// *and* the rear-foot-elevated one. The anchor's key already carries whichever rung is
    /// current, so the others are redundant here — and only here. Nothing names a bare rung in
    /// a slot, so dropping them costs no lookup.
    static func swappable(
        exercises: [String: Exercise],
        states: [ExerciseProgressState]
    ) -> [String: Exercise] {
        let rungs = nonAnchorRungs(exercises)
        guard !rungs.isEmpty else { return exercises }
        return resolve(exercises: exercises, states: states).filter { !rungs.contains($0.key) }
    }

    /// Every exercise id that participates in a ladder, mapped to the anchor owning its state.
    /// An anchor maps to itself; an exercise in no ladder is absent.
    static func anchorsByRung(_ exercises: [String: Exercise]) -> [String: String] {
        var out: [String: String] = [:]
        for anchor in exercises.values where !anchor.ladder.isEmpty {
            for rung in anchor.ladder { out[rung] = anchor.id }
        }
        return out
    }

    /// Ladder members that are not themselves an anchor.
    private static func nonAnchorRungs(_ exercises: [String: Exercise]) -> Set<String> {
        Set(
            exercises.values
                .filter { !$0.ladder.isEmpty }
                .flatMap { anchor in anchor.ladder.filter { $0 != anchor.id } }
        )
    }
}
