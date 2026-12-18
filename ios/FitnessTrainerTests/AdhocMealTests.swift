import SwiftData
import XCTest
@testable import FitnessTrainer

/// An ad-hoc row stands in for nothing, so it must never suppress a tick. Filing a street
/// snack under `snack` used to cancel the ticked planned snack and read as a smaller day.
@MainActor
final class AdhocMealTests: XCTestCase {

    private let day = Date(timeIntervalSince1970: 1_785_600_000)

    private func plannedSnack() -> Meal {
        Meal(
            slot: "snack", name: "Greek yogurt + berries", items: [],
            proteinG: 20, kcal: 240,
            nutrients: Nutrients(kcal: 240, protein: 20, carbs: 22, fat: 6, calciumMg: 200)
        )
    }

    private func adhocLog(kcal: Int) -> MealLog {
        MealLog(
            dayKey: PlanDates.isoDay.string(from: day), date: day,
            slot: MealLog.adhocSlot, kcal: kcal, proteinG: 5
        )
    }

    func testAnAdhocRowAddsOnTopOfATickedPlannedMeal() {
        let intake = LogStore.dayNutrients(
            logs: [adhocLog(kcal: 310)],
            ticks: [MealTick(mealID: plannedSnack().id, date: day)],
            planned: [plannedSnack()],
            on: day
        )
        XCTAssertEqual(intake.total.kcal, 550, "240 ticked + 310 extra")
        XCTAssertEqual(intake.adhocCount, 1)
        XCTAssertEqual(intake.tickedCount, 1)
    }

    func testTwoAdhocRowsBothCount() {
        let intake = LogStore.dayNutrients(
            logs: [adhocLog(kcal: 310), adhocLog(kcal: 90)],
            ticks: [], planned: [plannedSnack()], on: day
        )
        XCTAssertEqual(intake.total.kcal, 400)
        XCTAssertEqual(intake.adhocCount, 2)
    }

    func testAPlannedSlotStillSuppressesItsOwnTick() {
        // Unchanged behaviour, pinned: ticking then photographing lunch is the normal
        // order and must not count twice.
        let logged = MealLog(
            dayKey: PlanDates.isoDay.string(from: day), date: day,
            slot: "snack", mealID: plannedSnack().id, kcal: 300
        )
        let intake = LogStore.dayNutrients(
            logs: [logged],
            ticks: [MealTick(mealID: plannedSnack().id, date: day)],
            planned: [plannedSnack()],
            on: day
        )
        XCTAssertEqual(intake.total.kcal, 300, "logged beats its own tick")
        XCTAssertEqual(intake.adhocCount, 0)
    }

    /// `dayNutrients` suppresses a tick by matching the logged row's slot against the
    /// planned meal's slot — no ad-hoc-specific branch. That's only safe because
    /// `MealLog.adhocSlot` can never collide with a real planned slot. This pins the
    /// invariant directly against the checked-in catalog, so reusing "adhoc" for a real
    /// meal slot would fail here rather than silently resurrecting the suppression bug.
    func testAdhocSlotIsNeverAPlannedMealSlot() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("FitnessTrainer/Resources/plan.json")
        let plan = try JSONDecoder().decode(Plan.self, from: Data(contentsOf: url))
        let plannedSlots = Set(plan.nutrition.week.values.flatMap { $0.map(\.slot) })
        XCTAssertFalse(plannedSlots.contains(MealLog.adhocSlot))
    }
}
