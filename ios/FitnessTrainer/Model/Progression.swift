import Foundation
import SwiftData

/// The rung an exercise currently sits at on its own ladder.
///
/// Keyed by `exerciseID` rather than a UUID: one exercise has one current state, upserted in
/// place. An exercise that has never had a ladder decision made about it has **no row at all**
/// and stays at its catalog default, which is the index of its own id inside its own `ladder`.
/// That default is deliberate — a ladder puts the exercise the catalog schedules where the
/// tissue warrants it, so "no row" must not collapse to rung 0. `split_squat` sits in the
/// middle of its three rungs for exactly that reason.
///
/// Mirrors `ExerciseProgressState` in the Android app's `data/Progression.kt`.
@Model
final class ExerciseProgressState {
    @Attribute(.unique) var exerciseID: String
    var rung: Int
    /// `ExerciseProgressState.active` or `.held`.
    var status: String
    /// Why this is held, when it is. Nil while `status` is `active`.
    var heldReason: String?
    /// When the rung last changed. History is counted from here, so moving a rung resets the
    /// clock — three sessions earned at the old rung must not immediately earn the next one.
    var since: Date

    init(
        exerciseID: String,
        rung: Int,
        status: String = ExerciseProgressState.active,
        heldReason: String? = nil,
        since: Date = .now
    ) {
        self.exerciseID = exerciseID
        self.rung = rung
        self.status = status
        self.heldReason = heldReason
        self.since = since
    }

    static let active = "active"
    static let held = "held"
}

/// One pain report against one exercise.
///
/// Written by the post-session prompt, which only appears when something already looked wrong
/// — a set logged under its rung's target, or an explicit tap. Silence is not recorded as
/// `none`: an absent row means nothing was asked, which is a different fact from "they were asked
/// and said it was fine", and `ExerciseProgression` must not read the first as the second.
///
/// Mirrors `PainLog` in the Android app's `data/Progression.kt`.
@Model
final class PainLog {
    var exerciseID: String
    var date: Date
    /// `PainLog.none`, `.mild` or `.sharp` — compared against a pattern's `advanceMaxPain`.
    var severity: String

    init(exerciseID: String, date: Date = .now, severity: String) {
        self.exerciseID = exerciseID
        self.date = date
        self.severity = severity
    }

    static let none = "none"
    static let mild = "mild"
    static let sharp = "sharp"

    /// Least to most severe. The index order is the comparison; the strings are the storage.
    static let severityOrder = [PainLog.none, PainLog.mild, PainLog.sharp]

    /// Strictly worse than `ceiling`, by `severityOrder`. An unrecognised severity on either
    /// side is treated as not worse — an unreadable row must not propose a regression.
    static func isWorse(_ severity: String, than ceiling: String) -> Bool {
        guard let actual = severityOrder.firstIndex(of: severity),
              let limit = severityOrder.firstIndex(of: ceiling)
        else { return false }
        return actual > limit
    }
}
