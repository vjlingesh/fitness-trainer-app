import SwiftData
import XCTest
@testable import FitnessTrainer

/// A night is keyed by the morning it ends on, which is easy to state and easy to get
/// wrong by a day. These run against an in-memory store, so they exercise the real writes.
@MainActor
final class SleepLogTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: SessionLog.self, SetLog.self, ExerciseNote.self,
            SupplementTick.self, MealTick.self, ReminderPreference.self, SleepLog.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    override func tearDown() {
        container = nil
    }

    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var parts = DateComponents()
        parts.year = year; parts.month = month; parts.day = day
        parts.hour = hour; parts.minute = minute
        return Calendar.current.date(from: parts)!
    }

    private func row(_ date: Date) -> SleepLog? {
        let key = PlanDates.isoDay.string(from: date)
        return try? context.fetch(FetchDescriptor<SleepLog>(predicate: #Predicate { $0.dayKey == key })).first
    }

    func testAnEveningBedtimeFilesAgainstTomorrow() {
        let bed = at(2026, 7, 29, 22, 30)
        LogStore.markSleep(at: bed, in: context)

        XCTAssertNil(row(bed)?.sleepAt, "tonight's row is tomorrow's, not today's")
        let tomorrow = at(2026, 7, 30, 9, 0)
        XCTAssertEqual(row(tomorrow)?.sleepAt, bed)
    }

    func testAPostMidnightBedtimeFilesAgainstTheSameMorning() {
        // The night of the 29th, gone to bed at 00:30 on the 30th: you wake on the 30th, so
        // that is the row. Adding a day unconditionally would put it on the 31st and leave
        // the 30th reporting a 30-hour sleep.
        let bed = at(2026, 7, 30, 0, 30)
        LogStore.markSleep(at: bed, in: context)

        XCTAssertEqual(row(bed)?.sleepAt, bed)
        XCTAssertNil(row(at(2026, 7, 31, 9, 0))?.sleepAt)
    }

    func testAFullNightReportsAPlausibleDuration() {
        LogStore.markSleep(at: at(2026, 7, 30, 0, 30), in: context)
        LogStore.markWake(at: at(2026, 7, 30, 7, 15), in: context)

        let hours = row(at(2026, 7, 30, 12, 0))?.hours
        XCTAssertEqual(hours ?? 0, 6.75, accuracy: 0.01)
    }

    func testWakeAndSleepShareOneRowPerNight() {
        LogStore.markSleep(at: at(2026, 7, 29, 23, 0), in: context)
        LogStore.markWake(at: at(2026, 7, 30, 6, 40), in: context)

        let rows = (try? context.fetch(FetchDescriptor<SleepLog>())) ?? []
        XCTAssertEqual(rows.count, 1, "one row per night, keyed by the wake day")
        XCTAssertEqual(rows.first?.hours ?? 0, 7.67, accuracy: 0.02)
    }

    func testAHalfFilledNightHasNoDuration() {
        LogStore.markWake(at: at(2026, 7, 30, 6, 40), in: context)
        XCTAssertNil(row(at(2026, 7, 30, 6, 40))?.hours, "no bedtime stamp, no figure")
    }

    // MARK: - implyWake

    func testImplyWakeStampsAMorningTickWithNoExistingStamp() {
        let tick = at(2026, 7, 30, 7, 20)
        let stamped = LogStore.implyWake(at: tick, in: context)

        XCTAssertTrue(stamped)
        XCTAssertEqual(row(tick)?.wakeAt, tick, "the tick's own time, not a back-calculation")
    }

    func testImplyWakeLeavesAnExistingStampUnchanged() {
        let real = at(2026, 7, 30, 6, 45)
        LogStore.markWake(at: real, in: context)

        let stamped = LogStore.implyWake(at: at(2026, 7, 30, 8, 0), in: context)

        XCTAssertFalse(stamped)
        XCTAssertEqual(row(real)?.wakeAt, real)
    }

    func testImplyWakeSetsNothingAfterTheCutoff() {
        let lateTick = at(2026, 7, 30, 11, 0)
        let stamped = LogStore.implyWake(at: lateTick, in: context)

        XCTAssertFalse(stamped)
        XCTAssertNil(row(lateTick)?.wakeAt)
    }

    /// `implyWake` itself only knows checks 2 and 4 (no existing stamp, before 11:00) —
    /// which event anchors are wake-anchored is decided by the caller before it ever calls
    /// this, via `Plan.isWakeAnchored(eventID:)`. Pins the actual gating rule: a
    /// bed-anchored event reads false, a wake-anchored one reads true, from the same
    /// lookup every tick path shares.
    func testIsWakeAnchoredReadsTheRealAnchorField() {
        let shape = DayShape(
            wakeDefault: "07:00", bedTarget: "23:00",
            events: [
                DayEvent(id: "dinner_supps", kind: "supplement", anchor: "bed", offset: -290,
                         ref: "", slot: "dinner", title: "", exercises: [],
                         earliest: "18:10", latest: "20:40", gap: 0, avoidClass: 0, note: ""),
                DayEvent(id: "probiotic", kind: "supplement", anchor: "wake", offset: 10,
                         ref: "probiotic", slot: "", title: "", exercises: [],
                         earliest: "", latest: "", gap: 0, avoidClass: 0, note: ""),
            ]
        )
        let plan = Plan(
            schemaVersion: 6, generated: "", phases: [], exercises: [], supplements: [],
            nutrition: Nutrition(
                targets: Nutrition.Targets(kcal: 0, proteinG: 0, carbsG: 0, fatG: 0, notes: "",
                                            nutrients: Nutrients()),
                templates: [], week: [:], swaps: [:], micronutrients: []
            ),
            dayShape: shape,
            body: BodyMap(ignore: [], groups: []),
            metrics: Metrics(
                baseline: [:], benchmarks: [], scans: [], rmr: nil, calibration: nil,
                compGoal: nil
            ),
            equipment: [], classes: [], recovery: [],
            monthly: MonthlyPlan(weeks: [], checklist: [])
        )

        XCTAssertFalse(plan.isWakeAnchored(eventID: "dinner_supps"),
                        "a bed-anchored tick must not reach implyWake")
        XCTAssertTrue(plan.isWakeAnchored(eventID: "probiotic"),
                       "a wake-anchored tick is the one case that should")
    }

    func testSeedingCreatesASwitchForEveryDayEvent() {
        let shape = DayShape(
            wakeDefault: "07:00", bedTarget: "23:00",
            events: [
                DayEvent(id: "probiotic", kind: "supplement", anchor: "wake", offset: 10,
                         ref: "probiotic", slot: "", title: "", exercises: [],
                         earliest: "", latest: "", gap: 0,
                         avoidClass: 0, note: ""),
                DayEvent(id: "breakfast", kind: "meal", anchor: "wake", offset: 45,
                         ref: "breakfast", slot: "", title: "", exercises: [],
                         earliest: "", latest: "", gap: 0,
                         avoidClass: 0, note: ""),
            ]
        )
        LogStore.seedPreferences(shape, in: context)
        let keys = Set(LogStore.preferences(in: context).keys)

        // The scheduler keys its requests the same way; a mismatch here is a dead switch.
        XCTAssertTrue(keys.contains("supp.probiotic"))
        XCTAssertTrue(keys.contains("meal.breakfast"))
        XCTAssertTrue(keys.contains("prompt.wake"))
        XCTAssertTrue(keys.contains("prompt.sleep"))
        XCTAssertFalse(keys.contains("supp.morning"), "slot-named keys control nothing")
    }
}
