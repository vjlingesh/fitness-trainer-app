import XCTest
@testable import FitnessTrainer

/// Ticking a daily routine warms the map without training anything.
///
/// Those are two different rules reading the same log row, and the feature depends on them
/// disagreeing correctly: the weekly deficit must ignore it, and recovery must not.
final class RoutineHeatTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private let body = BodyMap(
        ignore: [],
        groups: [
            MuscleGroup(
                id: "tibialis", name: "Tibialis", side: "front",
                members: ["tibialis"], recoveryHours: 24
            ),
        ]
    )

    func testAMobilityTickWarmsFarLessThanTrainingTheSameMuscle() {
        let warmed = MuscleHeat.debtByMuscle(
            records: [TrainingRecord(
                date: now, muscles: ["tibialis"],
                intensity: TrainingRecord.intensity(forKind: "mobility")
            )],
            body: body, now: now
        )["tibialis"] ?? 0

        let trained = MuscleHeat.debtByMuscle(
            records: [TrainingRecord(
                date: now, muscles: ["tibialis"],
                intensity: TrainingRecord.intensity(forKind: "strength")
            )],
            body: body, now: now
        )["tibialis"] ?? 0

        XCTAssertGreaterThan(warmed, 0, "a ticked routine should warm the group at all")
        XCTAssertLessThan(warmed, trained, "a routine must not heat like a training session")
        // 0.35 is the mobility intensity. Pinned because "warm, not trained" is the feature.
        XCTAssertEqual(warmed / trained, 0.35, accuracy: 0.001)
    }

    func testARoutineTickNeverCreditsAWeeklyExposure() {
        // The rule that stops a daily habit reading as training. `mobility` is what the
        // routine tick writes, and the deficit engine asks exactly this question.
        let log = SessionLog(
            date: now, slotTitle: "Morning Mobility", kind: "mobility",
            muscles: ["tibialis"], done: true
        )
        XCTAssertFalse(log.countsAsTraining)
        XCTAssertTrue(log.countsAsLoad, "but the map still needs to see it")
    }

    func testARoutineThatWarmsNothingIsNotABug() {
        // Meditation is a routine too. It gets a checkbox because it is worth knowing it was
        // done, and it warms nothing because it warms nothing.
        let log = SessionLog(
            date: now, slotTitle: "Meditate 10 min", kind: "mobility",
            muscles: [], done: true
        )
        XCTAssertFalse(log.countsAsLoad)
    }

    /// Reads the checked-in file directly, so a stale copy in a built bundle can't mask a
    /// catalog change. Same approach as `PlanDecodingTests`.
    private func loadPlan() throws -> Plan {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("FitnessTrainer/Resources/plan.json")
        return try JSONDecoder().decode(Plan.self, from: Data(contentsOf: url))
    }

    func testTheDayShapeCarriesWhatEachRoutineWarms() throws {
        // The catalog half of the feature: a routine with no muscles can never warm anything,
        // however the UI is wired.
        let plan = try loadPlan()
        let routines = plan.dayShape.events.filter { $0.kind == "routine" }
        XCTAssertFalse(routines.isEmpty)

        let morning = routines.first { $0.id == "morning_mobility" }
        XCTAssertNotNil(morning)
        XCTAssertFalse(
            morning?.muscles.isEmpty ?? true,
            "the morning block declares no muscles, so ticking it would warm nothing"
        )

        // Every name has to be one the map knows, or it heats nothing and does so silently.
        let mapped = Set(plan.body.groups.flatMap { $0.members }).union(plan.body.ignore)
        for routine in routines {
            for muscle in routine.muscles {
                XCTAssertTrue(mapped.contains(muscle), "\(routine.id) names unknown '\(muscle)'")
            }
        }
    }
}
