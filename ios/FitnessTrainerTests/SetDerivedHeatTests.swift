import XCTest
@testable import FitnessTrainer

/// Heat comes from what was performed, not from what the plan claimed.
///
/// Both halves were found the same morning, from one exported log: a Sunday rest day that
/// was interrupted with five real lifts recorded eighteen sets, and the body map stayed
/// completely cold. The row it wrote carried `kind: "rest"` and `muscles: []`, because both
/// were copied off the rest slot, and the sets themselves were never read by anything.
final class SetDerivedHeatTests: XCTestCase {

    private func exercise(_ id: String, muscles: [String]) -> Exercise {
        Exercise(
            id: id, name: id, muscles: muscles, pattern: "pull",
            gym: "gym", home: "home", prehabFor: [], homeEquipment: [], notes: ""
        )
    }

    private var catalog: [String: Exercise] {
        let all = [
            exercise("chest_supported_row", muscles: ["lats", "mid_back"]),
            exercise("db_bench_neutral", muscles: ["chest", "triceps"]),
            exercise("captains_chair", muscles: ["hip_flexors", "lower_abs"]),
            exercise("tibialis_raise", muscles: ["tibialis"]),
        ]
        return Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    }

    private func body() -> BodyMap {
        BodyMap(
            ignore: [],
            groups: [
                MuscleGroup(id: "lats", name: "Lats", side: "back", members: ["lats"], recoveryHours: 48),
                MuscleGroup(id: "mid_back", name: "Mid Back", side: "back", members: ["mid_back"], recoveryHours: 48),
                MuscleGroup(id: "chest", name: "Chest", side: "front", members: ["chest"], recoveryHours: 48),
                MuscleGroup(id: "triceps", name: "Triceps", side: "back", members: ["triceps"], recoveryHours: 36),
                MuscleGroup(id: "abs", name: "Abs", side: "front", members: ["core", "lower_abs"], recoveryHours: 24),
                MuscleGroup(id: "hip_flexors", name: "Hip Flexors", side: "front",
                            members: ["hip_flexors"], recoveryHours: 36),
                MuscleGroup(id: "tibialis", name: "Tibialis", side: "front",
                            members: ["tibialis"], recoveryHours: 24),
                MuscleGroup(id: "quads", name: "Quads", side: "front", members: ["quads"], recoveryHours: 72),
            ]
        )
    }

    private func sets(_ session: UUID, _ ids: [String], at date: Date) -> [SetLog] {
        ids.enumerated().map { index, id in
            SetLog(sessionID: session, exerciseID: id, exerciseName: id,
                   setIndex: index + 1, weight: 40, reps: 10, date: date)
        }
    }

    // MARK: - The exported bug

    @MainActor
    func testARestDayInterruptedWithRealSetsHeatsTheMusclesItWorked() {
        // Exactly the 2026-08-09 row: done, kind rest, no muscles, eighteen sets.
        let yesterday = Date.now.addingTimeInterval(-12 * 3600)
        let log = SessionLog(
            date: yesterday, slotTitle: "Rest + Recovery", kind: "rest", muscles: [], done: true
        )
        XCTAssertFalse(log.countsAsLoad, "the stored row alone still says nothing — that was the bug")

        let records = SessionResolver.loadHistory(
            from: [log],
            sets: sets(log.id, ["chest_supported_row", "db_bench_neutral", "captains_chair"], at: yesterday),
            exercises: catalog,
            since: yesterday.addingTimeInterval(-86_400)
        )
        let heat = MuscleHeat.heat(records: records, body: body())

        for group in ["lats", "mid_back", "chest", "triceps", "abs", "hip_flexors"] {
            XCTAssertGreaterThan(heat[group] ?? 0, 0, "\(group) was worked and must be warm")
        }
        XCTAssertNil(heat["quads"], "nothing here touched quads")
    }

    @MainActor
    func testASkippedExerciseLeavesItsMuscleCold() {
        // The slot claims tibialis; the sets say the raises never happened.
        let today = Date.now
        let log = SessionLog(
            date: today, slotTitle: "Lower B - Quad/Knee", kind: "strength",
            muscles: ["tibialis", "quads"], done: true
        )
        let records = SessionResolver.loadHistory(
            from: [log],
            sets: sets(log.id, ["db_bench_neutral"], at: today),
            exercises: catalog,
            since: today.addingTimeInterval(-86_400)
        )
        let heat = MuscleHeat.heat(records: records, body: body())

        XCTAssertGreaterThan(heat["chest"] ?? 0, 0, "what was logged is what heats")
        XCTAssertNil(heat["tibialis"], "the raises were skipped; the plan's claim must not stand in")
        XCTAssertNil(heat["quads"])
    }

