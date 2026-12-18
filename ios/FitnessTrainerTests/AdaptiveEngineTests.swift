import XCTest
@testable import FitnessTrainer

/// The engine is a pure function, so these tests drive it directly with fixtures rather
/// than through the store.
final class AdaptiveEngineTests: XCTestCase {

    // MARK: - Fixtures

    private func slot(
        _ title: String,
        kind: String = "strength",
        muscles: [String],
        exercises: [String] = [],
        optional: Bool = false,
        time: String = ""
    ) -> Slot {
        Slot(
            kind: kind,
            title: title,
            timeOfDay: "AM",
            time: time,
            detail: exercises.joined(separator: ", "),
            optional: optional,
            muscles: muscles,
            exerciseIds: exercises,
            warmupIds: [],
            cooldownIds: [],
            creditsExposure: kind == "strength" || kind == "class",
            ref: ""
        )
    }

    private func exercise(_ id: String, muscles: [String], pattern: String, prehab: [String] = []) -> Exercise {
        Exercise(
            id: id, name: id, muscles: muscles, pattern: pattern,
            gym: "gym", home: "home", prehabFor: prehab, homeEquipment: [], notes: ""
        )
    }

    private var catalog: [String: Exercise] {
        let all = [
            exercise("rdl", muscles: ["hamstrings", "glutes"], pattern: "hinge"),
            exercise("hip_thrust", muscles: ["glutes"], pattern: "hinge"),
            exercise("pullup", muscles: ["lats", "mid_back"], pattern: "pull"),
            exercise("row", muscles: ["mid_back", "lats"], pattern: "pull"),
            exercise("goblet_squat", muscles: ["quads", "glutes"], pattern: "squat"),
            exercise("bench", muscles: ["chest", "triceps"], pattern: "push"),
            exercise("plank", muscles: ["core"], pattern: "core"),
            exercise("face_pull", muscles: ["rear_delts"], pattern: "pull", prehab: ["shoulder"]),
            exercise("walk", muscles: ["cardiovascular"], pattern: "cardio"),
        ]
        return Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    }

