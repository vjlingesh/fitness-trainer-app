import SwiftData
import XCTest
@testable import FitnessTrainer

/// The week as a circle rather than a grid: which session comes next when one was missed,
/// and why the body map is what decides.
final class RotationTests: XCTestCase {

    // MARK: - Fixtures

    private func slot(
        _ title: String,
        kind: String = "strength",
        muscles: [String],
        exercises: [String] = [],
        time: String = ""
    ) -> Slot {
        Slot(
            kind: kind, title: title, timeOfDay: "AM", time: time,
            detail: "", optional: false, muscles: muscles, exerciseIds: exercises,
            warmupIds: [], cooldownIds: [],
            creditsExposure: kind == "strength" || kind == "class" || !exercises.isEmpty,
            ref: ""
        )
    }

    private func exercise(_ id: String, muscles: [String], pattern: String) -> Exercise {
        Exercise(
            id: id, name: id, muscles: muscles, pattern: pattern,
            gym: "gym", home: "home", prehabFor: [], homeEquipment: [], notes: ""
        )
    }

    private var catalog: [String: Exercise] {
        let all = [
            exercise("rdl", muscles: ["hamstrings", "glutes"], pattern: "hinge"),
            exercise("hip_thrust", muscles: ["glutes"], pattern: "hinge"),
            exercise("pullup", muscles: ["lats", "mid_back"], pattern: "pull"),
            exercise("row", muscles: ["mid_back", "lats"], pattern: "pull"),
            exercise("bench", muscles: ["chest", "triceps"], pattern: "push"),
        ]
        return Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    }

    /// Mon lower, Tue yin only, Wed upper, Thu prehab (mobility, but names exercises), Fri
    /// nothing, Sat a booked class at a clock time, Sun rest.
    private var phase: Phase {
        let days = [
            DayTemplate(day: "Mon", slots: [
                slot("Lower A", muscles: ["hamstrings", "glutes"], exercises: ["rdl", "hip_thrust"]),
            ]),
            DayTemplate(day: "Tue", slots: [
                slot("Yin Splits", kind: "mobility", muscles: ["hamstrings", "glutes"]),
            ]),
            DayTemplate(day: "Wed", slots: [
                slot("Upper A", muscles: ["lats", "mid_back"], exercises: ["pullup", "row"]),
            ]),
            DayTemplate(day: "Thu", slots: [
                slot("Prehab", kind: "mobility", muscles: ["chest", "triceps"], exercises: ["bench"]),
            ]),
            DayTemplate(day: "Fri", slots: []),
            DayTemplate(day: "Sat", slots: [
                slot("We Build", kind: "class", muscles: ["glutes", "core"], time: "13:40"),
            ]),
            DayTemplate(day: "Sun", slots: [slot("Rest", kind: "rest", muscles: [])]),
        ]
        var targets: [String: Int] = [:]
        for day in days {
            for slot in day.slots where slot.creditsExposure {
                for muscle in slot.muscles { targets[muscle, default: 0] += 1 }
            }
        }
        return Phase(
            id: "test", name: "Test", when: "now", startsOn: "2026-01-01",
            summary: "", week: days, muscleTargets: targets, gymOpen: true, rooms: [],
            deficitKcal: 250
        )
    }

    /// Monday 2026-08-03 through Sunday 2026-08-09.
    private func day(_ weekday: String) -> Date {
        let offset = PlanDates.weekOrder.firstIndex(of: weekday) ?? 0
        var components = DateComponents(year: 2026, month: 8, day: 3 + offset)
        components.hour = 9
        return Calendar.current.date(from: components)!
    }

    private func pick(
        _ weekday: String,
        completed: Set<String> = [],
        deficit: [String: Int] = [:],
        recovery: [String: Double] = [:]
    ) -> Rotation.Pick? {
        Rotation.pick(
            phase: phase, exercises: catalog, completed: completed,
            deficit: deficit, recovery: recovery, todayKey: weekday
        )
    }

    // MARK: - What is in the ring

    func testABookedClassIsNotInTheRotation() {
        let titles = Rotation.movable(in: phase).map(\.slot.title)
        XCTAssertFalse(titles.contains("We Build"), "a class at 13:40 cannot roll to another day")
        XCTAssertEqual(titles, ["Lower A", "Upper A", "Prehab"])
    }

