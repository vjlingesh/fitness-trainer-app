import XCTest
@testable import FitnessTrainer

/// Notification Centre should only ever hold today. The centre itself can't be driven from
/// a test, so the day-matching that decides what gets cleared is split out and tested here.
final class NotificationHygieneTests: XCTestCase {

    func testYesterdaysNotificationsAreStale() {
        let delivered = [
            "2026-07-29.morning_supps",
            "2026-07-29.winddown",
            "2026-07-30.morning_supps",
        ]
        let stale = ReminderScheduler.staleIdentifiers(delivered: delivered, today: "2026-07-30")
        XCTAssertEqual(stale, ["2026-07-29.morning_supps", "2026-07-29.winddown"])
    }

    func testTodaysNotificationsSurvive() {
        let delivered = ["2026-07-30.lunch", "2026-07-30.prompt.wake"]
        XCTAssertEqual(
            ReminderScheduler.staleIdentifiers(delivered: delivered, today: "2026-07-30"), []
        )
    }

    func testASimilarDatePrefixIsNotMistakenForToday() {
        // Prefix matching without the separator would keep 2026-07-3 while clearing others.
        let delivered = ["2026-07-3.oops", "2026-07-300.oops"]
        let stale = ReminderScheduler.staleIdentifiers(delivered: delivered, today: "2026-07-30")
        XCTAssertEqual(stale.count, 2, "only an exact day plus a dot counts as today")
    }

    func testAnEmptyCentreIsFine() {
        XCTAssertEqual(ReminderScheduler.staleIdentifiers(delivered: [], today: "2026-07-30"), [])
    }
}
