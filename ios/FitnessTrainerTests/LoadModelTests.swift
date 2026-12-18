import SwiftData
import XCTest
@testable import FitnessTrainer

/// The body map and the weekly deficit ask different questions, and one predicate used to
/// answer both. "Was this touched recently" is not "did this get a training dose".
final class LoadModelTests: XCTestCase {

    private func body() -> BodyMap {
        BodyMap(
            ignore: ["cardiovascular"],
            groups: [
                MuscleGroup(id: "hip_flexors", name: "Hip Flexors", side: "front",
                            members: ["hip_flexors"], recoveryHours: 36),
                MuscleGroup(id: "glutes", name: "Glutes", side: "back", members: ["glutes"],
                            recoveryHours: 72),
                MuscleGroup(id: "abs", name: "Abs", side: "front", members: ["core"],
                            recoveryHours: 24),
            ]
        )
    }

    func testAMobilityClassHeatsTheMapWithoutCreditingATrainingDose() {
        let yin = SessionLog(
            date: .now, slotTitle: "WeWell Active Yin - Hips", kind: "mobility",
            muscles: ["hip_flexors", "glutes"], done: true
        )
        XCTAssertTrue(yin.countsAsLoad, "hips were worked; the map should say so")
        XCTAssertFalse(yin.countsAsTraining, "a yin class is not a strength exposure")
    }

    func testAnUnfinishedSessionIsNeither() {
        let skipped = SessionLog(
            date: .now, slotTitle: "Lower A", kind: "strength",
            muscles: ["glutes"], done: false
        )
        XCTAssertFalse(skipped.countsAsLoad)
        XCTAssertFalse(skipped.countsAsTraining)
    }

    func testASessionWithNoMusclesIsNotLoad() {
        // Massage, meditation, the plunge: done, and no exposure.
        let recovery = SessionLog(
            date: .now, slotTitle: "Massage", kind: "recovery", muscles: [], done: true
        )
        XCTAssertFalse(recovery.countsAsLoad)
    }

    func testStrengthIsBothAtOnce() {
        let lift = SessionLog(
            date: .now, slotTitle: "Lower A", kind: "strength",
            muscles: ["glutes"], done: true
        )
        XCTAssertTrue(lift.countsAsLoad)
        XCTAssertTrue(lift.countsAsTraining)
    }

    @MainActor
    func testCardioCountsAsLoadButHeatsNothingBecauseTheMuscleIsIgnored() {
        // countsAsLoad's !muscles.isEmpty is broad on purpose; this is why that's safe —
        // "cardiovascular" is in body.yaml's ignore list, so it never resolves to a group
        // and contributes zero heat, even though the session itself counted as load.
        let run = SessionLog(
            date: .now, slotTitle: "Zone 2", kind: "cardio",
            muscles: ["cardiovascular"], done: true
        )
        XCTAssertTrue(run.countsAsLoad)

        let since = Date.now.addingTimeInterval(-7 * 86_400)
        let forMap = SessionResolver.loadHistory(from: [run], sets: [], exercises: [:], since: since)
        let heat = MuscleHeat.heat(records: forMap, body: body())
        XCTAssertTrue(heat.isEmpty, "an ignored muscle should heat nothing")
    }

    @MainActor
    func testHeatComesFromLoadRatherThanFromTrainingOnly() {
        let yin = SessionLog(
            date: .now, slotTitle: "WeWell Active Yin - Hips", kind: "mobility",
            muscles: ["hip_flexors"], done: true
        )
        let since = Date.now.addingTimeInterval(-7 * 86_400)

        let forEngine = SessionResolver.history(from: [yin], since: since)
        XCTAssertTrue(forEngine.isEmpty, "the engine must not see a yin class as a dose")

        let forMap = SessionResolver.loadHistory(from: [yin], sets: [], exercises: [:], since: since)
        let heat = MuscleHeat.heat(records: forMap, body: body())
        XCTAssertGreaterThan(heat["hip_flexors"] ?? 0, 0)
    }

