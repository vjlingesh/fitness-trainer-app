import Foundation
import XCTest
@testable import FitnessTrainer

/// The goal line: where the recomp is meant to be on a given day, drawn forward from the newest
/// DEXA scan at the rates `metrics.yaml` authors.
final class BodyGoalTests: XCTestCase {

    /// An example scan. 38.0 lb of fat against 122.0 lean is 23.75%.
    private let scan = Scan(
        date: "2026-01-10", method: "dexa", weightLb: 160.0, fatLb: 38.0,
        leanBmcLb: 122.0, fatPct: 23.75, vatG: 380, bmdTotal: 1.1, bmdTScore: 0.0
    )
    private let goal = CompGoal(
        targetFatPct: 15.0, fatLossLbPerWeek: 1.0, leanGainLbPerWeek: 0.25
    )

    /// Day zero is the scan itself, exactly — a goal line that starts anywhere else is drawing
    /// a target the measurement never agreed to.
    func testDayZeroIsTheScan() {
        let point = BodyGoal.projected(scan: scan, goal: goal, daysSinceScan: 0)
        XCTAssertEqual(point.fatLb, 38.0, accuracy: 0.0001)
        XCTAssertEqual(point.leanLb, 122.0, accuracy: 0.0001)
        XCTAssertEqual(point.weightLb, 160.0, accuracy: 0.0001)
    }

    /// Weight is fat + lean and is never authored separately. At these rates the body loses
    /// 1.0 and gains 0.25, so the scale moves 0.75 lb a week — the number that surprises people
    /// on a recomp, and the one the weight chart has to show rather than the fat-loss rate.
    func testWeightIsTheNetOfTheTwoRates() {
        let week = BodyGoal.projected(scan: scan, goal: goal, daysSinceScan: 7)
        XCTAssertEqual(week.fatLb, 37.0, accuracy: 0.0001)
        XCTAssertEqual(week.leanLb, 122.25, accuracy: 0.0001)
        XCTAssertEqual(week.weightLb, 160.0 - 0.75, accuracy: 0.0001)
    }

    /// The whole point of the feature: 15% at the authored rates. Solved rather than stepped,
    /// so this is the check on the algebra — 15.8 weeks, under four months.
    func testWeeksToTarget() {
        let weeks = BodyGoal.weeksToTarget(scan: scan, goal: goal)
        XCTAssertEqual(weeks, 15.77, accuracy: 0.05)
        let arrival = BodyGoal.projected(
            scan: scan, goal: goal, daysSinceScan: Int((weeks * 7).rounded())
        )
        XCTAssertEqual(arrival.fatPct, 15.0, accuracy: 0.05)
    }

    /// Past the target the line holds flat. Without this the shadow keeps descending forever
    /// and the chart quietly restates a 15% goal as "lose fat indefinitely" — at five years it
    /// would draw negative fat.
    func testTheLineFlattensAtTheTarget() {
        let atTarget = BodyGoal.projected(scan: scan, goal: goal, daysSinceScan: 111)
        let muchLater = BodyGoal.projected(scan: scan, goal: goal, daysSinceScan: 1800)
        XCTAssertEqual(muchLater.fatLb, atTarget.fatLb, accuracy: 0.05)
        XCTAssertEqual(muchLater.fatPct, 15.0, accuracy: 0.05)
        XCTAssertGreaterThan(muchLater.fatLb, 0)
    }

    /// A reading logged before the anchoring scan holds at the scan rather than running the
    /// rates backwards. Backwards was the first version: a reading 300 days older projects to
    /// 80.9 lb of fat — 42.1% — and since the chart's y-range spans the goal series, that one
    /// old reading flattens the real line into a smear. It is also a claim about a goal that
    /// did not exist yet.
    func testDaysBeforeTheScanHoldAtTheScan() {
        let before = BodyGoal.projected(scan: scan, goal: goal, daysSinceScan: -14)
        XCTAssertEqual(before.fatLb, 38.0, accuracy: 0.0001)
        XCTAssertEqual(before.leanLb, 122.0, accuracy: 0.0001)

        // The case that motivated it: a year of history behind the scan must not widen the
        // frame by 40 lb.
        let longAgo = BodyGoal.projected(scan: scan, goal: goal, daysSinceScan: -300)
        XCTAssertEqual(longAgo.fatLb, 38.0, accuracy: 0.0001)
        XCTAssertEqual(longAgo.fatPct, 23.75, accuracy: 0.01)
    }

