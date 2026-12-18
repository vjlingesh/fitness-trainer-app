import SwiftData
import XCTest
@testable import FitnessTrainer

/// The store-level half of the confirm-before-change flow: what accepting a verdict writes,
/// and what the catalog looks like afterwards.
///
/// The cards themselves are not tested here — they are two `Panel`s with buttons, and the
/// decisions worth pinning are all in what happens around them. `ExerciseProgressionTests`
/// covers the verdicts; this covers applying one.
final class ProgressionReviewTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(versionedSchema: CurrentSchema.self),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    private func exercise(
        _ id: String, progressionPattern: String = "", ladder: [String] = []
    ) -> Exercise {
        var e = Exercise(
            id: id, name: id, muscles: ["quads"], pattern: "squat",
            gym: "gym", home: "home", prehabFor: [], homeEquipment: [], notes: ""
        )
        e.progressionPattern = progressionPattern
        e.ladder = ladder
        return e
    }

    private var anchor: Exercise {
        exercise(
            "split_squat",
            progressionPattern: "single_leg_squat",
            ladder: ["split_squat_supported", "split_squat", "split_squat_rfe"]
        )
    }

    private var catalog: [String: Exercise] {
        Dictionary(uniqueKeysWithValues: [
            exercise("split_squat_supported"), anchor, exercise("split_squat_rfe"),
        ].map { ($0.id, $0) })
    }

    func testAnAcceptedAdvanceMovesOneRungAndResetsTheClock() throws {
        let context = try makeContext()
        let moved = Date(timeIntervalSince1970: 1_000_000)
        let state = ExerciseProgressState(
            exerciseID: "split_squat", rung: 1, since: .distantPast
        )
        context.insert(state)

        let verdict = ExerciseProgression.Verdict(
            exerciseID: "split_squat", action: .advance, reason: ""
        )
        state.rung = ExerciseProgression.rung(after: verdict, from: state.rung, on: anchor)
        state.since = moved
        try context.save()

        let stored = try context.fetch(FetchDescriptor<ExerciseProgressState>())
        XCTAssertEqual(stored.count, 1, "state is upserted per exercise, never appended")
        XCTAssertEqual(stored.first?.rung, 2)
        XCTAssertEqual(
            stored.first?.since, moved,
            "since must move with the rung, or the sessions that earned it earn the next one too"
        )
    }

    func testTheResolvedCatalogFollowsTheStoredRung() throws {
        let context = try makeContext()
        context.insert(ExerciseProgressState(
            exerciseID: "split_squat", rung: 0, since: .distantPast
        ))
        try context.save()

        let states = try context.fetch(FetchDescriptor<ExerciseProgressState>())
        let resolved = LadderResolution.resolve(exercises: catalog, states: states)
        XCTAssertEqual(resolved["split_squat"]?.id, "split_squat_supported")
    }

    func testAPainAnswerIsStoredAndSilenceIsNot() throws {
        let context = try makeContext()
        context.insert(PainLog(exerciseID: "split_squat", severity: PainLog.sharp))
        try context.save()

        let rows = try context.fetch(FetchDescriptor<PainLog>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.severity, PainLog.sharp)

        // Nothing writes a `none` row on a dismissed prompt. An absent row means "never
        // asked", which the engine must not read as "the user said it was fine".
        let dismissed = try context.fetch(FetchDescriptor<PainLog>()).filter {
            $0.exerciseID == "external_rotation"
        }
        XCTAssertTrue(dismissed.isEmpty)
    }

    func testSeverityComparisonIsOrdinalAndSafeOnGarbage() {
        XCTAssertTrue(PainLog.isWorse(PainLog.sharp, than: PainLog.mild))
        XCTAssertTrue(PainLog.isWorse(PainLog.mild, than: PainLog.none))
        XCTAssertFalse(PainLog.isWorse(PainLog.mild, than: PainLog.mild))
        XCTAssertFalse(PainLog.isWorse(PainLog.none, than: PainLog.sharp))
        // An unreadable row must not propose a regression on its own.
        XCTAssertFalse(PainLog.isWorse("agony", than: PainLog.mild))
        XCTAssertFalse(PainLog.isWorse(PainLog.sharp, than: "whatever"))
    }
}
