import XCTest
@testable import FitnessTrainer

/// FT-016 — fitting a session to the minutes available.
///
/// The load-bearing test here is `testUnboxedRebuildIsUnchanged`. Everything else adds
/// behaviour; that one pins the promise that adding a time box changed nothing for the
/// sessions that don't use it.
///
/// Spec: design note 2026-08-31-time-boxed-workout-design.md
final class TimeBoxTests: XCTestCase {

    // MARK: - Fixtures

    private func exercise(
        _ id: String,
        muscles: [String],
        pattern: String = "hinge",
        prehabFor: [String] = []
    ) -> Exercise {
        Exercise(
            id: id, name: id, muscles: muscles, pattern: pattern,
            gym: "gym", home: "home", prehabFor: prehabFor, homeEquipment: [], notes: ""
        )
    }

    /// Six candidates, deliberately more than any tight box can hold.
    private var catalog: [String: Exercise] {
        let all = [
            exercise("a_hinge", muscles: ["hamstrings", "glutes"]),
            exercise("b_push", muscles: ["chest"], pattern: "push"),
            exercise("c_pull", muscles: ["lats"], pattern: "pull"),
            exercise("d_squat", muscles: ["quads"], pattern: "squat"),
            exercise("e_curl", muscles: ["biceps"], pattern: "pull"),
            exercise("f_calf", muscles: ["calves"], pattern: "squat"),
        ]
        return Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    }

    // MARK: - TimeBox arithmetic

    func testCountDividesRemainingMinutes() {
        // 38 - 8 overhead = 30, / 6 = 5
        XCTAssertEqual(TimeBox.exerciseCount(forMinutes: 38), 5)
        // 30 - 8 = 22, / 6 = 3 (integer division, rounds down: never promise more than fits)
        XCTAssertEqual(TimeBox.exerciseCount(forMinutes: 30), 3)
    }

    func testCountClampsToFloorWhenTheBoxIsTiny() {
        // A ten-minute box computes zero. Zero reads on screen as "no session" rather than
        // "here are the two things worth doing", which is the wrong answer.
        // The literal, not `TimeBox.floorExercises` — asserting against the constant makes
        // the test move with any change to it, so it could never fail.
        XCTAssertEqual(TimeBox.exerciseCount(forMinutes: 10), 2)
        XCTAssertEqual(TimeBox.exerciseCount(forMinutes: 0), 2)
    }

    func testCountClampsToMaxExercises() {
        // A time box can shorten a session. It must never inflate one.
        XCTAssertEqual(TimeBox.exerciseCount(forMinutes: 600), AdaptiveEngine.maxExercises)
    }

    // MARK: - The regression lock

    func testUnboxedRebuildIsUnchanged() {
        let deficit = ["hamstrings": 2, "chest": 1, "lats": 1]
        let planned = [catalog["a_hinge"]!, catalog["b_push"]!]
        let out = AdaptiveEngine.rebuild(
            keeping: planned, deficit: deficit, exercises: catalog
        )
        // The exact list, not a count: this is the lock that says adding a time box changed
        // nothing for sessions that don't use one.
        //
        // Three, not `minExercises` (5), and that is the existing engine rather than a
        // time-box effect — the loop stops early once nothing scores above zero. The two
        // planned exercises cover hamstrings and chest, c_pull covers the last of the
        // deficit, and the remaining three candidates are worth nothing to today.
        XCTAssertEqual(out.map(\.id), ["a_hinge", "b_push", "c_pull"])
    }

    // MARK: - Trimming

    func testBoxTrimsBelowMinExercises() {
        let deficit = ["hamstrings": 2, "chest": 1, "lats": 1]
        let planned = [catalog["a_hinge"]!, catalog["b_push"]!]
        let out = AdaptiveEngine.rebuild(
            keeping: planned, deficit: deficit, exercises: catalog, timeBudget: 20
        )
        // 20 - 8 = 12, / 6 = 2. `minExercises` (5) does not floor a time box.
        XCTAssertEqual(out.count, 2)
    }

    func testPrehabSurvivesATightBox() {
        let prehab = exercise(
            "z_cuff", muscles: ["rotator_cuff"], pattern: "prehab", prehabFor: ["shoulder"]
        )
        var withPrehab = catalog
        withPrehab[prehab.id] = prehab
        let out = AdaptiveEngine.rebuild(
            keeping: [prehab, withPrehab["b_push"]!, withPrehab["c_pull"]!],
            deficit: ["chest": 2, "lats": 2],
            exercises: withPrehab,
            timeBudget: 20
        )
        XCTAssertTrue(out.contains { $0.id == "z_cuff" })
    }

    func testProtectedBenchmarkSurvivesATightBox() {
        // e_curl scores zero — biceps is not in the deficit — so without the protection
        // floor it is the first thing dropped.
        let out = AdaptiveEngine.rebuild(
            keeping: [catalog["e_curl"]!, catalog["b_push"]!, catalog["c_pull"]!],
            deficit: ["chest": 2, "lats": 2],
            exercises: catalog,
            timeBudget: 20,
            protected: ["e_curl"]
        )
        XCTAssertTrue(out.contains { $0.id == "e_curl" })
    }