    /// Already at target: the answer is zero weeks, never a negative number. A negative would
    /// draw the goal line backwards out of the frame.
    func testAlreadyAtTargetIsZeroWeeks() {
        let lean = Scan(
            date: "2026-01-10", method: "dexa", weightLb: 150.0, fatLb: 18.0,
            leanBmcLb: 132.0, fatPct: 12.0, vatG: 200, bmdTotal: 1.1, bmdTScore: 0.0
        )
        XCTAssertEqual(BodyGoal.weeksToTarget(scan: lean, goal: goal), 0)
    }

    /// The daily goal: a weekly rate divided by seven, measured from the day before. This is
    /// what the charts draw, and what makes a single morning legible as progress.
    func testTheDailyExpectationIsTheWeeklyRateOverSeven() {
        // A pound of fat a week is an eighth of a pound in a day, near enough.
        XCTAssertEqual(
            BodyGoal.dailyExpectation(previous: 40.0, ratePerWeek: -1.0, days: 1),
            40.0 - 1.0 / 7, accuracy: 0.0001
        )
        // Three days without a reading expects three days of change, not one.
        XCTAssertEqual(
            BodyGoal.dailyExpectation(previous: 40.0, ratePerWeek: -1.0, days: 3),
            40.0 - 3.0 / 7, accuracy: 0.0001
        )
        // A full week lands exactly on the authored weekly rate — the two definitions must not
        // drift apart, since the caption on screen quotes the weekly one.
        XCTAssertEqual(
            BodyGoal.dailyExpectation(previous: 40.0, ratePerWeek: -1.0, days: 7),
            39.0, accuracy: 0.0001
        )
        // Muscle climbs, so a positive rate has to raise the bar rather than lower it.
        XCTAssertEqual(
            BodyGoal.dailyExpectation(previous: 122.0, ratePerWeek: 0.15, days: 7),
            122.15, accuracy: 0.0001
        )
    }

    /// Two readings on one morning expect no change at all. Whole days, so a second weigh-in
    /// is judged against the first rather than against a fraction of a day's target.
    func testASameDayReadingExpectsNoChange() {
        XCTAssertEqual(
            BodyGoal.dailyExpectation(previous: 40.0, ratePerWeek: -1.0, days: 0), 40.0
        )
    }

    /// No goal authored, or no scan to anchor to, means no series at all — nil, not an empty
    /// array.
    func testNoGoalAndNoScanBothGiveNoSeries() {
        let dates = [Date.now]
        XCTAssertNil(BodyGoal.series(scans: [scan], goal: nil, on: dates))
        XCTAssertNil(BodyGoal.series(scans: [], goal: goal, on: dates))
    }

    /// The series is one point per date, in the order given, so a chart can plot it against the
    /// real series by index.
    func testSeriesIsOnePointPerDateInOrder() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let anchor = DateComponents(
            calendar: calendar, year: 2026, month: 1, day: 10, hour: 8
        ).date!
        let dates = (0..<4).map { calendar.date(byAdding: .day, value: $0 * 7, to: anchor)! }
        let series = BodyGoal.series(scans: [scan], goal: goal, on: dates, calendar: calendar)
        XCTAssertEqual(series?.count, 4)
        XCTAssertEqual(series?[0].fatLb ?? 0, 38.0, accuracy: 0.0001)
        XCTAssertEqual(series?[3].fatLb ?? 0, 38.0 - 3.0, accuracy: 0.0001)
    }

    /// The newest scan anchors it, not the first. An old scan would put the goal line a year
    /// of real progress behind the body it is judging.
    func testTheNewestScanAnchorsTheLine() {
        let older = Scan(
            date: "2025-01-10", method: "dexa", weightLb: 160.0, fatLb: 40.0,
            leanBmcLb: 120.0, fatPct: 25.0, vatG: 400, bmdTotal: 1.1, bmdTScore: 0.0
        )
        let series = BodyGoal.series(
            scans: [older, scan], goal: goal, on: [Date.now]
        )
        let direct = BodyGoal.series(scans: [scan], goal: goal, on: [Date.now])
        XCTAssertEqual(series?.first?.fatLb ?? 0, direct?.first?.fatLb ?? -1, accuracy: 0.0001)
    }
}
