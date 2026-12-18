import XCTest
@testable import FitnessTrainer

/// One test per condition, both firing and not. The failure this guards against is a condition
/// that quietly never fires: nothing in the app would look wrong, and the movement would simply
/// never be advised against.
final class ExerciseAdvisoryTests: XCTestCase {

    private func exercise(
        id: String = "ohp", muscles: [String] = ["front_delts"], advisories: [Advisory]
    ) -> Exercise {
        Exercise(
            id: id, name: "Overhead press", muscles: muscles, pattern: "push",
            advisories: advisories, gym: "Barbell", home: "Band",
            prehabFor: [], homeEquipment: [], notes: ""
        )
    }

    private func advisory(
        _ when: String, threshold: Double = 0.5, severity: String = "mild",
        withinDays: Int = 7, phases: [String] = [], say: String = "reason"
    ) -> Advisory {
        Advisory(
            when: when, say: say, threshold: threshold, severity: severity,
            withinDays: withinDays, phases: phases
        )
    }

    private func signals(
        recovery: [String: Double] = [:], phaseID: String = "build",
        pain: [String: ExerciseAdvisory.PainSignal] = [:], held: Set<String> = [],
        cycle: String? = nil
    ) -> ExerciseAdvisory.DaySignals {
        .init(recovery: recovery, phaseID: phaseID, pain: pain, held: held, cycle: cycle)
    }

    func testNoAdvisoriesSaysNothing() {
        let ex = exercise(advisories: [])
        XCTAssertTrue(
            ExerciseAdvisory.reasons(for: ex, signals: signals(recovery: ["front_delts": 1])).isEmpty
        )
    }

    func testMuscleHotFiresAtOrAboveThreshold() {
        let ex = exercise(advisories: [advisory("muscle_hot", threshold: 0.6, say: "hot")])
        XCTAssertEqual(
            ExerciseAdvisory.reasons(for: ex, signals: signals(recovery: ["front_delts": 0.6])),
            ["hot"]
        )
        XCTAssertTrue(
            ExerciseAdvisory.reasons(for: ex, signals: signals(recovery: ["front_delts": 0.59])).isEmpty
        )
    }

    func testMuscleHotReadsAnyMuscleTheExerciseNames() {
        let ex = exercise(
            muscles: ["front_delts", "triceps"],
            advisories: [advisory("muscle_hot", threshold: 0.5, say: "hot")]
        )
        XCTAssertEqual(
            ExerciseAdvisory.reasons(for: ex, signals: signals(recovery: ["triceps": 0.9])),
            ["hot"]
        )
    }

    func testPainRecentRespectsSeverityAndWindow() {
        let now = Date.now
        let ex = exercise(advisories: [advisory("pain_recent", severity: "mild", say: "sore")])

        let recentMild = ["ohp": ExerciseAdvisory.PainSignal(
            severity: "mild", date: now.addingTimeInterval(-86_400)
        )]
        XCTAssertEqual(
            ExerciseAdvisory.reasons(for: ex, signals: signals(pain: recentMild), now: now), ["sore"]
        )

        let oldMild = ["ohp": ExerciseAdvisory.PainSignal(
            severity: "mild", date: now.addingTimeInterval(-8 * 86_400)
        )]
        XCTAssertTrue(
            ExerciseAdvisory.reasons(for: ex, signals: signals(pain: oldMild), now: now).isEmpty
        )

        // `none` is a row that was asked and answered fine. It is not an absent row, and it is
        // not a reason to advise against anything.
        let recentNone = ["ohp": ExerciseAdvisory.PainSignal(severity: "none", date: now)]
        XCTAssertTrue(
            ExerciseAdvisory.reasons(for: ex, signals: signals(pain: recentNone), now: now).isEmpty
        )
    }

