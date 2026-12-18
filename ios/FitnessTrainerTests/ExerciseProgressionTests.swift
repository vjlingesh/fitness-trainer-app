import XCTest
@testable import FitnessTrainer

/// The rules that decide whether one exercise has earned a rung, or lost one.
///
/// Every case here is a table of history in and one verdict out — the engine is pure, so a
/// test needs no store, no clock and no SwiftUI.
///
/// Ported case-for-case from `ExerciseProgressionTest.kt` in the Android app. The two
/// engines are deliberate mirrors, so a case that exists there and not here is a divergence,
/// not a simplification.
final class ExerciseProgressionTests: XCTestCase {

    private let singleLegSquat = ProgressionPattern(
        id: "single_leg_squat",
        advanceSessions: 3,
        advanceMinReps: 8,
        advanceMaxPain: PainLog.mild,
        regressMissedSessions: 2,
        regressPainfulSessions: 1
    )

    /// The shoulder shape here: no pain tolerance, and one bad session is enough.
    private let press = ProgressionPattern(
        id: "press",
        advanceSessions: 3,
        advanceMinReps: 10,
        advanceMaxPain: PainLog.none,
        regressMissedSessions: 1,
        regressPainfulSessions: 1
    )

    /// No rep target at all — `SetLog` has no duration column to check a hold against.
    private let isometric = ProgressionPattern(
        id: "isometric_rehab",
        advanceSessions: 3,
        advanceMinReps: nil,
        advanceMaxPain: PainLog.mild,
        regressMissedSessions: nil,
        regressPainfulSessions: 1
    )

    private func exercise(
        _ id: String,
        progressionPattern: String = "",
        ladder: [String] = []
    ) -> Exercise {
        var e = Exercise(
            id: id, name: id, muscles: ["quads"], pattern: "squat",
            gym: "gym", home: "home", prehabFor: [], homeEquipment: [], notes: ""
        )
        e.progressionPattern = progressionPattern
        e.ladder = ladder
        return e
    }

    private lazy var splitSquat = exercise(
        "split_squat",
        progressionPattern: "single_leg_squat",
        ladder: ["split_squat_supported", "split_squat", "split_squat_rfe"]
    )

    /// Sessions are keyed by UUID here, so the tests need stable ones per session number.
    private func session(_ n: Int) -> UUID {
        UUID(uuidString: "00000000-0000-0000-0000-00000000000\(n)")!
    }