    /// Mon lower, Tue upper, Wed lower, Thu rest, Fri upper, Sat full, Sun rest.
    private var phase: Phase {
        let days = [
            DayTemplate(day: "Mon", slots: [
                slot("Lower A", muscles: ["hamstrings", "glutes"], exercises: ["rdl", "hip_thrust"]),
            ]),
            DayTemplate(day: "Tue", slots: [
                slot("Upper A", muscles: ["lats", "mid_back"], exercises: ["pullup", "row"]),
            ]),
            DayTemplate(day: "Wed", slots: [
                slot("Lower B", muscles: ["quads", "glutes"], exercises: ["goblet_squat"]),
            ]),
            DayTemplate(day: "Thu", slots: [slot("Yin", kind: "mobility", muscles: [])]),
            DayTemplate(day: "Fri", slots: [slot("Upper B", muscles: ["chest", "triceps"], exercises: ["bench"])]),
            DayTemplate(day: "Sat", slots: [slot("Class", kind: "class", muscles: ["glutes", "core"])]),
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

    // MARK: - Tests

    func testMondayIsTheTemplateWhenNothingIsBehind() {
        let session = AdaptiveEngine.session(for: day("Mon"), phase: phase, exercises: catalog, history: [])
        XCTAssertEqual(session.slot?.title, "Lower A")
        XCTAssertFalse(session.isSwap)
        XCTAssertEqual(session.reason, "")
        XCTAssertEqual(session.exercises.map(\.id), ["rdl", "hip_thrust"])
    }

    func testFullyLoggedWeekProducesNoSwaps() {
        let history = [
            TrainingRecord(date: day("Mon"), muscles: ["hamstrings", "glutes"]),
            TrainingRecord(date: day("Tue"), muscles: ["lats", "mid_back"]),
        ]
        let session = AdaptiveEngine.session(for: day("Wed"), phase: phase, exercises: catalog, history: history)
        XCTAssertFalse(session.isSwap)
        XCTAssertEqual(session.exercises.map(\.id), ["goblet_squat"])
    }

    func testMissingMondayMakesTuesdayCoverThePosteriorChain() {
        // Monday was skipped: hamstrings and glutes are owed. The rotation answers by rolling
        // Monday's own session onto Tuesday, so what has to hold is that the posterior chain
        // gets covered — not that anything was substituted in to do it.
        let session = AdaptiveEngine.session(for: day("Tue"), phase: phase, exercises: catalog, history: [])
        let muscles = Set(session.exercises.flatMap(\.muscles))
        XCTAssertTrue(muscles.contains("hamstrings"), "hamstrings deficit not covered: \(session.exercises.map(\.id))")
        XCTAssertTrue(muscles.contains("glutes"), "glutes deficit not covered: \(session.exercises.map(\.id))")
    }

    func testATrimWithNothingAddedIsNotReportedAsASwap() {
        // Monday rolls onto Tuesday as [rdl, hip_thrust]; rdl alone covers both owed muscles,
        // so hip_thrust is dropped and nothing takes its place. That is a trim, and calling it
        // a swap produced "Swapped in :  behind this week." — a sentence with two holes in it,
        // because both the pattern list and the behind list are built from what was added.
        // Tuesday's own session is done, so Monday's is the one that rolls in.
        let session = AdaptiveEngine.session(
            for: day("Tue"), phase: phase, exercises: catalog, history: [], completed: ["Upper A"]
        )
        XCTAssertEqual(session.exercises.map(\.id), ["rdl"])
        XCTAssertFalse(session.isSwap)
        XCTAssertFalse(session.reason.contains("Swapped in"), "reason was: \(session.reason)")
    }

    func testDeficitsCountOnlyDaysBeforeToday() {
        // On Monday nothing has been missed yet, whatever the week's targets are.
        XCTAssertTrue(AdaptiveEngine.deficits(for: day("Mon"), phase: phase, history: []).isEmpty)
        XCTAssertFalse(AdaptiveEngine.deficits(for: day("Tue"), phase: phase, history: []).isEmpty)
    }

    /// The half of FT-029 that lives on this side. Raised by the FT-019 parity scan: ios
    /// filters `record.date >= weekStart && record.date < date` where `date` carries a time of
    /// day, so a session logged this morning counts against this afternoon's deficit. droid's
    /// twin compares `LocalDate`s, so today's own records never count at all — which tells the user
    /// they are behind on work they have already done, the same category of wrong as showing a
    /// supplement as due after it was taken.
    ///
    /// Nothing on either side pinned this, which is why the two could disagree silently. The
    /// behaviour asserted here is the one droid must be brought to; the Kotlin twin of this
    /// test ships with that fix.
    func testASessionLoggedEarlierTodayAlreadyCountsAgainstTheDeficit() {
        let wednesday = day("Wed")
        let thisMorning = wednesday.addingTimeInterval(-3 * 3600)
        let muscle = AdaptiveEngine.expected(by: wednesday, phase: phase).first { $0.value > 0 }

        let target = try? XCTUnwrap(muscle)
        guard let target else { return }

        let before = AdaptiveEngine.deficits(for: wednesday, phase: phase, history: [])
        XCTAssertEqual(
            before[target.key], target.value,
            "with no history the deficit should be the full expected count"
        )

        let after = AdaptiveEngine.deficits(
            for: wednesday, phase: phase,
            history: [TrainingRecord(date: thisMorning, muscles: [target.key])]
        )
        XCTAssertEqual(
            after[target.key] ?? 0, target.value - 1,
            "a session logged earlier today must reduce today's deficit — it already happened"
        )
    }

    func testHardDayCapStopsPilingOnSessions() {
        let history = ["Mon", "Tue", "Wed", "Thu", "Fri"].map {
            TrainingRecord(date: day($0), muscles: ["glutes"])
        }
        let session = AdaptiveEngine.session(for: day("Sat"), phase: phase, exercises: catalog, history: history)
        XCTAssertTrue(session.exercises.isEmpty)
        XCTAssertTrue(session.isOptionalOffer)
        XCTAssertTrue(session.reason.contains("hard days"))
    }

    func testThreeMissedDaysDoNotExceedTheExerciseCap() {
        // Mon, Tue, Wed all missed; Friday has to make choices, not a marathon.
        let session = AdaptiveEngine.session(for: day("Fri"), phase: phase, exercises: catalog, history: [])
        XCTAssertTrue(session.isSwap)
        XCTAssertLessThanOrEqual(session.exercises.count, AdaptiveEngine.maxExercises)
    }

    func testRestDayOffersButDoesNotForce() {
        // Nothing logged all week: by Sunday several groups are two or more behind.
        let session = AdaptiveEngine.session(for: day("Sun"), phase: phase, exercises: catalog, history: [])
        XCTAssertTrue(session.isOptionalOffer)
        XCTAssertFalse(session.exercises.isEmpty)
        XCTAssertTrue(session.reason.hasPrefix("Optional:"))
    }

    func testRestDayStaysRestWhenTheWeekWentWell() {
        let history = ["Mon", "Tue", "Wed", "Fri", "Sat"].map { key -> TrainingRecord in
            let muscles = phase.day(key)?.slots.flatMap(\.muscles) ?? []
            return TrainingRecord(date: day(key), muscles: muscles)
        }
        let session = AdaptiveEngine.session(for: day("Sun"), phase: phase, exercises: catalog, history: history)
        XCTAssertFalse(session.isOptionalOffer)
        XCTAssertTrue(session.exercises.isEmpty)
    }

    func testBookedClassIsNeverRewritten() {
        // Everything missed, but Saturday is a booked class: it stands.
        let session = AdaptiveEngine.session(for: day("Sat"), phase: phase, exercises: catalog, history: [])
        XCTAssertEqual(session.slot?.title, "Class")
        XCTAssertFalse(session.isSwap)
        XCTAssertTrue(session.exercises.isEmpty)
        XCTAssertTrue(session.reason.contains("Behind on"))
    }

    // MARK: - Recovery-aware selection

    func testRebuildPrefersTheRecoveredMuscleWhenDeficitsAreEqual() {
        // Both one exposure behind, but glutes were hammered and lats are fresh.
        let rebuilt = AdaptiveEngine.rebuild(
            keeping: [],
            deficit: ["glutes": 1, "lats": 1],
            exercises: catalog,
            recovery: ["glutes": 0.9, "lats": 0]
        )
        let first = rebuilt.first
        XCTAssertTrue(first?.muscles.contains("lats") ?? false,
                      "the recovered muscle should be picked ahead of the sore one")
    }

    func testABigDeficitStillBeatsAHalfRecoveredMuscle() {
        // Recovery discounts, it does not veto: three exposures behind at half recovered
        // is worth more than one exposure behind and fully fresh.
        let rebuilt = AdaptiveEngine.rebuild(
            keeping: [],
            deficit: ["glutes": 4, "lats": 1],
            exercises: catalog,
            recovery: ["glutes": 0.5, "lats": 0]
        )
        XCTAssertTrue(rebuilt.first?.muscles.contains("glutes") ?? false)
    }

    func testRestDayIsNotInterruptedForAMuscleStillRecovering() {
        // Sunday, glutes two exposures behind — but trained hard enough that they still
        // owe most of their window. Resting is the correct answer.
        let history = ["Mon", "Tue"].map { key -> TrainingRecord in
            TrainingRecord(date: day(key), muscles: phase.day(key)?.slots.flatMap(\.muscles) ?? [])
        }
        let session = AdaptiveEngine.session(
            for: day("Sun"), phase: phase, exercises: catalog, history: history,
            recovery: ["glutes": 0.95, "quads": 0.95, "core": 0.95, "chest": 0.95,
                       "triceps": 0.95, "hamstrings": 0.95, "lats": 0.95, "mid_back": 0.95]
        )
        XCTAssertFalse(session.isOptionalOffer, "no offer while everything behind is sore")
        XCTAssertTrue(session.exercises.isEmpty)
        XCTAssertTrue(session.reason.contains("still recovering"))
    }

    func testRestDayOfferStandsWhenSomethingBehindHasRecovered() {
        let history = ["Mon", "Tue"].map { key -> TrainingRecord in
            TrainingRecord(date: day(key), muscles: phase.day(key)?.slots.flatMap(\.muscles) ?? [])
        }
        let session = AdaptiveEngine.session(
            for: day("Sun"), phase: phase, exercises: catalog, history: history,
            recovery: ["glutes": 0.95, "chest": 0]
        )
        XCTAssertTrue(session.isOptionalOffer)
        XCTAssertFalse(session.exercises.isEmpty)
    }

    func testAnEmptyRecoveryMapLeavesSelectionExactlyAsItWas() {
        let withoutRecovery = AdaptiveEngine.rebuild(
            keeping: [], deficit: ["glutes": 2, "lats": 1], exercises: catalog
        )
        let withZeroes = AdaptiveEngine.rebuild(
            keeping: [], deficit: ["glutes": 2, "lats": 1], exercises: catalog,
            recovery: ["glutes": 0, "lats": 0]
        )
        XCTAssertEqual(withoutRecovery.map(\.id), withZeroes.map(\.id))
    }

    func testRestingNoteNamesOnlyWhatWasHeldBack() {
        let note = AdaptiveEngine.restingNote(
            deficit: ["glutes": 2, "lats": 1],
            recovery: ["glutes": 0.9, "lats": 0.1]
        )
        XCTAssertTrue(note.contains("glutes"))
        XCTAssertFalse(note.contains("lats"))
        XCTAssertEqual(AdaptiveEngine.restingNote(deficit: ["lats": 1], recovery: [:]), "")
    }

    func testRebuildNeverPicksCardio() {
        let rebuilt = AdaptiveEngine.rebuild(
            keeping: [],
            deficit: ["cardiovascular": 5],
            exercises: catalog
        )
        XCTAssertFalse(rebuilt.contains { $0.pattern == "cardio" })
    }

    func testPrehabWorkSurvivesASwap() {
        let planned = [catalog["face_pull"]!, catalog["bench"]!]
        let rebuilt = AdaptiveEngine.rebuild(
            keeping: planned,
            deficit: ["glutes": 2, "hamstrings": 1],
            exercises: catalog
        )
        XCTAssertTrue(rebuilt.contains { $0.id == "face_pull" }, "prehab work must not be dropped")
    }

    // MARK: - Advisory discount (FT-022)

    func testAnAdvisedAgainstExerciseLosesToAnEqualCandidate() {
        let catalog = [
            "advised": exercise("advised", muscles: ["quads"], pattern: "squat"),
            "clear": exercise("clear", muscles: ["chest"], pattern: "push"),
        ]
        let chosen = AdaptiveEngine.rebuild(
            keeping: [], deficit: ["quads": 2, "chest": 2], exercises: catalog,
            recovery: [:], advisedAgainst: ["advised"]
        )
        XCTAssertEqual(chosen.first?.id, "clear")
    }

    /// Discount, not exclusion. A deficit nothing else covers must still be covered — the
    /// advisory says "not today, and why", and it is the human who decides.
    func testAnAdvisedAgainstExerciseIsStillPickedWhenItIsTheOnlyCover() {
        let catalog = ["advised": exercise("advised", muscles: ["quads"], pattern: "squat")]
        let chosen = AdaptiveEngine.rebuild(
            keeping: [], deficit: ["quads": 3], exercises: catalog,
            recovery: [:], advisedAgainst: ["advised"]
        )
        XCTAssertEqual(chosen.map(\.id), ["advised"])
    }

    /// An advisory never takes work off a session that already names it.
    func testAPlannedAdvisedAgainstExerciseStaysOnTheCard() {
        let planned = [exercise("advised", muscles: ["quads"], pattern: "squat")]
        let chosen = AdaptiveEngine.rebuild(
            keeping: planned, deficit: ["quads": 2], exercises: [:],
            recovery: [:], advisedAgainst: ["advised"]
        )
        XCTAssertTrue(chosen.contains { $0.id == "advised" })
    }
}
