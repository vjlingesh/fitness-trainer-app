import SwiftData
import XCTest
@testable import FitnessTrainer

/// Set correction, PR lookup, manual-weight formatting, and the overload suggestion —
/// the pieces added for the "log a workout" feedback round.
@MainActor
final class WorkoutFixesTests: XCTestCase {

    private func store() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(versionedSchema: CurrentSchema.self),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    private let noon = Date(timeIntervalSince1970: 1_785_931_200)   // 2026-08-04 12:00 UTC

    // MARK: - updateSet

    func testUpdatingASetCorrectsWeightAndRepsInPlace() throws {
        let context = try store()
        let set = SetLog(
            sessionID: UUID(), exerciseID: "bench", exerciseName: "Bench",
            setIndex: 2, weight: 135, reps: 8, date: noon
        )
        context.insert(set)

        LogStore.updateSet(set, weight: 140, reps: 6, in: context)

        XCTAssertEqual(set.weight, 140)
        XCTAssertEqual(set.reps, 6)
        XCTAssertEqual(set.setIndex, 2, "a correction must not reorder the set")
        XCTAssertEqual(set.date, noon, "a correction must not move the set to another day")
    }

    // MARK: - personalRecord

    func testPersonalRecordIsTheHeaviestSetAcrossAllSessions() {
        let sessionA = UUID()
        let sessionB = UUID()
        let sets = [
            SetLog(
                sessionID: sessionA, exerciseID: "squat", exerciseName: "Squat",
                setIndex: 1, weight: 185, reps: 5, date: noon
            ),
            SetLog(
                sessionID: sessionB, exerciseID: "squat", exerciseName: "Squat",
                setIndex: 1, weight: 205, reps: 3, date: noon.addingTimeInterval(7 * 86_400)
            ),
            SetLog(
                sessionID: sessionB, exerciseID: "squat", exerciseName: "Squat",
                setIndex: 2, weight: 205, reps: 5, date: noon.addingTimeInterval(7 * 86_400)
            ),
            SetLog(
                sessionID: sessionA, exerciseID: "deadlift", exerciseName: "Deadlift",
                setIndex: 1, weight: 315, reps: 3, date: noon
            ),
        ]

        let pr = LogStore.personalRecord(sets, exerciseID: "squat", loadType: .weight)

        XCTAssertEqual(pr?.weight, 205)
        XCTAssertEqual(pr?.reps, 5, "same weight, more reps wins the tie")
    }

    func testPersonalRecordIsNilWithNoHistory() {
        XCTAssertNil(LogStore.personalRecord([], exerciseID: "squat", loadType: .weight))
    }

    // MARK: - ExerciseBlock.formatWeight

    func testFormatWeightDropsTheDecimalOnWholeNumbers() {
        XCTAssertEqual(ExerciseBlock.formatWeight(135), "135")
    }

    func testFormatWeightKeepsAFractionForAPlateNotAMultipleOfFive() {
        XCTAssertEqual(ExerciseBlock.formatWeight(32.5), "32.5")
    }

    // MARK: - OverloadSuggestion

    private let body = BodyMap(ignore: [], groups: [
        MuscleGroup(id: "chest", name: "Chest", side: "front", members: ["chest"], recoveryHours: 48),
    ])

    func testSuggestsHoldingWhenStillRecovering() {
        let pr = SetLog(
            sessionID: UUID(), exerciseID: "bench", exerciseName: "Bench",
            setIndex: 1, weight: 135, reps: 8, date: noon
        )
        let suggestion = OverloadSuggestion.suggest(pr: pr, muscles: ["chest"], recovery: ["chest": 0.8])
        XCTAssertTrue(suggestion.contains("135"), "should reference the PR, not invent a new number")
        XCTAssertTrue(suggestion.lowercased().contains("recover"))
    }

    func testSuggestsProgressingWhenRecovered() {
        let pr = SetLog(
            sessionID: UUID(), exerciseID: "bench", exerciseName: "Bench",
            setIndex: 1, weight: 135, reps: 8, date: noon
        )
        let suggestion = OverloadSuggestion.suggest(pr: pr, muscles: ["chest"], recovery: ["chest": 0.1])
        XCTAssertTrue(suggestion.contains("140"), "recovered should offer the +5 step")
    }

    func testSuggestsNothingPrescriptiveWithNoPR() {
        let suggestion = OverloadSuggestion.suggest(pr: nil, muscles: ["chest"], recovery: [:])
        XCTAssertFalse(suggestion.contains("135"))
    }

    // MARK: - Heat regression: a session logged after the tab was last opened must still heat

    func testHeatDoesNotDropASessionLoggedAfterAStaleNowReading() {
        let stale = noon                              // BodyView's old cached `today`
        let loggedLater = noon.addingTimeInterval(3600) // set logged an hour after that read
        let record = TrainingRecord(date: loggedLater, muscles: ["chest"])

        // The bug: computing heat with the stale clock as `now` treats the later record as a
        // future stamp and MuscleHeat's `elapsedHours >= 0` guard drops it.
        let withStaleNow = MuscleHeat.heat(records: [record], body: body, now: stale)
        XCTAssertEqual(withStaleNow["chest"], nil, "documents the bug MuscleHeat would show given a stale now")

        // The fix in BodyView is to always pass a fresh `now`, never a cached one.
        let withFreshNow = MuscleHeat.heat(records: [record], body: body, now: loggedLater.addingTimeInterval(60))
        XCTAssertGreaterThan(withFreshNow["chest"] ?? 0, 0.99, "a minute-old session should read as nearly full heat")
    }
}