    func testBoxDropsPlannedWorkThatCoversNoDeficit() {
        // The companion to `testProtectedBenchmarkSurvivesATightBox`: with nothing protecting
        // it, e_curl goes. This is what pins the `base > 0` condition on the coverage bonus —
        // without it the bonus hands e_curl a positive score, `score > 0` is true for
        // everything under a box, and the keep-rule silently stops trimming at all.
        let out = AdaptiveEngine.rebuild(
            keeping: [catalog["e_curl"]!, catalog["b_push"]!, catalog["c_pull"]!],
            deficit: ["chest": 2, "lats": 2],
            exercises: catalog,
            timeBudget: 20
        )
        XCTAssertFalse(out.contains { $0.id == "e_curl" })
    }

    // MARK: - Coverage bonus

    func testCoverageBonusPrefersTheCompoundOnlyWhenBoxed() {
        // Both cover `glutes`, one exposure behind. b_hinge also trains hamstrings, which is
        // not in the deficit — free work the bonus is there to notice. Named so the isolation
        // sorts first on id, which is the tie-break an unboxed rebuild would use.
        let hinge = exercise("b_hinge", muscles: ["glutes", "hamstrings"])
        let iso = exercise("a_glute_iso", muscles: ["glutes"])
        let pool = [hinge.id: hinge, iso.id: iso]

        let boxed = AdaptiveEngine.rebuild(
            keeping: [], deficit: ["glutes": 1], exercises: pool, timeBudget: 14
        )
        XCTAssertEqual(boxed.first?.id, "b_hinge")

        // Unboxed the two tie on deficit alone, so the id tie-break wins and the isolation
        // comes first. That is the contrast: the bonus is what reorders them.
        let unboxed = AdaptiveEngine.rebuild(
            keeping: [], deficit: ["glutes": 1], exercises: pool
        )
        XCTAssertEqual(unboxed.first?.id, "a_glute_iso")
    }

    // MARK: - Composition

    func testBoxDoesNotChangeWhichSessionRunsToday() {
        // The box sits downstream of `Rotation.pick`: it changes how a session is built out,
        // never which session the day gets. A thirty-minute Wednesday is still Wednesday's.
        let wednesday = day("Wed")
        let full = AdaptiveEngine.session(
            for: wednesday, phase: phase, exercises: catalog, history: []
        )
        let boxed = AdaptiveEngine.session(
            for: wednesday, phase: phase, exercises: catalog, history: [], timeBudget: 20
        )
        XCTAssertEqual(full.slot?.title, boxed.slot?.title)
        XCTAssertEqual(full.title, boxed.title)
    }

    func testProtectedIdsComeFromBenchmarks() {
        let metrics = Metrics(
            baseline: [:],
            benchmarks: [
                .init(name: "RDL", target: "1.5x", exerciseIds: ["rdl"]),
                .init(name: "Dead hang", target: "60 s", exerciseIds: []),
            ],
            scans: [], rmr: nil, calibration: nil, compGoal: nil
        )
        XCTAssertEqual(metrics.protectedExerciseIds, ["rdl"])
    }

    // MARK: - The per-day preference

    func testStoredBoxExpiresWhenTheDayRollsOver() {
        let monday = day("Mon")
        let tuesday = day("Tue")
        let stored = TimeBoxPreference.dayKey(monday)

        XCTAssertEqual(
            TimeBoxPreference.active(minutes: 30, storedDay: stored, today: monday), 30
        )
        // Yesterday's thirty minutes must not silently shorten today.
        XCTAssertNil(
            TimeBoxPreference.active(minutes: 30, storedDay: stored, today: tuesday)
        )
    }

    func testZeroMinutesMeansNoBox() {
        let monday = day("Mon")
        XCTAssertNil(
            TimeBoxPreference.active(
                minutes: 0, storedDay: TimeBoxPreference.dayKey(monday), today: monday
            )
        )
    }

    // MARK: - Phase fixture

    private func slot(_ title: String, kind: String = "strength", muscles: [String], exercises: [String] = []) -> Slot {
        Slot(
            kind: kind, title: title, timeOfDay: "AM", time: "",
            detail: exercises.joined(separator: ", "), optional: false,
            muscles: muscles, exerciseIds: exercises, warmupIds: [], cooldownIds: [],
            creditsExposure: kind == "strength" || kind == "class", ref: ""
        )
    }

    /// Mon lower, Tue upper, Wed lower, Thu rest, Fri upper, Sat class, Sun rest.
    private var phase: Phase {
        let days = [
            DayTemplate(day: "Mon", slots: [
                slot("Lower A", muscles: ["hamstrings", "glutes"], exercises: ["a_hinge"]),
            ]),
            DayTemplate(day: "Tue", slots: [
                slot("Upper A", muscles: ["lats"], exercises: ["c_pull"]),
            ]),
            DayTemplate(day: "Wed", slots: [
                slot("Lower B", muscles: ["quads"], exercises: ["d_squat"]),
            ]),
            DayTemplate(day: "Thu", slots: [slot("Yin", kind: "mobility", muscles: [])]),
            DayTemplate(day: "Fri", slots: [slot("Upper B", muscles: ["chest"], exercises: ["b_push"])]),
            DayTemplate(day: "Sat", slots: [slot("Class", kind: "class", muscles: ["glutes"])]),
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

    /// A date in a known week: Monday 2026-08-03 through Sunday 2026-08-09.
    private func day(_ weekday: String) -> Date {
        let offsets = ["Mon": 3, "Tue": 4, "Wed": 5, "Thu": 6, "Fri": 7, "Sat": 8, "Sun": 9]
        var components = DateComponents()
        components.year = 2026
        components.month = 8
        components.day = offsets[weekday]!
        components.hour = 9
        return Calendar.current.date(from: components)!
    }
}
