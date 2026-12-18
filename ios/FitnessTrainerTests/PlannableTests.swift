import XCTest
@testable import FitnessTrainer

/// `plannable` — loggable without being prescribable.
///
/// The general gym movements (hack squat, dips, the stepper) exist so a day you felt like
/// doing them can be recorded, not so the app can decide a session should contain them.
/// Everything in the catalog is otherwise fair game: `AdaptiveEngine.rebuild` builds its pool
/// from every exercise except `cardio` and `mobility`.
///
/// The two tests that matter here are a matched pair, and they are what stops either rule
/// being "tidied up" into the other: the engine must never pick an unplannable movement, and
/// a pin must still resolve one.
final class PlannableTests: XCTestCase {

    private func exercise(
        _ id: String,
        muscles: [String],
        pattern: String,
        plannable: Bool = true
    ) -> Exercise {
        var out = Exercise(
            id: id, name: id, muscles: muscles, pattern: pattern,
            gym: "gym", home: "home", prehabFor: [], homeEquipment: [], notes: ""
        )
        out.plannable = plannable
        return out
    }

    // MARK: - The engine may not pick it

    func testAnUnplannableExerciseIsNeverSwappedIn() {
        // Rigged so the unplannable movement is the single best answer available: it is the
        // only thing in the catalog that touches the muscle we are most behind on. If the
        // filter is missing, this is exactly what rebuild returns.
        let catalog = [
            exercise("rdl", muscles: ["hamstrings"], pattern: "hinge"),
            exercise("hack_squat", muscles: ["quads"], pattern: "squat", plannable: false),
        ]
        let byID = Dictionary(uniqueKeysWithValues: catalog.map { ($0.id, $0) })

        let rebuilt = AdaptiveEngine.rebuild(
            keeping: [],
            deficit: ["quads": 99, "hamstrings": 1],
            exercises: byID
        )

        XCTAssertFalse(rebuilt.contains { $0.id == "hack_squat" }, "the engine prescribed general gym work")
        XCTAssertTrue(rebuilt.contains { $0.id == "rdl" }, "it should still fill the session from what it may use")
    }

    func testAPlannedUnplannableExerciseIsNotInventedIntoTheSession() {
        // `keeping:` is the planned list, which the loader guarantees never holds one of
        // these. Belt and braces: even handed one directly, nothing about it should be
        // treated as swap-pool material for a later slot.
        let hack = exercise("hack_squat", muscles: ["quads"], pattern: "squat", plannable: false)
        let byID = [hack.id: hack]
        let rebuilt = AdaptiveEngine.rebuild(keeping: [hack], deficit: ["quads": 5], exercises: byID)
        XCTAssertEqual(rebuilt.map(\.id), ["hack_squat"], "a planned exercise is kept, not re-derived")
    }

    // MARK: - But the human may pin it

    @MainActor
    func testAPinnedUnplannableExerciseStillResolves() {
        // The mirror of the test above, and the reason `plannable` lives in AdaptiveEngine
        // rather than in the resolver: a pin is the user choosing that this recurs on a slot.
        // The obvious "consistency" edit — filtering plannable inside extraExercises too —
        // would silently stop every pinned ad-hoc movement appearing, and fails here.
        let hack = exercise("hack_squat", muscles: ["quads"], pattern: "squat", plannable: false)
        let pin = PinnedExercise(slotTitle: "Legs", exerciseID: "hack_squat", exerciseName: "Hack Squat")

        let extras = SessionResolver.extraExercises(
            slotTitle: "Legs",
            sessionID: UUID(),
            planned: [],
            exercises: [hack.id: hack],
            customExercises: [],
            pins: [pin],
            setLogs: []
        )

        XCTAssertEqual(extras.map(\.id), ["hack_squat"])
    }

    // MARK: - The real catalog

    private func loadPlan() throws -> Plan {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("FitnessTrainer/Resources/plan.json")
        return try JSONDecoder().decode(Plan.self, from: Data(contentsOf: url))
    }

    func testTheBundledPlanCarriesGeneralGymWork() throws {
        let plan = try loadPlan()
        let general = plan.exercises.filter { !$0.plannable }
        XCTAssertGreaterThan(general.count, 10, "the general movements should reach the app")
        XCTAssertTrue(general.contains { $0.id == "hack_squat" })
    }

    func testNoSlotNamesAnUnplannableExercise() throws {
        let plan = try loadPlan()
        let unplannable = Set(plan.exercises.filter { !$0.plannable }.map(\.id))
        for phase in plan.phases {
            for day in phase.week {
                for slot in day.slots {
                    let named = Set(slot.exerciseIds + slot.warmupIds + slot.cooldownIds)
                    XCTAssertTrue(
                        named.isDisjoint(with: unplannable),
                        "\(phase.id)/\(day.day)/\(slot.title) schedules general gym work"
                    )
                }
            }
        }
    }

    func testCautionsReachTheApp() throws {
        let plan = try loadPlan()
        XCTAssertTrue(plan.exercises.contains { !$0.caution.isEmpty })
    }
}