    func testAClassWithNoTimeIsStillNotInTheRotation() {
        // The belt to the `time:` brace. A catalog edit that dropped a class's time must
        // not quietly make it rollable.
        let untimed = slot("Untimed Class", kind: "class", muscles: ["glutes"])
        XCTAssertFalse(untimed.isMovable)
    }

    func testAMobilitySlotNamingExercisesIsInTheRotation() {
        // `creditsExposure` is true for a mobility slot with exercise ids — the shoulder
        // prehab day — and it is movable, so it takes a place in the ring.
        XCTAssertTrue(Rotation.movable(in: phase).map(\.slot.title).contains("Prehab"))
    }

    // MARK: - The circle

    func testAFullSweepReopensTheSet() {
        let all: Set<String> = ["Lower A", "Upper A", "Prehab"]
        XCTAssertEqual(Rotation.pending(in: phase, completed: all).count, 3,
                       "every session done means the ring wraps, not that nothing is left")
    }

    func testACompletedSessionDropsOutOfThePendingSet() {
        let pending = Rotation.pending(in: phase, completed: ["Lower A"]).map(\.slot.title)
        XCTAssertEqual(pending, ["Upper A", "Prehab"])
    }

    // MARK: - Heat decides

    func testAMissedLowerDayDoesNotComeBackTheDayAfterYin() {
        // Monday's lower day was missed and Yin for Splits was done instead. Splits logs as
        // mobility, so hamstrings and glutes carry partial debt on Tuesday. The upper day
        // is the one that should be offered — this is the case the whole feature is for.
        let chosen = pick(
            "Tue",
            recovery: ["hamstrings": 0.6, "glutes": 0.6, "lats": 0, "mid_back": 0]
        )
        XCTAssertEqual(chosen?.slot.title, "Upper A")
        XCTAssertTrue(chosen?.isRolled ?? false)
        XCTAssertTrue(chosen?.reason.contains("Rolled from Wed") ?? false, chosen?.reason ?? "nil")
    }

    func testTheMissedSessionComesBackOnceItsMusclesCool() {
        // Driven through the engine, because the deficit is the half of the score the
        // engine computes. Thursday's own session is done, so the owed leg day returns.
        let session = AdaptiveEngine.session(
            for: day("Thu"), phase: phase, exercises: catalog, history: [],
            recovery: ["hamstrings": 0, "glutes": 0], completed: ["Upper A", "Prehab"]
        )
        XCTAssertEqual(session.slot?.title, "Lower A", "the legs recovered, so the owed leg day returns")
    }

    func testTodaysOwnSessionWinsAfterAGapWhenNothingIsMoreBehind() {
        // The bug that made every return from a break open on Monday's lower day: today's
        // own session was not yet "owed", so every earlier session outscored it and the
        // template order handed it to Monday. Nothing done all week, Thursday: each session
        // is one exposure behind, so the tie goes to today.
        let session = AdaptiveEngine.session(
            for: day("Thu"), phase: phase, exercises: catalog, history: [],
            recovery: [:], completed: []
        )
        XCTAssertEqual(session.slot?.title, "Prehab")
    }

    // MARK: - The user's choice

    func testAChosenSessionReplacesTheRotationsPick() {
        let session = AdaptiveEngine.session(
            for: day("Thu"), phase: phase, exercises: catalog, history: [],
            recovery: [:], completed: [], chosen: "Upper A"
        )
        XCTAssertEqual(session.slot?.title, "Upper A")
        XCTAssertTrue(session.reason.contains("You picked"), session.reason)
        XCTAssertFalse(session.isOptionalOffer)
    }

    func testAChosenSessionIsHonouredEvenWhenItsMusclesAreHot() {
        // The rotation would never offer it, but the person standing in the gym decides.
        let session = AdaptiveEngine.session(
            for: day("Thu"), phase: phase, exercises: catalog, history: [],
            recovery: ["lats": 0.95, "mid_back": 0.95], completed: ["Upper A"], chosen: "Upper A"
        )
        XCTAssertEqual(session.slot?.title, "Upper A")
    }

    func testAChosenSessionReplacesABookingToo() {
        let session = AdaptiveEngine.session(
            for: day("Sat"), phase: phase, exercises: catalog, history: [],
            recovery: [:], completed: [], chosen: "Lower A"
        )
        XCTAssertEqual(session.slot?.title, "Lower A")
    }

