import XCTest
@testable import FitnessTrainer

/// The exercise library's sections: where their order comes from, and what happens to a plan
/// exported before the catalog had groups at all.
///
/// The regression these are shaped against is a sort creeping back in. Section order is
/// authored in `exercise_groups.yaml` — the big movement patterns first, preparation and
/// conditioning last — and it is deliberately not alphabetical, so any local sort silently
/// discards a decision made in the catalog.
final class ExerciseLibraryTests: XCTestCase {

    // MARK: - Fixtures

    private func exercise(_ id: String, group: String, pattern: String = "squat") -> Exercise {
        var out = Exercise(
            id: id, name: id, muscles: ["quads"], pattern: pattern,
            gym: "gym", home: "home", prehabFor: [], homeEquipment: [], notes: ""
        )
        out.group = group
        return out
    }

    /// The checked-in `plan.json`, so a synthetic fixture can't mask what the real catalog
    /// decodes to.
    private func loadPlan() throws -> Plan {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("FitnessTrainer/Resources/plan.json")
        return try JSONDecoder().decode(Plan.self, from: Data(contentsOf: url))
    }

    // MARK: - Order comes off the wire

    func testSectionsFollowDeclaredOrderNotAlphabetical() throws {
        let plan = try loadPlan()
        let titles = plan.librarySections.map(\.title)
        XCTAssertEqual(titles, plan.groups.map(\.label))
        XCTAssertNotEqual(titles, titles.sorted(), "a sort crept back in")
    }

    func testExercisesKeepCatalogOrderWithinASection() throws {
        let plan = try loadPlan()
        let hinge = try XCTUnwrap(plan.librarySections.first { $0.title.hasPrefix("Hinge") })
        let catalogOrder = plan.exercises.filter { $0.group == "hinge" }.map(\.id)
        XCTAssertEqual(hinge.exercises.map(\.id), catalogOrder)
    }

    // MARK: - The real catalog

    func testEveryExerciseAppearsInExactlyOneSection() throws {
        let plan = try loadPlan()
        let listed = plan.librarySections.flatMap { $0.exercises.map(\.id) }
        XCTAssertEqual(listed.count, plan.exercises.count)
        XCTAssertEqual(Set(listed).count, listed.count, "an exercise is listed twice")
    }

    func testGroupingIsFinerThanPattern() throws {
        let plan = try loadPlan()
        XCTAssertGreaterThan(plan.groups.count, Set(plan.exercises.map(\.pattern)).count)
    }

    // MARK: - Edges

    func testAnEmptyGroupRendersNoHeader() throws {
        var plan = try loadPlan()
        plan.groups = [ExerciseGroup(id: "ghost", label: "Ghost")] + plan.groups
        XCTAssertFalse(plan.librarySections.contains { $0.title == "Ghost" })
    }

    func testAPlanWithoutGroupsFallsBackToPattern() throws {
        var plan = try loadPlan()
        plan.groups = []
        let titles = plan.librarySections.map(\.title)
        XCTAssertEqual(titles, Set(plan.exercises.map(\.pattern)).sorted())
    }
}
