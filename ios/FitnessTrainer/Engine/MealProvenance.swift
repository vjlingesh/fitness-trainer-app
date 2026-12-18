import Foundation

/// Where a logged meal's numbers came from, and what follows from that. Pure: strings in,
/// answers out.
///
/// Small enough to have lived as two ternaries inside `MealLogView`, and deliberately not
/// left there. Both questions below are derivations rather than display, both were got wrong
/// the first time, and neither is reachable from a test while it sits in a view body.
enum MealProvenance {

    /// What a row copied from a past meal should record as its own `source`.
    ///
    /// Not always `repeat`. That value means "the numbers came from a model, but not from a
    /// call made for this row" — copying a meal somebody typed in by hand involves no model
    /// at all, and recording it as `repeat` would put model provenance on a row whose
    /// `modelID` is empty and always will be. A copy of a hand-entered meal is hand-entered.
    static func forCopy(of source: String) -> String {
        source == "manual" ? "manual" : MealLog.repeatSource
    }

    /// Whether asking the model again is a *revision* of its own earlier answer, or a first
    /// estimate.
    ///
    /// A revision sends "you previously said X, and they corrected you to Y". After a copy
    /// there are numbers on the screen and no such history: X belongs to a different meal on
    /// a different day, and sending it tells the model it was corrected about a plate it has
    /// never seen. Taking a photo *after* tapping a repeat is exactly the flow that gets
    /// here — copy the usual dinner, then notice the portion was bigger.
    static func revises(provenance: String, hasEstimate: Bool) -> Bool {
        hasEstimate && provenance != MealLog.repeatSource
    }

    /// Whether a copy carries the source row's "corrected by hand" flag. It does not.
    ///
    /// `edited` means a number on *this* row was changed by hand, and two things read it as
    /// exactly that: `LogStore.priorMeals` puts edited rows in front of the model as
    /// evidence, and `MealSimilarity.editedBonus` ranks them higher. Copying the flag turns
    /// one real correction into a fresh piece of apparent evidence every time the meal
    /// repeats, each outranking a genuine estimate nobody has touched.
    ///
    /// The person's own number is not lost by this — it is the copied figure itself, and
    /// `source` records where it came from.
    static let copyIsACorrection = false
}