    func testAChosenTitleOutsideTheRingIsIgnored() {
        // A choice from another phase, or a renamed session, must not blank the day.
        let session = AdaptiveEngine.session(
            for: day("Wed"), phase: phase, exercises: catalog, history: [],
            recovery: [:], completed: [], chosen: "Gone From The Plan"
        )
        XCTAssertEqual(session.slot?.title, "Upper A")
    }

    func testAChoiceOnlyLastsForTheDayItWasMade() {
        let thu = day("Thu")
        let fri = day("Fri")
        let stored = SessionChoice.encode("Upper A", on: thu)
        XCTAssertEqual(SessionChoice.active(stored: stored, today: thu), "Upper A")
        XCTAssertNil(SessionChoice.active(stored: stored, today: fri))
        XCTAssertNil(SessionChoice.active(stored: "", today: thu))
        XCTAssertEqual(
            SessionChoice.active(stored: SessionChoice.encode("Lower B | Quad", on: thu), today: thu),
            "Lower B | Quad", "a title containing the separator survives"
        )
    }

    func testNoDeficitMeansNoRollEvenWhenAnEarlierSessionIsPending() {
        // The same Thursday with the deficit paid down: Lower A is still pending, but there
        // is no argument for it over the day's own work, so the day's own work stands.
        let chosen = pick("Thu", completed: ["Upper A"])
        XCTAssertEqual(chosen?.slot.title, "Prehab")
        XCTAssertFalse(chosen?.isRolled ?? true)
    }

    func testAnOnPlanDayDoesNotRoll() {
        // Nothing behind, nothing hot: every candidate scores the same, and in that week
        // the answer must be "do what today says" rather than whichever sorts first.
        let chosen = pick("Wed", completed: ["Lower A"])
        XCTAssertEqual(chosen?.slot.title, "Upper A")
        XCTAssertFalse(chosen?.isRolled ?? true)
        XCTAssertEqual(chosen?.reason, "")
    }

    func testTodayWinsATieAgainstAnEarlierSession() {
        // Monday, nothing done and nothing hot. Lower A is both today's and first in the
        // template, so this only proves the tie-break does not misfire; the real guard is
        // the Wednesday case above.
        XCTAssertEqual(pick("Mon")?.slot.title, "Lower A")
        XCTAssertFalse(pick("Mon")?.isRolled ?? true)
    }

    func testADeficitOutweighsASmallAmountOfHeat() {
        // Recovery discounts, it does not veto: two exposures behind at a third recovered
        // beats a fresh session with nothing owed.
        let chosen = pick(
            "Thu",
            deficit: ["hamstrings": 2, "glutes": 2],
            recovery: ["hamstrings": 0.3, "glutes": 0.3]
        )
        XCTAssertEqual(chosen?.slot.title, "Lower A")
    }

    func testNothingIsOfferedWhenEveryPendingSessionIsStillHot() {
        let hot = ["hamstrings": 0.9, "glutes": 0.9, "lats": 0.9, "mid_back": 0.9,
                   "chest": 0.9, "triceps": 0.9]
        XCTAssertNil(pick("Tue", recovery: hot))
        XCTAssertTrue(
            Rotation.restingReason(phase: phase, exercises: catalog, completed: [])
                .contains("still recovering")
        )
    }

    func testScoreIsAMeanSoAWideSessionDoesNotWinOnBreadthAlone() {
        let wide = Rotation.Candidate(
            slot: slot("Wide", muscles: ["a", "b", "c", "d", "e", "f"]), dayKey: "Mon"
        )
        let sharp = Rotation.Candidate(slot: slot("Sharp", muscles: ["a"]), dayKey: "Mon")
        XCTAssertEqual(
            Rotation.score(wide, exercises: catalog, deficit: [:], recovery: [:]),
            Rotation.score(sharp, exercises: catalog, deficit: [:], recovery: [:]),
            accuracy: 0.0001,
            "six muscles at nothing owed is worth the same per muscle as one"
        )
    }

    // MARK: - Through the engine

