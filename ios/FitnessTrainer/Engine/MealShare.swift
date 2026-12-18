import Foundation

/// Dividing a dish nobody ate alone. Pure: numbers in, numbers out.
///
/// A plate photographed at a table is not one person's food, and estimating "a portion" from
/// a photograph of a shared dish is the model guessing at the one thing the picture cannot
/// show. So the model is asked for the whole dish — which is exactly what it can see — and
/// the dividing happens here, where it is a number the person can drag.
enum MealShare {

    /// The most people a dish is offered as split between.
    ///
    /// Not a limit on reality, a limit on a stepper. Past this the divide is small enough
    /// that the estimate's own error dwarfs it, and a shared thali at a table of twelve is
    /// better logged as what was actually eaten.
    static let maxPeople = 8

    /// The smallest share offered. Below this the number being adjusted is noise against an
    /// estimate that was never that precise.
    static let minimumShare = 0.05

    /// An even split, which is the default and is almost never quite right.
    static func even(among people: Int) -> Double {
        1.0 / Double(max(1, people))
    }

    /// A share dragged anywhere, brought back into range.
    static func fraction(_ raw: Double) -> Double {
        min(1, max(minimumShare, raw))
    }

    /// One person's part of a dish.
    ///
    /// Rounded to whole numbers, because every figure downstream — the row's columns, the
    /// day's total, the prompt — is an `Int`, and rounding at the edges instead would put
    /// the truncation somewhere nobody can see it. Rounds to nearest rather than down: a
    /// half share of a 605 kcal dish is 303, not 302, and three of those across a day is a
    /// visible drift in the only number the app is really counting.
    ///
    /// Micronutrients divide with everything else. Calcium in a shared dish was shared.
    static func portion(of dish: Nutrients, share: Double) -> Nutrients {
        let taken = fraction(share)
        return Nutrients(
            kcal: part(of: dish.kcal, at: taken),
            macros: .init(
                protein: part(of: dish.macros.protein, at: taken),
                carbs: part(of: dish.macros.carbs, at: taken),
                fat: part(of: dish.macros.fat, at: taken)
            ),
            micros: Nutrients.Micros(dish.micros.amounts.mapValues { part(of: $0, at: taken) })
        )
    }

    /// A fresh answer folded into a plate that may be shared.
    ///
    /// When the dish is shared the model was asked for the whole of it, so that is what came
    /// back: the answer's totals become the dish, and what counts against the day is a part
    /// of it. The sharing itself survives the new answer untouched — the model was never
    /// asked about it, has no way to see it, and would be inventing a number if it did.
    static func applying(_ answer: MealEstimate, sharedWith: Int, share: Double) -> MealEstimate {
        var folded = answer
        folded.sharedWith = sharedWith
        folded.share = share
        guard folded.isShared else { return folded }
        folded.dish = answer.nutrients
        folded.nutrients = portion(of: folded.dish, share: share)
        return folded
    }

    /// What a row should store beside its numbers.
    ///
    /// The model's untouched answer where there was one, *plus* the facts about the plate no
    /// model produces. A shared meal always stores a record even when nobody asked a model,
    /// because without it a reopened shared meal is a divided number with nothing left to
    /// divide, and the total that made the estimate checkable is gone.
    static func record(for estimate: MealEstimate, original: MealEstimate?) -> MealEstimate? {
        guard estimate.isShared else {
            // Un-sharing has to *strip*, not pass through. A stored record still claiming
            // three ways, against a row whose columns are now the whole dish, is read back
            // on the next open as "the day is counting a third of this" — while the day has
            // in fact been counting all of it since the save.
            guard var solo = original, solo.isShared else { return original }
            solo.sharedWith = 1
            solo.share = 1
            solo.dish = .zero
            return solo
        }
        var sharing = original ?? MealEstimate(nutrients: estimate.dish)
        sharing.sharedWith = estimate.sharedWith
        sharing.share = estimate.share
        sharing.dish = estimate.dish
        return sharing
    }

    /// One person's part of a figure. Named for what it does — it multiplies by a
    /// fraction, and calling that "divide by 0.5" is how the arithmetic gets inverted by
    /// someone reading the call site rather than this line.
    private static func part(of amount: Int, at fraction: Double) -> Int {
        max(0, Int((Double(amount) * fraction).rounded()))
    }
}
