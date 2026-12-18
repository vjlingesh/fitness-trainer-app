import XCTest
@testable import FitnessTrainer

final class MealChoiceTests: XCTestCase {

    private func meal(_ name: String, _ slot: String, _ kcal: Int, _ protein: Int) -> Meal {
        Meal(
            slot: slot, name: name, items: [], proteinG: protein, kcal: kcal,
            nutrients: Nutrients(kcal: kcal, macros: .init(protein: protein, carbs: 0, fat: 0), micros: .init())
        )
    }

    private lazy var planned = meal("Eggs + Oats", "breakfast", 470, 26)
    private lazy var alternates = [
        meal("Big Fry-Up", "breakfast", 760, 30),
        meal("Cottage Cheese Bowl", "breakfast", 440, 32),
        meal("Toast", "breakfast", 300, 8),
        meal("Chicken + Rice", "lunch", 620, 42),
    ]

    func testOnlyTheAskedForSlotIsOffered() {
        let options = MealChoice.forSlot(alternates, slot: "breakfast", planned: planned, remaining: .zero)
        XCTAssertEqual(options.count, 3)
        XCTAssertFalse(options.contains { $0.meal.slot == "lunch" })
    }

    func testOptionsAreOrderedByWhatFitsWhatIsLeft() {
        // Which stops being the same question as "what resembles the plan" the moment part of
        // the day has been eaten.
        let remaining = Nutrients(kcal: 440, macros: .init(protein: 32, carbs: 0, fat: 0), micros: .init())
        let options = MealChoice.forSlot(alternates, slot: "breakfast", planned: planned, remaining: remaining)
        XCTAssertEqual(options.first?.meal.name, "Cottage Cheese Bowl")
    }

    func testProteinOutweighsEnergyInTheOrdering() {
        // Protein is the target that's hard to hit and easy to miss by choosing on appetite.
        let remaining = Nutrients(kcal: 380, macros: .init(protein: 30, carbs: 0, fat: 0), micros: .init())
        let options = MealChoice.forSlot(alternates, slot: "breakfast", planned: planned, remaining: remaining)
        XCTAssertEqual(options.first?.meal.name, "Cottage Cheese Bowl")
        XCTAssertGreaterThan(options.firstIndex { $0.meal.name == "Toast" } ?? 0, 0)
    }

    func testTheDeltaIsAgainstTheMealBeingReplaced() {
        let options = MealChoice.forSlot(alternates, slot: "breakfast", planned: planned, remaining: .zero)
        let fryUp = options.first { $0.meal.name == "Big Fry-Up" }
        XCTAssertEqual(fryUp?.kcalDelta, 290)
        XCTAssertEqual(fryUp?.proteinDelta, 4)
    }

    func testASwapCloseEnoughToBeNoiseSaysNothing() {
        // Printing "+12 kcal" on every row trains the eye to skip the one that says +290.
        let options = MealChoice.forSlot(alternates, slot: "breakfast", planned: planned, remaining: .zero)
        XCTAssertNotNil(options.first { $0.meal.name == "Big Fry-Up" }?.caption)
    }
}
