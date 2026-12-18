import Foundation
import XCTest
@testable import FitnessTrainer

/// The two surfaces a rolled session had to reach after the engine: the notification queue,
/// which is armed a week ahead of the rotation state it depends on, and the week grid, which
/// draws from the template and so read a moved session as a missed one.
final class RotationSurfacesTests: XCTestCase {

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: 9))!
    }

    private func loadPlan() throws -> Plan {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("FitnessTrainer/Resources/plan.json")
        return try JSONDecoder().decode(Plan.self, from: Data(contentsOf: url))
    }

    private func slot(_ title: String, kind: String = "strength", optional: Bool = false) -> Slot {
        Slot(
            kind: kind, title: title, timeOfDay: "AM", time: "", detail: "",
            optional: optional, muscles: ["glutes"], exerciseIds: ["rdl"],
            warmupIds: [], cooldownIds: [], creditsExposure: true, ref: ""
        )
    }

    private func log(_ title: String, on dayKey: String, done: Bool = true) -> SessionLog {
        let row = SessionLog(
            date: date(2026, 8, 17), slotTitle: title, kind: "strength",
            muscles: ["glutes"], done: done
        )
        row.dayKey = dayKey
        return row
    }

    // MARK: - Notifications

    func testAQueueBuiltYesterdayIsStale() {
        // Nothing else would trigger a rebuild overnight: recovery debt decays by the hour,
        // so which session tomorrow contains changes with no user action at all.
        let built = PlanDates.isoDay.string(from: date(2026, 8, 18))
        XCTAssertTrue(ReminderScheduler.isStale(lastBuilt: built, now: date(2026, 8, 19)))
    }

    func testAQueueBuiltThisMorningIsNotStale() {
        let built = PlanDates.isoDay.string(from: date(2026, 8, 19))
        XCTAssertFalse(ReminderScheduler.isStale(lastBuilt: built, now: date(2026, 8, 19)))
    }

    func testAQueueNeverBuiltIsStale() {
        XCTAssertTrue(ReminderScheduler.isStale(lastBuilt: nil, now: date(2026, 8, 19)))
    }

    @MainActor
    func testTheSessionReminderNamesTheRolledSessionNotTheTemplates() throws {
        let store = PlanStore(plan: try loadPlan())
        // A Tuesday in phase 1, whose template plans no strength session of its own.
        let tuesday = date(2026, 8, 11)
        let rolled = try XCTUnwrap(
            store.phase(on: tuesday).day("Mon")?.slots.first { $0.creditsExposure }
        )

        let requests = ReminderScheduler.requests(
            for: tuesday, store: store,
            preferences: ["session": ReminderPreference(key: "session", hour: 7, minute: 0)],
            wake: tuesday, slots: [rolled.asOptionalOffer()]
        )

        XCTAssertTrue(
            requests.contains { $0.content.title.contains(rolled.title) },
            "a reminder for a session that isn't the one being offered is worse than none"
        )
    }

    @MainActor
    func testWithoutAResolverTheSchedulerStillFallsBackToTheTemplate() throws {
        // The default path, for a caller with no log rows: unchanged behaviour.
        let store = PlanStore(plan: try loadPlan())
        let monday = date(2026, 8, 10)
        let requests = ReminderScheduler.requests(
            for: monday, store: store,
            preferences: ["session": ReminderPreference(key: "session", hour: 7, minute: 0)],
            wake: monday
        )
        let planned = store.slots(on: monday).first { $0.creditsExposure }
        XCTAssertTrue(requests.contains { $0.content.title.contains(planned?.title ?? "—") })
    }

    // MARK: - The week grid

    func testASessionDoneOnAnotherDayIsMovedRatherThanMissed() {
        let lower = slot("Lower A")
        XCTAssertFalse(
            WeekView.isMissed(slot: lower, log: nil, dayKey: "Mon", todayKey: "Fri", doneOn: "Tue"),
            "it rolled to Tuesday and was done — Monday is not a miss"
        )
    }

    func testASessionDoneNowhereIsStillMissed() {
        let lower = slot("Lower A")
        XCTAssertTrue(
            WeekView.isMissed(slot: lower, log: nil, dayKey: "Mon", todayKey: "Fri", doneOn: nil)
        )
    }

    func testADayWhoseWholeSessionMovedIsNotAMissedDay() {
        XCTAssertFalse(
            WeekView.isDayMissed(
                trainingSlots: [slot("Lower A")], logs: [], dayKey: "Mon", todayKey: "Fri",
                doneElsewhere: ["Lower A"]
            )
        )
    }

    func testADayIsStillMissedWhenOnlySomeOfItMoved() {
        XCTAssertTrue(
            WeekView.isDayMissed(
                trainingSlots: [slot("Lower A"), slot("Upper A")], logs: [],
                dayKey: "Mon", todayKey: "Fri", doneElsewhere: ["Lower A"]
            ),
            "one of the two turned up elsewhere; the other simply didn't happen"
        )
    }

    func testTheOldMissedRuleIsUnchangedWhenNothingMoved() {
        // The default argument keeps every existing call site meaning what it meant.
        XCTAssertTrue(
            WeekView.isDayMissed(
                trainingSlots: [slot("Lower A")], logs: [], dayKey: "Mon", todayKey: "Fri"
            )
        )
        XCTAssertFalse(
            WeekView.isDayMissed(
                trainingSlots: [slot("Lower A", optional: true)], logs: [],
                dayKey: "Mon", todayKey: "Fri"
            ),
            "an optional slot was never a miss"
        )
    }
}
