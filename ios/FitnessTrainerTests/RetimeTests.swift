import SwiftData
import XCTest
@testable import FitnessTrainer

/// Correcting when something happened, and moving when something will.
///
/// The two are different records and the rules differ: a fact cannot be in the future,
/// because `SleepLog.hours` and the coach both read these times as fact.
@MainActor
final class RetimeTests: XCTestCase {

    private func store() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(versionedSchema: CurrentSchema.self),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    private let noon = Date(timeIntervalSince1970: 1_785_931_200)   // 2026-08-04 12:00 UTC

    func testRetimingASupplementTickMovesItAndFixesTheDayKey() throws {
        let context = try store()
        let tick = SupplementTick(supplementID: "fibre_supplement", date: noon)
        context.insert(tick)
        let earlier = noon.addingTimeInterval(-2 * 3600)

        XCTAssertTrue(LogStore.retime(supplementTick: tick, to: earlier, now: noon, in: context))
        XCTAssertEqual(tick.date, earlier)
        XCTAssertEqual(tick.dayKey, PlanDates.isoDay.string(from: earlier),
                       "a stale dayKey files the dose on the wrong day")
    }

    func testAFactCannotBeMovedIntoTheFuture() throws {
        let context = try store()
        let tick = SupplementTick(supplementID: "fibre_supplement", date: noon)
        context.insert(tick)
        let later = noon.addingTimeInterval(6 * 3600)

        XCTAssertFalse(LogStore.retime(supplementTick: tick, to: later, now: noon, in: context))
        XCTAssertEqual(tick.date, noon, "a rejected retime writes nothing")
    }

    func testAFactCannotLeaveItsOwnDay() throws {
        let context = try store()
        let tick = SupplementTick(supplementID: "fibre_supplement", date: noon)
        context.insert(tick)
        let yesterday = noon.addingTimeInterval(-30 * 3600)

        XCTAssertFalse(LogStore.retime(supplementTick: tick, to: yesterday, now: noon, in: context))
        XCTAssertEqual(tick.date, noon)
    }

    func testRetimingAMealLogMovesItAndFixesTheDayKey() throws {
        let context = try store()
        let log = MealLog(dayKey: PlanDates.isoDay.string(from: noon), date: noon, slot: "lunch")
        context.insert(log)
        let earlier = noon.addingTimeInterval(-2 * 3600)

        XCTAssertTrue(LogStore.retime(mealLog: log, to: earlier, now: noon, in: context))
        XCTAssertEqual(log.date, earlier)
        XCTAssertEqual(log.dayKey, PlanDates.isoDay.string(from: earlier),
                       "a stale dayKey files the meal on the wrong day")
    }

    /// `LogStore.dayNutrients` already prefers a logged slot over its own tick — ticking and
    /// then photographing the same meal is the normal order. A correction follows the same
    /// rule: fix the record that actually describes what happened, not the earlier tick.
    func testALoggedAndTickedSlotCorrectsTheLog() throws {
        let context = try store()
        let day = PlanDates.isoDay.string(from: noon)
        let log = MealLog(dayKey: day, date: noon, slot: "lunch", mealID: "lunch-Chicken bowl")
        let tick = MealTick(mealID: "lunch-Chicken bowl", date: noon)
        context.insert(log)
        context.insert(tick)
        let earlier = noon.addingTimeInterval(-2 * 3600)

        let ok = LogStore.retime(
            meal: "lunch", mealID: "lunch-Chicken bowl", to: earlier, now: noon,
            logs: [log], ticks: [tick], on: day, in: context
        )

        XCTAssertTrue(ok)
        XCTAssertEqual(log.date, earlier)
        XCTAssertEqual(tick.date, noon, "the tick is untouched — the log is the record of truth")
    }

    func testAnOverrideIsReplacedRatherThanDuplicated() throws {
        let context = try store()
        let day = PlanDates.isoDay.string(from: noon)
        LogStore.setOverride(dayKey: day, eventID: "dinner", at: noon, in: context)
        LogStore.setOverride(dayKey: day, eventID: "dinner",
                             at: noon.addingTimeInterval(3600), in: context)

        let rows = try context.fetch(FetchDescriptor<DayShapeOverride>())
        XCTAssertEqual(rows.count, 1, "the same event twice replaces, it doesn't accumulate")
        XCTAssertEqual(LogStore.overrides(on: noon, in: context)["dinner"],
                       noon.addingTimeInterval(3600))
    }

