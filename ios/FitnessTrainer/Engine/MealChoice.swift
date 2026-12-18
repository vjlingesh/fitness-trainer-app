import Foundation

/// Choosing something other than the planned meal. Pure: meals in, ordered meals out.
enum MealChoice {

    /// One option, with what taking it would cost against the meal it replaces.
    struct Option: Identifiable {
        let meal: Meal
        /// Positive means this one is bigger than the planned meal.
        let kcalDelta: Int
        let proteinDelta: Int

        var id: String { meal.id }

        /// The delta as a line, or nil when it's close enough not to be worth saying.
        ///
        /// A swap within about 40 kcal is noise against numbers that are estimates anyway, and
        /// printing "+12 kcal" on every row trains the eye to skip the one that says +270.
        var caption: String? {
            guard abs(kcalDelta) >= 40 || abs(proteinDelta) >= 5 else { return nil }
            let kcal = kcalDelta >= 0 ? "+\(kcalDelta)" : "\(kcalDelta)"
            let protein = proteinDelta >= 0 ? "+\(proteinDelta)" : "\(proteinDelta)"
            return "\(kcal) kcal · \(protein) g protein"
        }
    }

    /// The alternates for a slot, best first.
    ///
    /// Ordered by how close each lands to what is *left* in the day rather than to the planned
    /// meal. Those differ once part of the day has been eaten, and the second is the question
    /// actually being asked: not "what resembles the plan" but "what fits what's left".
    ///
    /// Protein is weighted four times energy. Both are estimates, but the protein target is the
    /// one that's hard to hit and easy to miss by choosing on appetite, so a swap costing 15 g
    /// of protein should sort below one costing 60 kcal.
    static func forSlot(
        _ alternates: [Meal],
        slot: String,
        planned: Meal?,
        remaining: Nutrients
    ) -> [Option] {
        alternates
            .filter { $0.slot == slot }
            .map {
                Option(
                    meal: $0,
                    kcalDelta: $0.kcal - (planned?.kcal ?? 0),
                    proteinDelta: $0.nutrients.macros.protein - (planned?.nutrients.macros.protein ?? 0)
                )
            }
            .sorted { left, right in
                func distance(_ meal: Meal) -> Int {
                    abs(meal.kcal - remaining.kcal)
                        + 4 * abs(meal.nutrients.macros.protein - remaining.macros.protein)
                }
                return distance(left.meal) < distance(right.meal)
            }
    }
}