    func testPainRecentFiresOnASeverityWorseThanTheOneNamed() {
        let now = Date.now
        let ex = exercise(advisories: [advisory("pain_recent", severity: "mild", say: "sore")])
        let sharp = ["ohp": ExerciseAdvisory.PainSignal(severity: "sharp", date: now)]
        XCTAssertEqual(
            ExerciseAdvisory.reasons(for: ex, signals: signals(pain: sharp), now: now), ["sore"]
        )
    }

    func testPainRecentReadsOnlyThisExercisesRows() {
        let now = Date.now
        let ex = exercise(advisories: [advisory("pain_recent", say: "sore")])
        let elsewhere = ["squat": ExerciseAdvisory.PainSignal(severity: "sharp", date: now)]
        XCTAssertTrue(
            ExerciseAdvisory.reasons(for: ex, signals: signals(pain: elsewhere), now: now).isEmpty
        )
    }

    func testLadderHeld() {
        let ex = exercise(advisories: [advisory("ladder_held", say: "held")])
        XCTAssertEqual(ExerciseAdvisory.reasons(for: ex, signals: signals(held: ["ohp"])), ["held"])
        XCTAssertTrue(ExerciseAdvisory.reasons(for: ex, signals: signals(held: ["squat"])).isEmpty)
    }

    func testPhaseIn() {
        let ex = exercise(advisories: [advisory("phase_in", phases: ["deload"], say: "deload")])
        XCTAssertEqual(
            ExerciseAdvisory.reasons(for: ex, signals: signals(phaseID: "deload")), ["deload"]
        )
        XCTAssertTrue(ExerciseAdvisory.reasons(for: ex, signals: signals(phaseID: "build")).isEmpty)
    }

    /// ios has no cycle input, so the condition must be quiet rather than treated as
    /// unmet-and-therefore-firing. The values are droid's `CycleSymptoms` names.
    func testCycleHeavyIsSilentWithoutACycleSignal() {
        let ex = exercise(advisories: [advisory("cycle_heavy", say: "heavy")])
        XCTAssertTrue(ExerciseAdvisory.reasons(for: ex, signals: signals(cycle: nil)).isEmpty)
        XCTAssertEqual(ExerciseAdvisory.reasons(for: ex, signals: signals(cycle: "HEAVY")), ["heavy"])
        XCTAssertEqual(
            ExerciseAdvisory.reasons(for: ex, signals: signals(cycle: "MODERATE")), ["heavy"]
        )
        XCTAssertTrue(ExerciseAdvisory.reasons(for: ex, signals: signals(cycle: "MILD")).isEmpty)
    }

    func testMultipleConditionsReturnMultipleReasonsInCatalogOrder() {
        let ex = exercise(advisories: [
            advisory("muscle_hot", threshold: 0.5, say: "first"),
            advisory("ladder_held", say: "second"),
        ])
        XCTAssertEqual(
            ExerciseAdvisory.reasons(
                for: ex, signals: signals(recovery: ["front_delts": 0.9], held: ["ohp"])
            ),
            ["first", "second"]
        )
    }

    /// A plan.json from a newer catalog than this build. Silence is the safe reading: an
    /// advisory that cannot be evaluated must not become one that always fires.
    func testAnUnknownConditionIsSilentRatherThanACrash() {
        let ex = exercise(advisories: [advisory("body_fat_above", say: "unreadable")])
        XCTAssertTrue(ExerciseAdvisory.reasons(for: ex, signals: signals()).isEmpty)
    }

    /// Two rows for one exercise inside the window: the advisory must read the worse one, or
    /// a mild follow-up quietly cancels a sharp report.
    @MainActor
    func testWorstPainKeepsTheWorstRowPerExercise() {
        let now = Date.now
        let worst = SessionResolver.worstPain([
            (exerciseID: "ohp", severity: "mild", date: now.addingTimeInterval(-3600)),
            (exerciseID: "ohp", severity: "sharp", date: now.addingTimeInterval(-7200)),
            (exerciseID: "squat", severity: "none", date: now),
        ])
        XCTAssertEqual(worst["ohp"]?.severity, "sharp")
        XCTAssertEqual(worst["squat"]?.severity, "none")
    }
}