    @MainActor
    func testASwappedClassCarriesItsCatalogMuscles() throws {
        // The swap's whole point: pick a name, get the right muscles, heat the right map.
        let container = try ModelContainer(
            for: Schema(versionedSchema: CurrentSchema.self),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let burn = StudioClass(
            id: "full_body_burn", name: "WeWell Full Body Burn", room: "Training Studio",
            kind: "class", muscles: ["glutes", "quads", "core"], note: ""
        )

        let log = try XCTUnwrap(LogStore.session(
            for: .now, title: burn.name, kind: burn.kind, muscles: burn.muscles,
            reason: "instead of WeWell Flow Yoga", wasSwapped: true, in: context
        ))
        log.done = true

        XCTAssertEqual(log.muscles, ["glutes", "quads", "core"])
        XCTAssertTrue(log.wasSwapped)
        XCTAssertTrue(log.countsAsTraining)
        XCTAssertTrue(log.countsAsLoad)
    }

    @MainActor
    func testLoggingTheSameSwapTwiceDoesNotDuplicateIt() throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: CurrentSchema.self),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let first = LogStore.session(
            for: .now, title: "WeWell Full Body Burn", kind: "class",
            muscles: ["glutes"], in: context
        )
        let second = LogStore.session(
            for: .now, title: "WeWell Full Body Burn", kind: "class",
            muscles: ["glutes"], in: context
        )
        XCTAssertEqual(first?.id, second?.id)
    }

    @MainActor
    func testASwappedAwayPlannedSlotIsNotCountedAsMissed() throws {
        // Attending Full Body Burn instead of Flow Yoga must not read as a skipped
        // session on the Week view — that's the false deficit this test pins.
        let container = try ModelContainer(
            for: Schema(versionedSchema: CurrentSchema.self),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let flowYoga = Slot(
            kind: "class", title: "WeWell Flow Yoga", timeOfDay: "evening", time: "18:00",
            detail: "", optional: false, muscles: ["hip_flexors"], exerciseIds: [],
            warmupIds: [], cooldownIds: [], creditsExposure: true, ref: "flow_yoga"
        )
        let burn = StudioClass(
            id: "full_body_burn", name: "WeWell Full Body Burn", room: "Training Studio",
            kind: "class", muscles: ["glutes", "quads", "core"], note: ""
        )

        // Mirrors SwapSheet.record(_:): write the replacement, done; stand the planned
        // slot down with the same wasSwapped flag it now carries.
        let replacement = try XCTUnwrap(LogStore.session(
            for: .now, title: burn.name, kind: burn.kind, muscles: burn.muscles,
            reason: "instead of \(flowYoga.title)", wasSwapped: true, in: context
        ))
        replacement.done = true

        let planned = try XCTUnwrap(LogStore.session(
            for: .now, title: flowYoga.title, kind: flowYoga.kind, muscles: flowYoga.muscles,
            in: context
        ))
        planned.done = false
        planned.wasSwapped = true
        planned.reason = "swapped for \(burn.name)"

        XCTAssertTrue(replacement.wasSwapped)
        XCTAssertTrue(planned.wasSwapped)
        XCTAssertEqual(replacement.reason, "instead of WeWell Flow Yoga")
        XCTAssertEqual(planned.reason, "swapped for WeWell Full Body Burn")
        XCTAssertNotEqual(replacement.reason, planned.reason)

        // A fixed earlier-in-the-week pair, so this doesn't depend on what day it runs.
        XCTAssertFalse(
            WeekView.isMissed(slot: flowYoga, log: planned, dayKey: "Mon", todayKey: "Fri"),
            "a deliberate swap is not a deficit"
        )

        // Same slot, same done == false, but never swapped: still reads as missed.
        let untouched = SessionLog(
            date: .now, slotTitle: flowYoga.title, kind: flowYoga.kind, muscles: flowYoga.muscles
        )
        XCTAssertTrue(
            WeekView.isMissed(slot: flowYoga, log: untouched, dayKey: "Mon", todayKey: "Fri"),
            "a slot nobody touched should still read as missed"
        )
    }

    @MainActor
    func testADayWithASwappedDoneReplacementReadsAsDoneNotMissed() throws {
        // The day strip's own copy of the missed logic: it can't key off slot title,
        // because the replacement's title isn't in the day's template at all.
        let flowYoga = Slot(
            kind: "class", title: "WeWell Flow Yoga", timeOfDay: "evening", time: "18:00",
            detail: "", optional: false, muscles: ["hip_flexors"], exerciseIds: [],
            warmupIds: [], cooldownIds: [], creditsExposure: true, ref: "flow_yoga"
        )
        let planned = SessionLog(
            date: .now, slotTitle: flowYoga.title, kind: flowYoga.kind, muscles: flowYoga.muscles,
            done: false, wasSwapped: true, reason: "swapped for WeWell Full Body Burn"
        )
        let replacement = SessionLog(
            date: .now, slotTitle: "WeWell Full Body Burn", kind: "class",
            muscles: ["glutes", "quads", "core"], done: true, wasSwapped: true,
            reason: "instead of WeWell Flow Yoga"
        )
        let dayLogs = [planned, replacement]

        XCTAssertTrue(WeekView.isDayDone(logs: dayLogs), "the replacement was logged done")
        XCTAssertFalse(
            WeekView.isDayMissed(trainingSlots: [flowYoga], logs: dayLogs, dayKey: "Mon", todayKey: "Fri"),
            "a done, swapped day is not a missed one"
        )
    }

    @MainActor
    func testADayWithOnlyABonusSessionIsNotReportedAsMissed() throws {
        // No planned training slot at all — an extra session on top of a rest day.
        let bonus = SessionLog(
            date: .now, slotTitle: "WeWell Full Body Burn", kind: "class",
            muscles: ["glutes"], done: true
        )
        XCTAssertTrue(WeekView.isDayDone(logs: [bonus]))
        XCTAssertFalse(
            WeekView.isDayMissed(trainingSlots: [], logs: [bonus], dayKey: "Mon", todayKey: "Fri"),
            "a rest day with no training slots was never something to miss"
        )
    }

    @MainActor
    func testTickingASwappedAwaySlotClearsTheStaleSwapRecord() {
        // The row a re-tick must not leave behind: it can't claim both "this happened"
        // and "something else happened instead of it."
        let planned = SessionLog(
            date: .now, slotTitle: "WeWell Flow Yoga", kind: "class", muscles: ["hip_flexors"],
            done: false, wasSwapped: true, reason: "swapped for WeWell Full Body Burn"
        )

        planned.toggleDone()

        XCTAssertTrue(planned.done)
        XCTAssertFalse(planned.wasSwapped, "ticking it done means it happened after all")
        XCTAssertEqual(planned.reason, "", "the stale swap reason goes with it")
    }

    // MARK: - MuscleHeat decay

    func testHeatDeclinesStrictlyAsNowAdvances() {
        let now = Date.now
        let record = TrainingRecord(date: now, muscles: ["glutes"])

        var previous = MuscleHeat.heat(records: [record], body: body(), now: now)["glutes"] ?? 0
        for hoursLater in stride(from: 6, to: 72, by: 6) {
            let later = now.addingTimeInterval(Double(hoursLater) * 3600)
            let heat = MuscleHeat.heat(records: [record], body: body(), now: later)["glutes"] ?? 0
            XCTAssertLessThan(heat, previous, "heat should keep falling as the record ages")
            previous = heat
        }
    }

    func testHeatIsZeroExactlyAtTheGroupsOwnRecoveryWindow() {
        let now = Date.now
        let record = TrainingRecord(date: now, muscles: ["glutes"])
        let atWindowEdge = now.addingTimeInterval(72 * 3600)   // glutes declare 72

        let heat = MuscleHeat.heat(records: [record], body: body(), now: atWindowEdge)["glutes"]
        XCTAssertNil(heat, "a record exactly one recovery window old should contribute nothing")
    }

    /// The reason the flat window was replaced: abs and glutes age at different rates.
    func testEachGroupCoolsOnItsOwnWindow() {
        let now = Date.now
        let record = TrainingRecord(date: now, muscles: ["core", "glutes"])
        let dayLater = now.addingTimeInterval(24 * 3600)

        let heat = MuscleHeat.heat(records: [record], body: body(), now: dayLater)
        XCTAssertNil(heat["abs"], "abs declare 24h and should be fully recovered by now")
        XCTAssertEqual(heat["glutes"] ?? 0, 1 - 24.0 / 72, accuracy: 0.001,
                       "glutes declare 72h and should still owe two thirds of it")
    }

    /// An hour of yin warms a group without leaving it needing days.
    func testMobilityBanksLessRecoveryDebtThanLoadedWork() {
        let now = Date.now
        let yin = TrainingRecord(date: now, muscles: ["glutes"],
                                 intensity: TrainingRecord.intensity(forKind: "mobility"))
        let lift = TrainingRecord(date: now, muscles: ["glutes"],
                                  intensity: TrainingRecord.intensity(forKind: "strength"))

        let yinHeat = MuscleHeat.heat(records: [yin], body: body(), now: now)["glutes"] ?? 0
        let liftHeat = MuscleHeat.heat(records: [lift], body: body(), now: now)["glutes"] ?? 0
        XCTAssertLessThan(yinHeat, liftHeat)
        XCTAssertEqual(liftHeat, 1, accuracy: 0.001)
    }

    /// The bug this replaced: two sessions a week apart pinned a group at full red forever.
    func testAGroupTrainedTwiceAWeekStillCoolsBetweenSessions() {
        let now = Date.now
        let records = [
            TrainingRecord(date: now.addingTimeInterval(-6 * 86_400), muscles: ["glutes"]),
            TrainingRecord(date: now.addingTimeInterval(-4 * 86_400), muscles: ["glutes"]),
        ]
        let heat = MuscleHeat.heat(records: records, body: body(), now: now)["glutes"] ?? 0
        XCTAssertEqual(heat, 0, "both sessions are past the 72h window; glutes are recovered")
    }

    func testDebtByMuscleSpreadsAGroupsHeatAcrossItsMembers() {
        let now = Date.now
        let record = TrainingRecord(date: now, muscles: ["core"])
        let debt = MuscleHeat.debtByMuscle(records: [record], body: body(), now: now)
        XCTAssertEqual(debt["core"] ?? 0, 1, accuracy: 0.001,
                       "the engine reasons in muscle names, not group ids")
    }

    func testLookbackIsTheLongestWindowOnTheMap() {
        XCTAssertEqual(MuscleHeat.lookback(body()), 72 * 3600, accuracy: 0.001)
    }

    func testLastTrainedGrowsAsNowAdvances() {
        let now = Date.now
        let record = TrainingRecord(date: now, muscles: ["glutes"])

        for daysLater in 0..<3 {
            let later = now.addingTimeInterval(Double(daysLater) * 86_400)
            let days = MuscleHeat.lastTrained(records: [record], body: body(), now: later)["glutes"]
            XCTAssertEqual(days, daysLater, "days since should track how far now has moved")
        }
    }

    // MARK: - Gradient (FT-024)

    /// The bug: `min(1, debt)` meant two hits and three hits were the same colour.
    func testHeatDoesNotClipSoMoreHitsReadHotter() {
        let now = Date.now
        let record = TrainingRecord(date: now, muscles: ["glutes"])
        let one = MuscleHeat.heat(records: [record], body: body(), now: now)["glutes"] ?? 0
        let two = MuscleHeat.heat(records: [record, record], body: body(), now: now)["glutes"] ?? 0
        let three = MuscleHeat.heat(records: [record, record, record], body: body(), now: now)["glutes"] ?? 0
        XCTAssertGreaterThan(two, one)
        XCTAssertGreaterThan(three, two)
    }

    func testShownIsStrictlyIncreasingAndNeverReachesOne() {
        var previous = MuscleHeat.shown(0)
        XCTAssertEqual(previous, 0, accuracy: 0.0001)
        for step in 1...40 {
            let value = MuscleHeat.shown(Double(step) / 10)
            XCTAssertGreaterThan(value, previous)
            XCTAssertLessThan(value, 1)
            previous = value
        }
    }

    func testShownSeparatesOneTwoAndThreeHits() {
        XCTAssertEqual(MuscleHeat.shown(1), 0.5507, accuracy: 0.001)
        XCTAssertEqual(MuscleHeat.shown(2), 0.7981, accuracy: 0.001)
        XCTAssertEqual(MuscleHeat.shown(3), 0.9093, accuracy: 0.001)
    }

    /// What the flat top cost: a group above raw debt 1 used to sit at full red, visibly
    /// unchanged, for days. Cooling that was happening could not be seen happening.
    func testShownMovesDayOverDayWhileDebtIsAboveOne() {
        let now = Date.now
        let records = (0..<3).map {
            TrainingRecord(date: now.addingTimeInterval(Double(-$0) * 3600), muscles: ["glutes"])
        }
        let today = MuscleHeat.shown(MuscleHeat.heat(records: records, body: body(), now: now)["glutes"] ?? 0)
        let tomorrow = MuscleHeat.shown(
            MuscleHeat.heat(
                records: records, body: body(), now: now.addingTimeInterval(86_400)
            )["glutes"] ?? 0
        )
        XCTAssertLessThan(tomorrow, today - 0.02)
    }

    /// The engine's contract is unchanged: 0...1, exactly what `heat` used to clamp to.
    func testDebtByMuscleStillClampsForTheEngine() {
        let now = Date.now
        let record = TrainingRecord(date: now, muscles: ["glutes"])
        let debt = MuscleHeat.debtByMuscle(records: [record, record, record], body: body(), now: now)
        XCTAssertEqual(debt["glutes"] ?? 0, 1, accuracy: 0.0001)
    }
}