    @MainActor
    func testASessionWithNoSetsStillFallsBackToItsStoredMuscles() {
        // Classes and ticked mobility slots log nothing set by set — the stored list is all
        // they have, and it must keep working.
        let today = Date.now
        let yin = SessionLog(
            date: today, slotTitle: "Zen Room - We Move | Active Yin for Hips",
            kind: "mobility", muscles: ["hip_flexors"], done: true
        )
        let records = SessionResolver.loadHistory(
            from: [yin], sets: [], exercises: catalog, since: today.addingTimeInterval(-86_400)
        )
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].muscles, ["hip_flexors"])
        XCTAssertEqual(records[0].intensity, 0.35, accuracy: 0.001, "mobility still banks a fraction")
    }

    @MainActor
    func testAnUnfinishedSessionIsIgnoredEvenWithSetsLogged() {
        // Mid-session, sets going in, "Finish session" not yet pressed. Nothing is owed yet.
        let today = Date.now
        let log = SessionLog(
            date: today, slotTitle: "Lower A", kind: "strength", muscles: ["quads"], done: false
        )
        let records = SessionResolver.loadHistory(
            from: [log], sets: sets(log.id, ["db_bench_neutral"], at: today),
            exercises: catalog, since: today.addingTimeInterval(-86_400)
        )
        XCTAssertTrue(records.isEmpty)
    }

    @MainActor
    func testSetsFromAnotherSessionDoNotLeakIn() {
        let today = Date.now
        let mine = SessionLog(
            date: today, slotTitle: "Upper", kind: "strength", muscles: ["chest"], done: true
        )
        let records = SessionResolver.loadHistory(
            from: [mine],
            sets: sets(UUID(), ["captains_chair"], at: today),   // some other session's sets
            exercises: catalog,
            since: today.addingTimeInterval(-86_400)
        )
        XCTAssertEqual(records.first?.muscles, ["chest"], "no sets of its own, so the stored list stands")
    }

    @MainActor
    func testAnUnknownExerciseIDDoesNotBlankTheStoredMuscles() {
        // A set naming an exercise the catalog no longer has must not count as "sets were
        // logged, and they worked nothing".
        let today = Date.now
        let log = SessionLog(
            date: today, slotTitle: "Upper", kind: "strength", muscles: ["chest"], done: true
        )
        let records = SessionResolver.loadHistory(
            from: [log], sets: sets(log.id, ["retired_machine"], at: today),
            exercises: catalog, since: today.addingTimeInterval(-86_400)
        )
        XCTAssertEqual(records.first?.muscles, ["chest"])
    }

    // MARK: - The write side

    private func slot(_ title: String, kind: String, muscles: [String]) -> Slot {
        Slot(
            kind: kind, title: title, timeOfDay: "AM", time: "", detail: "", optional: false,
            muscles: muscles, exerciseIds: [], warmupIds: [], cooldownIds: [],
            creditsExposure: kind == "strength" || kind == "class", ref: ""
        )
    }

    func testAnInterruptedRestDayLogsAsStrengthWithTheMusclesItOffers() {
        let session = AdaptiveEngine.Session(
            slot: slot("Rest + Recovery", kind: "rest", muscles: []),
            exercises: [catalog["chest_supported_row"]!, catalog["db_bench_neutral"]!],
            reason: "Optional: biceps are 2 sessions behind.",
            isSwap: false,
            isOptionalOffer: true
        )

        XCTAssertEqual(session.logKind, "strength", "real lifting, whatever the slot is called")
        XCTAssertEqual(session.logMuscles, ["chest", "lats", "mid_back", "triceps"])
    }

    func testAnUninterruptedRestDayStaysRest() {
        let session = AdaptiveEngine.Session(
            slot: slot("Rest + Recovery", kind: "rest", muscles: []),
            exercises: [], reason: "", isSwap: false, isOptionalOffer: false
        )
        XCTAssertEqual(session.logKind, "rest")
        XCTAssertTrue(session.logMuscles.isEmpty)
    }

    func testAnOrdinarySlotStillLogsItsOwnKindAndMuscles() {
        let session = AdaptiveEngine.Session(
            slot: slot("Lower A", kind: "strength", muscles: ["glutes", "hamstrings"]),
            exercises: [catalog["db_bench_neutral"]!],
            reason: "", isSwap: false, isOptionalOffer: false
        )
        XCTAssertEqual(session.logKind, "strength")
        XCTAssertEqual(session.logMuscles, ["glutes", "hamstrings"],
                       "the slot's declared list wins where it has one")
    }

    /// The body map's only source. Raw debt above 1 must arrive compressed, or the plate
    /// paints one red for two hits and for five.
    func testResolverHeatIsTheGradedValueNotRawDebt() {
        XCTAssertEqual(MuscleHeat.shown(2), 0.7981, accuracy: 0.001)
        XCTAssertLessThan(MuscleHeat.shown(5), 1)
    }
}