    func testTheEngineOffersARolledSessionOnAMobilityDay() {
        let session = AdaptiveEngine.session(
            for: day("Tue"), phase: phase, exercises: catalog, history: [],
            recovery: ["hamstrings": 0.9, "glutes": 0.9], completed: []
        )
        XCTAssertEqual(session.slot?.title, "Upper A")
        XCTAssertTrue(session.isOptionalOffer, "a day that planned no session gets an offer, not an order")
        XCTAssertTrue(session.slot?.optional ?? false)
        XCTAssertFalse(session.exercises.isEmpty)
    }

    func testTheEngineLeavesABookedClassAlone() {
        // Saturday is a booking. Even with everything behind and the class's own muscles
        // hot, it stands — it is a place in a room at a time.
        let session = AdaptiveEngine.session(
            for: day("Sat"), phase: phase, exercises: catalog, history: [],
            recovery: ["glutes": 0.9, "core": 0.9], completed: []
        )
        XCTAssertEqual(session.slot?.title, "We Build")
        XCTAssertFalse(session.isSwap)
    }

    func testTheEngineReplacesTheDaysOwnSessionWithTheOneThatIsOwed() {
        // Wednesday plans Upper A, but the upper muscles were hammered yesterday and the
        // legs are owed and cold.
        let session = AdaptiveEngine.session(
            for: day("Wed"), phase: phase, exercises: catalog, history: [],
            recovery: ["lats": 0.9, "mid_back": 0.9], completed: []
        )
        XCTAssertEqual(session.slot?.title, "Lower A")
        XCTAssertFalse(session.isOptionalOffer, "the day planned a session, so this is still the day's work")
    }

    func testARestDayStandsWhenTheWeekWasTrained() {
        // Everything the template asked for actually happened, so Sunday is rest — the
        // rotation having wrapped is not on its own a reason to train.
        let history = [
            TrainingRecord(date: day("Mon"), muscles: ["hamstrings", "glutes"]),
            TrainingRecord(date: day("Wed"), muscles: ["lats", "mid_back"]),
            TrainingRecord(date: day("Thu"), muscles: ["chest", "triceps"]),
            TrainingRecord(date: day("Sat"), muscles: ["glutes", "core"]),
        ]
        let session = AdaptiveEngine.session(
            for: day("Sun"), phase: phase, exercises: catalog, history: history, completed: []
        )
        XCTAssertEqual(session.slot?.title, "Rest")
        XCTAssertTrue(session.exercises.isEmpty, "rest is the work unless something is properly behind")
    }

    func testARestDayOffersTheOwedSessionRatherThanAnInventedOne() {
        // A week where nothing happened leaves glutes two exposures behind, which is the
        // existing rest-day interrupt threshold. What changes under rotation is *what* is
        // offered: a session the plan actually contains, warm-up and cool-down included,
        // rather than an exercise list assembled on the spot.
        let session = AdaptiveEngine.session(
            for: day("Sun"), phase: phase, exercises: catalog, history: [],
            recovery: [:], completed: []
        )
        XCTAssertEqual(session.slot?.title, "Lower A")
        XCTAssertTrue(session.isOptionalOffer, "a rest day is never an obligation")
        XCTAssertTrue(session.reason.contains("behind"), session.reason)
    }

    // MARK: - Marking a session done after the fact

    @MainActor
    func testASessionMarkedDoneWithNoSetsStillHeatsTheMapAndClearsTheRing() throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: CurrentSchema.self),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)

        // What "Did this already" writes: done, the session's own kind and muscles, no sets.
        let log = LogStore.session(
            for: day("Mon"), title: "Lower A", kind: "strength",
            muscles: ["hamstrings", "glutes"],
            reason: "Marked done after the fact — no sets recorded.",
            in: context
        )
        log?.done = true
        try context.save()

        let records = SessionResolver.loadHistory(
            from: [log!], sets: [], exercises: catalog, since: day("Mon").addingTimeInterval(-86_400)
        )
        XCTAssertEqual(records.count, 1, "a row with no sets falls back to its stored muscle list")
        XCTAssertEqual(Set(records[0].muscles), ["hamstrings", "glutes"])

        // And the ring moves on: Lower A is no longer pending.
        XCTAssertFalse(
            Rotation.pending(in: phase, completed: ["Lower A"]).map(\.slot.title).contains("Lower A")
        )
    }
}
