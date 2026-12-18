import XCTest
@testable import FitnessTrainer

/// "Four days a week" only means something if a missed day moves rather than vanishes.
final class WeeklyQuotaTests: XCTestCase {

    /// Monday 2026-07-27 through Sunday 2026-08-02.
    private func day(_ offset: Int) -> Date {
        var parts = DateComponents()
        parts.year = 2026; parts.month = 7; parts.day = 27 + offset
        return Calendar.current.date(from: parts)!
    }

    private func key(_ offset: Int) -> String {
        PlanDates.isoDay.string(from: day(offset))
    }

    private func status(_ offset: Int, taken: [Int], target: Int = 4) -> WeeklyQuota.Status {
        WeeklyQuota.status(target: target, on: day(offset), takenDays: Set(taken.map(key)))
    }

    func testNoTargetMeansEveryDay() {
        XCTAssertTrue(WeeklyQuota.status(target: 0, on: day(0), takenDays: []).due)
    }

    /// Walk the week the way it's actually lived: take the dose on the days it's asked for,
    /// and see which days those are. Asking a static question of an empty week instead just
    /// measures the catch-up rule.
    private func daysAsked(target: Int, skipping missed: Set<Int> = []) -> [Int] {
        var taken: Set<Int> = []
        var asked: [Int] = []
        for offset in 0..<7 where status(offset, taken: Array(taken), target: target).due {
            asked.append(offset)
            if !missed.contains(offset) { taken.insert(offset) }
        }
        return asked
    }

    func testFourAWeekSpreadsRatherThanBunching() {
        XCTAssertEqual(daysAsked(target: 4), [0, 2, 4, 6], "Mon, Wed, Fri, Sun")
    }

    func testATakenDayIsNotAskedForAgain() {
        XCTAssertFalse(status(0, taken: [0]).due, "already ticked today")
    }

    func testHittingTheTargetEndsTheWeek() {
        // Four taken by Thursday: Friday and the weekend are clear.
        for offset in 4...6 {
            XCTAssertFalse(status(offset, taken: [0, 1, 2, 3]).due, "day \(offset) still asked")
        }
    }

    func testMissedDosesCatchUpAtTheEndOfTheWeek() {
        // Nothing taken by Thursday: four doses owed, four days left, so every remaining
        // day becomes mandatory instead of the week quietly ending at two.
        for offset in 3...6 {
            let state = status(offset, taken: [])
            XCTAssertTrue(state.due, "day \(offset) should be due")
            XCTAssertTrue(state.mustCatchUp, "day \(offset) should be flagged as catch-up")
        }
    }

    func testAMissedDoseIsRecoveredLaterInTheWeek() {
        // Skip the Monday it asks for. The week still delivers four asks, and picks up the
        // extra day rather than quietly ending at three.
        let asked = daysAsked(target: 4, skipping: [0])
        XCTAssertEqual(asked.count, 5, "one extra ask to replace the skipped dose")
        XCTAssertTrue(asked.contains(5) || asked.contains(3), "the miss lands on a day that was otherwise off")
    }

    func testTheLastDayIsFlaggedWhenTheWeekIsAboutToBeMissed() {
        // Two taken, Sunday left, two still owed: the week is no longer recoverable after
        // today, and the row should say so.
        let sunday = status(6, taken: [0, 2])
        XCTAssertTrue(sunday.due)
        XCTAssertTrue(sunday.mustCatchUp, "Sunday is the last chance to reach four")
    }

    func testTheWeekIsCountedNotTheRollingSevenDays() {
        // Doses from the previous week don't pay for this one.
        let lastWeek = Set((-7 ..< 0).map(key))
        XCTAssertTrue(WeeklyQuota.status(target: 4, on: day(0), takenDays: lastWeek).due)
    }

    func testSummaryReadsAsProgress() {
        XCTAssertEqual(status(4, taken: [0, 2]).summary, "2 of 4 this week")
    }

    func testAThreeADayTargetIsAlsoSpread() {
        XCTAssertEqual(daysAsked(target: 3), [0, 3, 6], "Mon, Thu, Sun")
    }

    func testAWeekOfNothingBecomesMandatoryOnceTheDaysRunOut() {
        // Never ticking anything: the early days follow the spread, then every remaining
        // day turns mandatory as the arithmetic tightens.
        let asked = (0..<7).filter { status($0, taken: []).due }
        XCTAssertEqual(asked, [0, 2, 3, 4, 5, 6])
        XCTAssertTrue(status(3, taken: []).mustCatchUp, "four owed, four days left")
        XCTAssertFalse(status(2, taken: []).mustCatchUp, "still slack on Wednesday")
    }
}