    func testOverridesAreScopedToTheirDay() throws {
        let context = try store()
        LogStore.setOverride(dayKey: "2026-08-04", eventID: "dinner", at: noon, in: context)
        let tomorrow = noon.addingTimeInterval(86_400)
        XCTAssertTrue(LogStore.overrides(on: tomorrow, in: context).isEmpty)
    }

    func testClearingAnOverrideRestoresThePlan() throws {
        let context = try store()
        let day = PlanDates.isoDay.string(from: noon)
        LogStore.setOverride(dayKey: day, eventID: "dinner", at: noon, in: context)
        LogStore.clearOverride(dayKey: day, eventID: "dinner", in: context)
        XCTAssertTrue(LogStore.overrides(on: noon, in: context).isEmpty)
    }

    /// Task 1's review trap: `key` is computed only in `init`, so `setOverride` must never
    /// reassign `dayKey`/`eventID` on an existing row — that would desync `key` from the
    /// fields it encodes with no compiler error and no other test catching it.
    func testSetOverrideNeverDesyncsTheCompositeKey() throws {
        let context = try store()
        let day = PlanDates.isoDay.string(from: noon)
        LogStore.setOverride(dayKey: day, eventID: "dinner", at: noon, in: context)
        LogStore.setOverride(dayKey: day, eventID: "dinner",
                             at: noon.addingTimeInterval(3600), in: context)

        let rows = try context.fetch(FetchDescriptor<DayShapeOverride>())
        XCTAssertEqual(rows.count, 1)
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.key, DayShapeOverride.key(dayKey: row.dayKey, eventID: row.eventID))
    }

    func testAPinnedEventOffersNoMove() {
        // A studio booking is studio's clock. Correcting attendance is fine; moving the
        // class is not something this app can do.
        XCTAssertFalse(RetimeSheet.canMovePlan(pinned: true, done: false, overrideID: "dinner"))
        XCTAssertTrue(RetimeSheet.canMovePlan(pinned: false, done: false, overrideID: "dinner"))
    }

    func testARowWithNoOverrideKeyOffersNoMoveEitherThoughItsUnpinnedAndUndone() {
        // `monthly.*` rows never resolve to a `day.yaml` id (see `TodayView.overrideID`) —
        // a move must be refused, not silently written under a key nothing reads.
        XCTAssertFalse(RetimeSheet.canMovePlan(pinned: false, done: false, overrideID: nil))
    }

    func testADoneEventOffersCorrectionRatherThanAMove() {
        XCTAssertTrue(RetimeSheet.canCorrectFact(done: true))
        XCTAssertFalse(RetimeSheet.canCorrectFact(done: false),
                       "nothing to correct until it happened")
    }

    // MARK: - What the sheet says when it can't do either thing

    /// Two different rows reach the sheet's unavailable branch and they are not the same.
    /// Before this was split, an un-ticked monthly recovery item read "this is a booked class,
    /// so it runs on the studio's clock" — telling the user a massage was a class. Nothing was
    /// written either way, but the sentence was false.
    func testAnUnmovableRowIsNotDescribedAsAStudioBooking() {
        let monthly = RetimeTarget(
            id: "monthly.massage", title: "Massage", at: .now,
            pinned: false, done: false, overrideID: nil
        )
        let booking = RetimeTarget(
            id: "session.yin", title: "Studio A - Move | Active Yin for Hips", at: .now,
            pinned: true, done: false, overrideID: "home_session"
        )

        XCTAssertFalse(RetimeSheet.unavailableReason(for: monthly).contains("booked class"),
                       "a monthly recovery item is booked with nobody")
        XCTAssertTrue(RetimeSheet.unavailableReason(for: booking).contains("booked class"))
        XCTAssertNotEqual(
            RetimeSheet.unavailableReason(for: monthly),
            RetimeSheet.unavailableReason(for: booking)
        )
    }

    /// A floating slot shares `home_session`, so an override moves every floating slot on the
    /// day. The sheet has to say that before the tap, or the second session moving reads as a
    /// bug rather than the group behaviour the planner already implements.
    func testAFloatingSessionMoveAnnouncesThatItMovesThemAll() {
        let floating = RetimeTarget(
            id: "session.zone2_cardio", title: "Zone-2 Cardio", at: .now,
            pinned: false, done: false, overrideID: "home_session"
        )
        let dinner = RetimeTarget(
            id: "dinner", title: "Salmon + Veg", at: .now,
            pinned: false, done: false, overrideID: "dinner"
        )
        XCTAssertTrue(RetimeSheet.movesEveryFloatingSlot(floating))
        XCTAssertFalse(RetimeSheet.movesEveryFloatingSlot(dinner))
    }

    // MARK: - Critical 1: overrideID must always be a real day.yaml id, or nil

    /// Every id `DayPlanner.PlannedEvent` actually produces. `DayPlanner:131` only ever
    /// reads `overrides[event.id]` for a real `day.yaml` event id — a `session.*` or
    /// `monthly.*` id written there is a key nothing reads. This walks every shape the
    /// planner can hand `TodayView.overrideID(for:)` and requires each to resolve either to
    /// one of `day.yaml`'s real event ids, or to `nil` (an honest refusal).
    private let realDayShapeEventIDs: Set<String> = [
        "probiotic", "breakfast", "morning_supps", "morning_mobility", "meditation",
        "midday_walk", "cold_plunge", "home_session", "lunch", "pre_workout_supps",
        "around_training_supps", "post_workout_supps", "snack", "afternoon_supps",
        "dinner", "dinner_supps", "bedtime_supps", "casein", "winddown", "sleep",
    ]

    private func plannedEvent(id: String, kind: DayPlanner.PlannedEvent.Kind) -> DayPlanner.PlannedEvent {
        DayPlanner.PlannedEvent(
            id: id, kind: kind, title: id, detail: "", time: noon, pinned: false, refs: []
        )
    }

    func testEveryPlannedEventIDResolvesToARealEventIDOrRefusesTheMove() {
        let plannedIDs = realDayShapeEventIDs.map { plannedEvent(id: $0, kind: .supplement) }
            + (0..<3).map { plannedEvent(id: "session.\($0)", kind: .session) }
            + (0..<3).map { plannedEvent(id: "monthly.\($0)", kind: .routine) }

        for event in plannedIDs {
            let overrideID = TodayView.overrideID(for: event)
            if let overrideID {
                XCTAssertTrue(
                    realDayShapeEventIDs.contains(overrideID),
                    "\(event.id) mapped to \(overrideID), which DayPlanner never reads"
                )
            }
            // else: an honest refusal, which is the other acceptable outcome.
        }
    }

    func testAFloatingSessionMapsToTheOneSessionEventDayYamlHas() {
        let event = plannedEvent(id: "session.home-strength", kind: .session)
        XCTAssertEqual(TodayView.overrideID(for: event), "home_session")
    }

    func testAMonthlyRecoveryRowRefusesTheMove() {
        let event = plannedEvent(id: "monthly.massage", kind: .routine)
        XCTAssertNil(TodayView.overrideID(for: event))
    }

    // MARK: - Critical 2: a done row's sheet opens on the record, not the plan's placement

    /// Tick breakfast at 08:40, look at the row at its planned 07:45, and the sheet must
    /// open on 08:40 — the record `SleepLog.hours` and the coach both read as fact — not on
    /// the plan's arithmetic. Opening on the plan and pressing "Correct" without touching
    /// the wheel would otherwise silently rewrite the tick to a time that never happened.
    func testARecordedMealSheetOpensOnTheLoggedTimeNotThePlannedTime() throws {
        let planned = noon.addingTimeInterval(-4 * 3600)   // 07:45-ish planned placement
        let actuallyLogged = noon.addingTimeInterval(-3 * 3600 - 20 * 60)   // 08:40
        let day = PlanDates.isoDay.string(from: noon)
        let meal = Meal(
            slot: "breakfast", name: "Eggs", items: [], proteinG: 30, kcal: 400,
            nutrients: Nutrients(kcal: 400, macros: .init(protein: 30, carbs: 10, fat: 20))
        )
        let log = MealLog(dayKey: day, date: actuallyLogged, slot: "breakfast", mealID: meal.id)
        let event = DayPlanner.PlannedEvent(
            id: "breakfast", kind: .meal, title: "Eggs", detail: "", time: planned,
            pinned: false, refs: [meal.id]
        )

        let recorded = TodayView.recordedTime(
            event, today: noon, todayKey: day, meals: [meal],
            mealLogs: [log], mealTicks: [], supplementTicks: [], sessionLogs: []
        )

        XCTAssertEqual(recorded, actuallyLogged, "the record, not the plan's placed time")
        XCTAssertNotEqual(recorded, planned)
    }

    func testARecordedSupplementGroupSheetOpensOnWhenItWasActuallyTaken() {
        let planned = noon.addingTimeInterval(-4 * 3600)
        let takenAt = noon.addingTimeInterval(-3 * 3600 - 20 * 60)
        let day = PlanDates.isoDay.string(from: noon)
        let tick = SupplementTick(supplementID: "multivitamin", date: takenAt)

        let event = DayPlanner.PlannedEvent(
            id: "morning_supps", kind: .supplement, title: "Multivitamin", detail: "",
            time: planned, pinned: false, refs: ["multivitamin"]
        )

        let recorded = TodayView.recordedTime(
            event, today: noon, todayKey: day, meals: [],
            mealLogs: [], mealTicks: [], supplementTicks: [tick], sessionLogs: []
        )

        XCTAssertEqual(recorded, takenAt)
    }

    func testAnUnrecordedRowFallsBackToNilSoTheCallerUsesThePlannedTime() {
        let planned = noon.addingTimeInterval(-4 * 3600)
        let day = PlanDates.isoDay.string(from: noon)
        let event = DayPlanner.PlannedEvent(
            id: "morning_supps", kind: .supplement, title: "Multivitamin", detail: "",
            time: planned, pinned: false, refs: ["multivitamin"]
        )

        let recorded = TodayView.recordedTime(
            event, today: noon, todayKey: day, meals: [],
            mealLogs: [], mealTicks: [], supplementTicks: [], sessionLogs: []
        )

        XCTAssertNil(recorded)
    }

    // MARK: - Critical 3: a corrected row moves on the timeline, not just in the sheet

    /// Correcting lunch to after the afternoon supplements must put it after them in the
    /// list. The sheet reads the record and so always looked right; the timeline read the
    /// plan's placed time, so the row stayed where it was and the correction looked lost.
    func testACorrectedRowIsPlacedAtWhenItHappenedAndReordered() {
        let planned = noon
        let afternoon = noon.addingTimeInterval(2 * 3600)
        let actuallyAte = noon.addingTimeInterval(3 * 3600)

        let lunch = DayPlanner.PlannedEvent(
            id: "lunch", kind: .meal, title: "Lunch", detail: "", time: planned,
            pinned: false, refs: ["lunch"]
        )
        let supps = DayPlanner.PlannedEvent(
            id: "afternoon_supps", kind: .supplement, title: "Magnesium", detail: "",
            time: afternoon, pinned: false, refs: ["magnesium"]
        )

        let out = TodayView.settling([lunch, supps]) { $0.id == "lunch" ? actuallyAte : nil }

        XCTAssertEqual(out.map(\.id), ["afternoon_supps", "lunch"])
        XCTAssertEqual(out.last?.time, actuallyAte)
        XCTAssertTrue(out.last?.settled == true)
    }

    /// A row the user moved and then ticked is a fact, so the record wins and the "moved"
    /// mark comes off — otherwise the timeline claims a chosen time it isn't showing.
    func testARecordBeatsAMoveAndClearsTheMovedMark() {
        let moved = DayPlanner.PlannedEvent(
            id: "dinner", kind: .meal, title: "Dinner", detail: "", time: noon,
            pinned: false, refs: ["dinner"], moved: true
        )
        let ate = noon.addingTimeInterval(45 * 60)

        let out = TodayView.settling([moved]) { _ in ate }

        XCTAssertEqual(out.first?.time, ate)
        XCTAssertFalse(out.first?.moved == true)
    }

    /// `DayPlanner.separate` has already spaced the gap-bearing doses against their settled
    /// neighbours. Re-timing a supplement here would undo that pass, so this leaves them be —
    /// the planner is handed `takenAt` and settles them itself.
    func testSupplementRowsAreLeftToThePlanner() {
        let event = DayPlanner.PlannedEvent(
            id: "morning_supps", kind: .supplement, title: "Multivitamin", detail: "",
            time: noon, pinned: false, refs: ["multivitamin"]
        )

        let out = TodayView.settling([event]) { _ in self.noon.addingTimeInterval(3 * 3600) }

        XCTAssertEqual(out.first?.time, noon)
        XCTAssertFalse(out.first?.settled == true)
    }

    /// `.routine` resolves its record by `event.title` rather than `refs` (which carries
    /// exercise ids), and that split has broken before — so it gets its own case.
    func testARoutineSettlesToWhenItWasDone() {
        let planned = noon.addingTimeInterval(-5 * 3600)
        let done = noon.addingTimeInterval(-2 * 3600)
        let mobility = DayPlanner.PlannedEvent(
            id: "morning_mobility", kind: .routine, title: "Morning mobility", detail: "",
            time: planned, pinned: false, refs: ["cat_cow", "dead_bug"]
        )

        let out = TodayView.settling([mobility]) { _ in done }

        XCTAssertEqual(out.first?.time, done)
    }

    /// A row settling *earlier* than planned has to move up the list, not just re-label.
    func testARowSettlingEarlierThanPlannedMovesUp() {
        let breakfast = DayPlanner.PlannedEvent(
            id: "breakfast", kind: .meal, title: "Eggs", detail: "", time: noon,
            pinned: false, refs: ["breakfast"]
        )
        let supps = DayPlanner.PlannedEvent(
            id: "morning_supps", kind: .supplement, title: "Multivitamin", detail: "",
            time: noon.addingTimeInterval(-3600), pinned: false, refs: ["multivitamin"]
        )
        let ateEarly = noon.addingTimeInterval(-2 * 3600)

        let out = TodayView.settling([breakfast, supps]) {
            $0.id == "breakfast" ? ateEarly : nil
        }

        XCTAssertEqual(out.map(\.id), ["breakfast", "morning_supps"])
    }

    /// Two rows ticked in one sitting can share a stamp to the second. `sorted(by:)` isn't
    /// documented as stable, so the order has to come from somewhere other than luck.
    func testRowsSharingATimeKeepADeterministicOrder() {
        let sameTime = noon.addingTimeInterval(90 * 60)
        let lunch = DayPlanner.PlannedEvent(
            id: "lunch", kind: .meal, title: "Lunch", detail: "", time: noon,
            pinned: false, refs: ["lunch"]
        )
        let mobility = DayPlanner.PlannedEvent(
            id: "morning_mobility", kind: .routine, title: "Morning mobility", detail: "",
            time: noon, pinned: false, refs: []
        )

        let forwards = TodayView.settling([lunch, mobility]) { _ in sameTime }
        let backwards = TodayView.settling([mobility, lunch]) { _ in sameTime }

        XCTAssertEqual(forwards.map(\.id), backwards.map(\.id))
    }

    // MARK: - Critical 4: a tick records when it was tapped, not when the view last looked

    /// The views hold the day in `@State`. Ticking at 08:30 on a screen that stamped `today`
    /// at 06:00 must file the tick at 08:30 — `settling` puts that number on the timeline and
    /// sorts by it, and the coach reads it as fact.
    func testATickIsStampedAtTheTapNotAtTheViewsCachedDate() {
        // Both offsets stay close to `noon` so the pair can't straddle local midnight in the
        // simulator's time zone — which is a different case, covered below.
        let viewsDate = noon                            // when the tab last looked
        let tappedAt = noon.addingTimeInterval(2.5 * 3600)   // the actual tap

        XCTAssertEqual(LogStore.stamp(on: viewsDate, now: tappedAt), tappedAt)
    }

    /// Backfilling a past day keeps that day's stamp: a row whose `date` and `dayKey`
    /// disagree is exactly what `LogStore.retime` refuses to create.
    func testAPastDayKeepsItsOwnStampRatherThanTakingNow() {
        let lastWeek = noon.addingTimeInterval(-7 * 86_400)

        XCTAssertEqual(LogStore.stamp(on: lastWeek, now: noon), lastWeek)
    }

    func testAnUnrecordedDayIsLeftInPlannedOrder() {
        let first = DayPlanner.PlannedEvent(
            id: "breakfast", kind: .meal, title: "Eggs", detail: "", time: noon,
            pinned: false, refs: ["breakfast"]
        )
        let second = DayPlanner.PlannedEvent(
            id: "lunch", kind: .meal, title: "Lunch", detail: "",
            time: noon.addingTimeInterval(3600), pinned: false, refs: ["lunch"]
        )

        let out = TodayView.settling([first, second]) { _ in nil }

        XCTAssertEqual(out.map(\.id), ["breakfast", "lunch"])
    }
}