    private func day(_ n: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(n) * 86_400) }

    private func set(
        _ n: Int, _ reps: Int, exerciseID: String = "split_squat", on date: Date? = nil
    ) -> SetLog {
        SetLog(
            sessionID: session(n), exerciseID: exerciseID, exerciseName: exerciseID,
            setIndex: 0, weight: 0, reps: reps, date: date ?? day(n)
        )
    }

    private func pain(_ severity: String, on date: Date = .distantPast) -> PainLog {
        PainLog(exerciseID: "split_squat", date: date, severity: severity)
    }

    private func verdict(
        pattern: ProgressionPattern? = nil,
        state: ExerciseProgressState? = nil,
        sets: [SetLog] = [],
        pain: [PainLog] = []
    ) -> ExerciseProgression.Verdict {
        ExerciseProgression.evaluate(
            exercise: splitSquat, pattern: pattern ?? singleLegSquat, state: state,
            recentSets: sets, recentPain: pain
        )
    }

    // MARK: - Advancing

    func testThreeSessionsAtTargetWithNoPainEarnsAnAdvance() {
        XCTAssertEqual(verdict(sets: [set(1, 8), set(2, 8), set(3, 10)]).action, .advance)
    }

    func testSessionsAreCountedNotSets() {
        // Three sets in one session is one session.
        XCTAssertEqual(verdict(sets: [set(1, 8), set(1, 8), set(1, 8)]).action, .hold)
    }

    func testASessionCountsWhenItsBestSetReachesTargetNotItsWorst() {
        // A working set at target after a lighter opener is a session at target.
        XCTAssertEqual(verdict(sets: [set(1, 5), set(1, 9), set(2, 8), set(3, 8)]).action, .advance)
    }

    func testAPatternWithNoRepTargetAdvancesOnSessionCountAlone() {
        let v = verdict(pattern: isometric, sets: [set(1, 0), set(2, 0), set(3, 0)])
        XCTAssertEqual(v.action, .advance)
    }

    func testPainWithinThePatternsToleranceDoesNotBlockAnAdvance() {
        let v = verdict(sets: [set(1, 8), set(2, 8), set(3, 8)], pain: [pain(PainLog.mild)])
        XCTAssertEqual(v.action, .advance)
    }

    func testAlreadyAtTheTopRungNeverProposesAnAdvance() {
        let top = ExerciseProgressState(exerciseID: "split_squat", rung: 2, since: .distantPast)
        XCTAssertEqual(verdict(state: top, sets: [set(1, 8), set(2, 8), set(3, 8)]).action, .hold)
    }

    // MARK: - Regressing

    func testPainWorseThanThePatternToleratesProposesARegress() {
        XCTAssertEqual(verdict(sets: [set(1, 8)], pain: [pain(PainLog.sharp)]).action, .regress)
    }

    func testAPatternToleratingNoPainRegressesOnMild() {
        let v = verdict(pattern: press, sets: [set(1, 10)], pain: [pain(PainLog.mild)])
        XCTAssertEqual(v.action, .regress)
    }

    func testPainOutranksACleanRepCountInTheSameWindow() {
        // Three sessions at target would otherwise advance. It must not.
        let v = verdict(sets: [set(1, 8), set(2, 8), set(3, 8)], pain: [pain(PainLog.sharp)])
        XCTAssertEqual(v.action, .regress)
    }

    func testMissingTheRepTargetEnoughTimesProposesARegress() {
        XCTAssertEqual(verdict(sets: [set(1, 5), set(2, 4)]).action, .regress)
    }

    func testOneMissedSessionIsEnoughOnTheStricterPatterns() {
        XCTAssertEqual(verdict(pattern: press, sets: [set(1, 6)]).action, .regress)
    }

    func testAPatternWithNoRepTargetNeverRegressesOnReps() {
        // Zero reps logged against an isometric is how a hold is recorded, not a failure.
        XCTAssertEqual(verdict(pattern: isometric, sets: [set(1, 0), set(2, 0)]).action, .hold)
    }

    func testAlreadyAtTheBottomRungNeverProposesARegress() {
        let bottom = ExerciseProgressState(exerciseID: "split_squat", rung: 0, since: .distantPast)
        let v = verdict(state: bottom, sets: [set(1, 8)], pain: [pain(PainLog.sharp)])
        XCTAssertEqual(v.action, .hold)
    }

    // MARK: - Holding

    func testNotEnoughSessionsYetHolds() {
        XCTAssertEqual(verdict(sets: [set(1, 8)]).action, .hold)
    }

    func testNoHistoryAtAllHolds() {
        XCTAssertEqual(verdict().action, .hold)
    }

    func testAnExerciseWithNoLadderIsNeverAVerdict() {
        let plain = exercise("farmer_carry", progressionPattern: "single_leg_squat")
        let v = ExerciseProgression.evaluate(
            exercise: plain, pattern: singleLegSquat, state: nil,
            recentSets: [set(1, 8), set(2, 8), set(3, 8)], recentPain: []
        )
        XCTAssertEqual(v.action, .hold)
    }

    // MARK: - The default rung

    func testWithNoStateTheRungIsTheExercisesOwnPlaceInItsLadder() {
        // split_squat is index 1 of three. Defaulting to 0 would silently demote the user.
        XCTAssertEqual(ExerciseProgression.currentRung(splitSquat, state: nil), 1)
    }

    func testAnExerciseAbsentFromItsOwnLadderFallsBackToTheBottom() {
        let odd = exercise("ghost", ladder: ["a", "b"])
        XCTAssertEqual(ExerciseProgression.currentRung(odd, state: nil), 0)
    }

    func testStoredStateWinsOverTheCatalogDefault() {
        let state = ExerciseProgressState(exerciseID: "split_squat", rung: 0, since: .distantPast)
        XCTAssertEqual(ExerciseProgression.currentRung(splitSquat, state: state), 0)
    }

    // MARK: - Session-level verdicts

    private var catalog: [String: Exercise] {
        let all = [
            exercise("split_squat_supported"),
            splitSquat,
            exercise("split_squat_rfe"),
            exercise("farmer_carry"),
        ]
        return Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    }

    private var patterns: [String: ProgressionPattern] { ["single_leg_squat": singleLegSquat] }

    func testWorkOnARungCountsTowardItsAnchorsLadder() {
        // A set is logged against the SUBSTITUTED exercise. If that didn't count toward
        // split_squat's ladder, the ladder could never advance at all.
        let sets = (1...3).map { set($0, 8, exerciseID: "split_squat_supported") }
        let out = ExerciseProgression.verdicts(
            sessionID: session(3), exercises: catalog, patterns: patterns,
            states: [], sets: sets, pain: []
        )
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out.first?.exerciseID, "split_squat")
        XCTAssertEqual(out.first?.action, .advance)
    }

    func testHistoryIsCountedFromTheLastRungChangeNotForever() {
        // Three sessions earned the current rung. They must not immediately earn the next.
        let state = ExerciseProgressState(exerciseID: "split_squat", rung: 1, since: day(10))
        let sets = (1...3).map { set($0, 8, exerciseID: "split_squat_supported") }
            + [set(4, 8, on: day(11))]
        let out = ExerciseProgression.verdicts(
            sessionID: session(4), exercises: catalog, patterns: patterns,
            states: [state], sets: sets, pain: []
        )
        XCTAssertTrue(out.isEmpty)
    }

    func testOnlyLaddersThisSessionActuallyTouchedAreJudged() {
        let sets = [set(1, 8, exerciseID: "farmer_carry"), set(2, 8)]
        let out = ExerciseProgression.verdicts(
            sessionID: session(1), exercises: catalog, patterns: patterns,
            states: [], sets: sets, pain: []
        )
        XCTAssertTrue(out.isEmpty)
    }

    func testAHoldIsNeverSurfaced() {
        let out = ExerciseProgression.verdicts(
            sessionID: session(1), exercises: catalog, patterns: patterns,
            states: [], sets: [set(1, 8)], pain: []
        )
        XCTAssertTrue(out.isEmpty)
    }

    func testAnExerciseWhosePatternIsMissingIsSkippedNotCrashed() {
        let sets = (1...3).map { set($0, 8) }
        let out = ExerciseProgression.verdicts(
            sessionID: session(3), exercises: catalog, patterns: [:],
            states: [], sets: sets, pain: []
        )
        XCTAssertTrue(out.isEmpty)
    }

    // MARK: - When to ask about pain

    func testASessionShortOfTargetIsWorthAskingAbout() {
        let asks = ExerciseProgression.needsPainCheck(
            sessionID: session(1), exercises: catalog, patterns: patterns, sets: [set(1, 5)]
        )
        XCTAssertEqual(asks, ["split_squat"])
    }

    func testASessionAtTargetIsNotAskedAbout() {
        // Asking every session trains the user to dismiss it, and a reflex dismissal is worth less
        // than no prompt at all.
        let asks = ExerciseProgression.needsPainCheck(
            sessionID: session(1), exercises: catalog, patterns: patterns, sets: [set(1, 8)]
        )
        XCTAssertTrue(asks.isEmpty)
    }

    func testTheBestSetDecidesWhetherToAskNotTheWorst() {
        let asks = ExerciseProgression.needsPainCheck(
            sessionID: session(1), exercises: catalog, patterns: patterns,
            sets: [set(1, 4), set(1, 9)]
        )
        XCTAssertTrue(asks.isEmpty)
    }

    func testAPatternWithNoRepTargetIsNeverAskedAbout() {
        let iso = exercise(
            "hold", progressionPattern: "isometric_rehab", ladder: ["hold_easy", "hold"]
        )
        let isoCatalog = Dictionary(
            uniqueKeysWithValues: [iso, exercise("hold_easy")].map { ($0.id, $0) }
        )
        let asks = ExerciseProgression.needsPainCheck(
            sessionID: session(1), exercises: isoCatalog,
            patterns: ["isometric_rehab": isometric],
            sets: [set(1, 0, exerciseID: "hold")]
        )
        XCTAssertTrue(asks.isEmpty)
    }

    func testRungAfterClampsAtBothEnds() {
        let advance = ExerciseProgression.Verdict(
            exerciseID: "split_squat", action: .advance, reason: ""
        )
        let regress = ExerciseProgression.Verdict(
            exerciseID: "split_squat", action: .regress, reason: ""
        )
        XCTAssertEqual(ExerciseProgression.rung(after: advance, from: 2, on: splitSquat), 2)
        XCTAssertEqual(ExerciseProgression.rung(after: regress, from: 0, on: splitSquat), 0)
        XCTAssertEqual(ExerciseProgression.rung(after: advance, from: 1, on: splitSquat), 2)
        XCTAssertEqual(ExerciseProgression.rung(after: regress, from: 1, on: splitSquat), 0)
    }

    // MARK: - Reasons

    func testAnAdvanceSaysHowItWasEarned() {
        let v = verdict(sets: [set(1, 8), set(2, 8), set(3, 8)])
        XCTAssertEqual(v.reason, "Clean and pain-free for 3 sessions.")
    }

    func testARegressSaysWhichSignalTrippedIt() {
        let v = verdict(sets: [set(1, 8)], pain: [pain(PainLog.sharp)])
        XCTAssertEqual(v.reason, "Sharp pain reported. Stepping back is the faster way forward.")
    }
}
