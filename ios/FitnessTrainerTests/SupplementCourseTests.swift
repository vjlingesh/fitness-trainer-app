import XCTest
@testable import FitnessTrainer

/// A course is counted in doses taken, not in dates — so it starts on the first tick, a
/// week away pauses it, and it ends after the last step.
@MainActor
final class SupplementCourseTests: XCTestCase {

    private let course = [
        CourseStep(doses: 28, perWeek: 7),
        CourseStep(doses: 8, perWeek: 4),
        CourseStep(doses: 4, perWeek: 2),
    ]

    /// Monday 2026-10-05 plus `offset` days.
    private func day(_ offset: Int) -> Date {
        var parts = DateComponents()
        parts.year = 2026; parts.month = 10; parts.day = 5
        return Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.date(from: parts)!)!
    }

    private func keys(_ offsets: some Sequence<Int>) -> Set<String> {
        Set(offsets.map { PlanDates.isoDay.string(from: day($0)) })
    }

    private func perWeek(on offset: Int, taken: Set<String>) -> Int? {
        SupplementCourse.perWeek(course, on: day(offset), takenDays: taken)
    }

    func testNothingTakenYetIsTheFirstStep() {
        XCTAssertEqual(perWeek(on: 0, taken: []), 7)
    }

    func testTheStepFollowsDosesTaken() {
        XCTAssertEqual(perWeek(on: 28, taken: keys(0..<27)), 7)
        XCTAssertEqual(perWeek(on: 28, taken: keys(0..<28)), 4)
        XCTAssertEqual(perWeek(on: 50, taken: keys(0..<36)), 2)
    }

    func testTheCourseEndsAfterTheLastStep() {
        XCTAssertNil(perWeek(on: 60, taken: keys(0..<40)))
    }

    /// Ticking the 28th dose today must not flip today's own step under the row.
    func testTodaysTickDoesNotMoveTodaysStep() {
        XCTAssertEqual(perWeek(on: 27, taken: keys(0...27)), 7)
        XCTAssertEqual(perWeek(on: 39, taken: keys(0...39)), 2, "the last dose day is still in the course")
    }

    /// Ten doses, then three weeks travelling: still in the daily step, not tapering.
    func testAGapPausesTheCourseRatherThanSpendingIt() {
        XCTAssertEqual(perWeek(on: 31, taken: keys(0..<10)), 7)
    }

    // MARK: - Through PlanStore, against the real plan

    private func loadPlan() throws -> Plan {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("FitnessTrainer/Resources/plan.json")
        return try JSONDecoder().decode(Plan.self, from: Data(contentsOf: url))
    }

    private func dueIDs(_ store: PlanStore, on offset: Int, taperCourse: Set<String>) -> Set<String> {
        // Another supplement's tick keeps the dictionary non-empty, which is what switches
        // quotas on — an empty one means "the plan's shape", not "nothing taken".
        let ticks = ["creatine": keys([0]), "taper_course": taperCourse]
        return Set(store.supplements(on: day(offset), tickDays: ticks, training: false).map(\.id))
    }

    func testAFinishedCourseIsNeverDueAgain() throws {
        let store = PlanStore(plan: try loadPlan())
        XCTAssertFalse(dueIDs(store, on: 0, taperCourse: keys(-60 ..< -20)).contains("taper_course"))
    }
}
