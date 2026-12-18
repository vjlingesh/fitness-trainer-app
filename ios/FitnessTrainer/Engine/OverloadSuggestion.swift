import Foundation

/// A next-target hint next to an exercise's all-time best set, weighing outstanding
/// recovery debt so the suggestion doesn't push a muscle that's still owed rest.
///
/// Pure, like `AdaptiveEngine`: plain values in, plain values out, so it's testable without
/// SwiftData. `recovery` is the same 0...1 debt map `AdaptiveEngine.score` reads, and reuses
/// its `restingThreshold` rather than drawing a second line for "still recovering".
enum OverloadSuggestion {
    static func suggest(pr: SetLog?, muscles: [String], recovery: [String: Double]) -> String {
        guard let pr else { return "No history yet — this becomes the PR." }
        let debt = muscles.compactMap { recovery[$0] }.max() ?? 0
        let weight = ExerciseBlock.formatWeight(pr.weight)
        if debt >= AdaptiveEngine.restingThreshold {
            return "Still recovering — hold at \(weight)×\(pr.reps), or drop a rep."
        }
        let next = ExerciseBlock.formatWeight(pr.weight + 5)
        return "Recovered — try \(next)×\(pr.reps), or +1 rep at \(weight)."
    }

    /// The same suggestion for a band, where there is no "+5" to offer.
    ///
    /// A band progresses two ways and only one of them always exists: the next band up, and
    /// more reps at this one. At extra-heavy the scale runs out, so the honest advance is reps
    /// or tempo — telling someone to try the next band there is advice that can't be followed.
    ///
    /// Kept separate from `suggest` rather than folded into it: the two share a shape and
    /// nothing else, one being arithmetic on a number and the other a step along an ordinal
    /// that ends.
    static func suggestBand(pr: SetLog?, muscles: [String], recovery: [String: Double]) -> String {
        guard let pr else { return "No history yet — this becomes the PR." }
        guard let tension = BandTension(rawValue: pr.bandTension ?? "") else {
            return "No band recorded last time — pick one and this becomes the PR."
        }
        let debt = muscles.compactMap { recovery[$0] }.max() ?? 0
        let current = tension.label.lowercased()
        if debt >= AdaptiveEngine.restingThreshold {
            return "Still recovering — hold at \(current)×\(pr.reps), or drop a rep."
        }
        guard let next = tension.next else {
            return "Recovered — \(current) is the heaviest band, so add reps or slow the lowering."
        }
        return "Recovered — try \(next.label.lowercased())×\(pr.reps), or +1 rep at \(current)."
    }
}
