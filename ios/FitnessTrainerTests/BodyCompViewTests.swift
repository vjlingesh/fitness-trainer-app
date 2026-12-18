import Foundation
import XCTest
@testable import FitnessTrainer

/// `TrendCorrection` takes the first and last of whatever list it is handed, so the "21-day
/// trailing" window only exists if the caller applies it. It didn't: `derive` passed every
/// reading ever logged, which made `minimumReadings` a lifetime count and turned the trend
/// into January-versus-this-morning after a year.
@MainActor
final class BodyCompViewTests: XCTestCase {

    private func reading(daysAgo: Int, weightLb: Double = 161.5, fatPct: Double = 18.0) -> ScaleReading {
        ScaleReading(
            date: Calendar.current.date(byAdding: .day, value: -daysAgo, to: .now)!,
            weightLb: weightLb,
            bodyFatPct: fatPct,
            source: "manual"
        )
    }

    func testReadingsOlderThanTheWindowAreExcluded() {
        // Twelve readings, five days apart: twelve in the log, five inside 21 days. The
        // minimum of ten must be measured against the window, so no suggestion fires.
        let readings = (0..<12).map { reading(daysAgo: $0 * 5) }
        let derived = BodyCompView.derive(readings: readings, scans: [], calibration: nil, compGoal: nil)
        XCTAssertNil(
            derived.trendSuggestion,
            "only 5 of these 12 readings fall in the trailing 21 days"
        )
        // Every reading still charts — the window is the trend's, not the chart's. With no
        // scan there is no modelled series, so the raw weight is what the one chart plots.
        XCTAssertEqual(derived.rawWeight.count, 12)
        XCTAssertTrue(derived.modelled.isEmpty)
    }

    func testTwelveReadingsInsideTheWindowStillFire() {
        // The control for the case above: same count, same flat fat mass against a -0.5
        // lb/week target, all inside the window. Without this, a `nil` from a broken window
        // and a `nil` from a broken engine look the same.
        let readings = (0..<12).map { reading(daysAgo: $0) }
        let derived = BodyCompView.derive(readings: readings, scans: [], calibration: nil, compGoal: nil)
        XCTAssertNotNil(derived.trendSuggestion)
    }

    private let scan = Scan(
        date: "2026-01-10", method: "dexa", weightLb: 160.0, fatLb: 38.0,
        leanBmcLb: 122.0, fatPct: 23.75, vatG: 380, bmdTotal: 1.1, bmdTScore: 0.0
    )
    private let calibration = Calibration(weightBiasLb: 1.5, leanDriftLbPerDay: 2.0 / 365)

    /// The trend is over *weight* now, so a body-fat column that moves the wrong way must not
    /// reach it. Twelve readings inside the window, weight falling steadily, body fat rising:
    /// the old corrected-fat-mass series would have read this as gaining and suggested the
    /// opposite correction.
    func testTheTrendReadsWeightAndNotTheBodyFatColumn() {
        let readings = (0..<12).map { i in
            reading(daysAgo: 11 - i, weightLb: 160.0 - Double(i) * 0.5, fatPct: 17.0 + Double(i) * 0.3)
        }
        let derived = BodyCompView.derive(
            readings: readings, scans: [scan], calibration: calibration, compGoal: nil
        )
        // Losing ~2.1 lb/week against a -0.5 lb/week target: ahead of pace, so ease up.
        XCTAssertNotNil(derived.trendSuggestion)
        XCTAssertGreaterThan(derived.trendSuggestion!.deltaKcal, 0)
    }

    /// A constant weight bias cancels out of a slope, so the suggestion must be identical with
    /// and without a calibration. This is what makes the trend robust to the calibration being
    /// a little wrong, and it is the property a fat-mass series never had.
    func testTheWeightBiasDoesNotChangeTheSuggestion() {
        let readings = (0..<12).map { i in reading(daysAgo: 11 - i, weightLb: 160.0 - Double(i) * 0.5) }
        let withCalibration = BodyCompView.derive(
            readings: readings, scans: [scan], calibration: calibration, compGoal: nil
        )
        let without = BodyCompView.derive(
            readings: readings, scans: [scan], calibration: nil, compGoal: nil
        )
        XCTAssertEqual(withCalibration.trendSuggestion?.deltaKcal, without.trendSuggestion?.deltaKcal)
    }

    /// A catalog with no calibration and no scans. No estimate at all — not a zeroed one, and
    /// not another person's numbers. The raw reading is still carried so the screen can show what was logged.
    func testNoCalibrationMeansNoEstimate() {
        let derived = BodyCompView.derive(
            readings: [reading(daysAgo: 0)], scans: [], calibration: nil, compGoal: nil
        )
        XCTAssertNil(derived.estimate)
        XCTAssertEqual(derived.latestReading?.fatPct, 18.0)
    }

    /// And the control: with both halves present the headline exists and is the model's, not
    /// the scale's 18%.
    func testWithAScanAndCalibrationTheHeadlineIsModelled() {
        let derived = BodyCompView.derive(
            readings: [reading(daysAgo: 0)], scans: [scan], calibration: calibration, compGoal: nil
        )
        XCTAssertNotNil(derived.estimate)
        XCTAssertGreaterThan(derived.estimate!.trueFatPct, 20.0)
    }

    /// The catalog's own rates, which are population figures rather than a measured personal trend —
    /// 1 lb of fat is a 500 kcal/day deficit, 0.15 lb of muscle is the bottom of Aragon's
    /// intermediate range. See `metrics.yaml` for the sourcing.
    private let goal = CompGoal(
        targetFatPct: 15.0, fatLossLbPerWeek: 1.0, leanGainLbPerWeek: 0.15
    )

    /// **The bug this pass exists for.** The charts plotted the raw scale weight and
    /// `BodyCalibration`'s corrected fat. With no scale reading logged on either DEXA day there
    /// are zero anchors, so "corrected body fat" was the scale's own 18% — while the card
    /// directly above it said about 23%. Same screen, two answers, and the charts had the wrong one.
    func testTheChartsPlotTheModelAndNotTheScale() {
        let derived = BodyCompView.derive(
            readings: [reading(daysAgo: 0)], scans: [scan], calibration: calibration,
            compGoal: goal
        )
        let series = BodyCompView.series(derived)
        XCTAssertEqual(series.map(\.title), ["Weight", "Body fat", "Muscle", "Fat"])

        // Weight is de-biased: 161.5 on the scale is 160.0 modelled, never 161.5.
        XCTAssertEqual(series[0].points.last?.value ?? 0, 160.0, accuracy: 0.01)
        // Body fat is the model's ~23%, not the scale's 18%.
        XCTAssertGreaterThan(series[1].points.last?.value ?? 0, 20.0)
        XCTAssertEqual(series[1].points.last?.value ?? 0, derived.estimate?.trueFatPct ?? -1)
    }

    /// Every reading gets its own estimate, on its own date. Estimating once for "now" and
    /// repeating it would draw three flat lines under a row of different dates.
    func testEachReadingIsModelledOnItsOwnDate() {
        let readings = (0..<4).map { i in reading(daysAgo: 3 - i, weightLb: 160.0 - Double(i)) }
        let derived = BodyCompView.derive(
            readings: readings, scans: [scan], calibration: calibration, compGoal: goal
        )
        XCTAssertEqual(derived.modelled.count, 4)
        XCTAssertEqual(Set(derived.modelled.map(\.weightLb)).count, 4)
        // Lean is a projection from the scan, so it moves by the drift alone — a fraction of a
        // pound over four days, while weight moved three. That straight line is the model, not
        // a bug, and this is what pins it.
        let leanSpread = derived.modelled.map(\.leanLb).max()! - derived.modelled.map(\.leanLb).min()!
        XCTAssertLessThan(leanSpread, 0.05)
    }

    /// The goal series is index-aligned with the modelled one — the chart plots them against
    /// the same x positions, so a length mismatch silently mispairs every point.
    func testTheGoalSeriesAlignsWithTheModelledOne() {
        let readings = (0..<5).map { i in reading(daysAgo: 4 - i) }
        let derived = BodyCompView.derive(
            readings: readings, scans: [scan], calibration: calibration, compGoal: goal
        )
        XCTAssertEqual(derived.expectation?.count, derived.modelled.count)
        for series in BodyCompView.series(derived) {
            XCTAssertEqual(series.goal?.count, series.points.count, series.title)
        }
    }

    /// No goal authored: the charts still draw, with no shadow line and no promise about a date.
    func testNoGoalDrawsChartsWithoutAShadow() {
        let derived = BodyCompView.derive(
            readings: [reading(daysAgo: 0)], scans: [scan], calibration: calibration,
            compGoal: nil
        )
        XCTAssertNil(derived.expectation)
        XCTAssertNil(derived.goalNote)
        XCTAssertEqual(BodyCompView.series(derived).count, 4)
        XCTAssertTrue(BodyCompView.series(derived).allSatisfy { $0.goal == nil })
    }

    /// Muscle and fat sit on one row, at half width, under the two full-width charts. They are
    /// one trade — a recomp moves them in opposite directions while the body-fat ratio above
    /// them can sit still — so a layout that separates them loses the only view that shows it.
    func testMuscleAndFatArePairedOnOneRow() {
        let derived = BodyCompView.derive(
            readings: [reading(daysAgo: 0)], scans: [scan], calibration: calibration,
            compGoal: goal
        )
        let rows = BodyCompView.rows(derived)
        XCTAssertEqual(rows.map(\.id), ["Weight", "Body fat", "Muscle|Fat"])
    }

    /// The charts plot a rolling fortnight. Readings older than that are still modelled and
    /// still feed the trend card — they are simply off the left of the chart, which is what
    /// makes the axis mean the same thing every morning.
    func testTheChartsPlotARollingFortnight() {
        let readings = [reading(daysAgo: 30), reading(daysAgo: 20), reading(daysAgo: 5),
                        reading(daysAgo: 0)]
        let derived = BodyCompView.derive(
            readings: readings, scans: [scan], calibration: calibration, compGoal: goal
        )
        XCTAssertEqual(derived.modelled.count, 4, "everything is still modelled")
        let series = BodyCompView.series(derived)
        XCTAssertEqual(series[0].points.count, 2, "only the last fortnight is plotted")
        XCTAssertEqual(series[0].goal?.count, 2, "and its goal marks come with it")
    }

    /// A young log fills the frame. Holding the axis open at a fortnight regardless drew the
    /// whole trend into the right-hand fifth of the panel and left four fifths empty, which
    /// reads as missing data rather than as a log that started on Friday.
    func testAShortLogGetsAShortAxis() {
        let readings = [reading(daysAgo: 2), reading(daysAgo: 1), reading(daysAgo: 0)]
        let derived = BodyCompView.derive(
            readings: readings, scans: [scan], calibration: calibration, compGoal: goal
        )
        let span = derived.window.upperBound.timeIntervalSince(derived.window.lowerBound)
        XCTAssertEqual(span / 86400, 2, accuracy: 0.01, "the axis is the log's own two days")
        XCTAssertEqual(BodyCompView.series(derived)[0].points.count, 3, "and all of it plots")
    }

    /// The ceiling still holds: past a fortnight of history the axis stops widening.
    func testALongLogStillStopsAtAFortnight() {
        let readings = (0..<40).map { reading(daysAgo: 39 - $0) }
        let derived = BodyCompView.derive(
            readings: readings, scans: [scan], calibration: calibration, compGoal: goal
        )
        let span = derived.window.upperBound.timeIntervalSince(derived.window.lowerBound)
        XCTAssertEqual(span / 86400, 14, accuracy: 0.01)
    }

    /// The two edges are asymmetric on purpose. A log that *stopped* three days ago keeps the
    /// right edge at today, because that gap is the fact that you stopped weighing yourself —
    /// ending the axis at the last reading would hide it. A log that *started* recently has no
    /// such fact to tell.
    func testAStaleLogKeepsTodayAsTheRightEdge() {
        let readings = [reading(daysAgo: 6), reading(daysAgo: 5), reading(daysAgo: 4)]
        let derived = BodyCompView.derive(
            readings: readings, scans: [scan], calibration: calibration, compGoal: goal
        )
        XCTAssertEqual(
            derived.window.upperBound.timeIntervalSinceNow, 0, accuracy: 1,
            "the right edge is now, not the last reading"
        )
    }

    /// Two readings on one morning span zero seconds, and every x position would divide by it.
    func testASingleDaysReadingsStillGetAnAxis() {
        let readings = [reading(daysAgo: 0, weightLb: 161.5), reading(daysAgo: 0, weightLb: 161.0)]
        let derived = BodyCompView.derive(
            readings: readings, scans: [scan], calibration: calibration, compGoal: goal
        )
        XCTAssertGreaterThanOrEqual(
            derived.window.upperBound.timeIntervalSince(derived.window.lowerBound), 86400 - 1
        )
    }

    /// The expectation is built over the whole log, so the oldest reading *on* the chart is
    /// judged against the reading before it rather than losing its verdict to the window edge.
    /// Windowing first and expecting second would silently make the left-most day unjudgeable.
    func testTheFirstPlottedDayIsJudgedAgainstTheReadingBeforeTheWindow() {
        let readings = [
            reading(daysAgo: 16, weightLb: 160.0),
            reading(daysAgo: 13, weightLb: 159.0),
            reading(daysAgo: 0, weightLb: 158.0),
        ]
        let derived = BodyCompView.derive(
            readings: readings, scans: [scan], calibration: calibration, compGoal: goal
        )
        let weight = BodyCompView.series(derived)[0]
        XCTAssertEqual(weight.points.count, 2)
        // 160 -> 159 over three days: the bar asked for 0.85/7 x 3 = 0.36 lb, so the first
        // plotted day is a good one, and it can only be known as one from a reading outside
        // the window. `expected`, not `goal` — the plan line starts *on* the first plotted
        // reading by definition and would say nothing about the day before it.
        let expected = try? XCTUnwrap(weight.expected?.first?.value)
        XCTAssertEqual(expected ?? 0, 160.0 - 1.5 - 0.85 / 7 * 3, accuracy: 0.001)
    }

    /// Muscle climbs and cannot be judged; everything else falls and can. Getting either flag
    /// wrong paints the wash on the wrong days, which is worse than not painting it.
    func testTheDirectionAndJudgeabilityOfEachSeries() {
        let derived = BodyCompView.derive(
            readings: [reading(daysAgo: 1), reading(daysAgo: 0)], scans: [scan],
            calibration: calibration, compGoal: goal
        )
        let series = BodyCompView.series(derived)
        XCTAssertEqual(series.map(\.lowerIsBetter), [true, true, false, true])
        // Lean is a projection at a fixed drift: the verdict would be decided by two constants
        // before the day started, and the panel would be red every day forever.
        XCTAssertEqual(series.map(\.judgeable), [true, true, false, true])
    }

    /// **The drawn line is the plan, and it is continuous.** It was originally the per-day bar
    /// itself, drawn as a tick from each reading to the next day's target — and those ticks
    /// cannot join up, because each starts at an actual reading while the one before it ended
    /// at a target that reading missed. The gap between them is exactly the miss, which is
    /// honest and reads as a rendering fault.
    func testThePlanLineIsOneContinuousRunFromTheFirstReading() {
        let readings = (0..<5).map { i in reading(daysAgo: 4 - i, weightLb: 160.0 - Double(i)) }
        let derived = BodyCompView.derive(
            readings: readings, scans: [scan], calibration: calibration, compGoal: goal
        )
        let weight = BodyCompView.series(derived)[0]
        let plan = try? XCTUnwrap(weight.goal)
        // It starts *on* the first reading: the plan is "from here, at this rate", so starting
        // anywhere else claims you were behind on the day the chart begins.
        XCTAssertEqual(plan?.first?.value ?? -1, weight.points.first?.value ?? -2, accuracy: 0.0001)
        // And every step is the same size — one line at one rate, not a series of re-anchored
        // hops. 0.85 lb a week is fat 1.0 down against lean 0.15 up.
        let steps = zip(plan ?? [], (plan ?? []).dropFirst()).map { $1.value - $0.value }
        for step in steps {
            XCTAssertEqual(step, -0.85 / 7, accuracy: 0.0001)
        }
    }

    /// The two lines are different questions and must not be the same numbers: the plan is
    /// cumulative from the first plotted day, the bar re-anchors to yesterday every morning.
    func testThePlanAndTheDailyBarAreNotTheSameSeries() {
        let readings = [
            reading(daysAgo: 3, weightLb: 160.0),
            reading(daysAgo: 2, weightLb: 161.0),  // a bad day, so the two must diverge
            reading(daysAgo: 1, weightLb: 160.8),
            reading(daysAgo: 0, weightLb: 160.6),
        ]
        let derived = BodyCompView.derive(
            readings: readings, scans: [scan], calibration: calibration, compGoal: goal
        )
        let weight = BodyCompView.series(derived)[0]
        // The bar follows the body up after the bad day; the plan does not.
        XCTAssertGreaterThan(
            weight.expected?[2].value ?? 0, weight.goal?[2].value ?? .infinity,
            "the daily bar re-anchors to a bad day, the plan holds its line"
        )
    }

    /// The verdict itself: a day that beat its own target is ahead, one that missed is behind,
    /// and a day exactly on target is ahead rather than behind.
    func testADayIsAheadOnlyWhenItBeatsItsOwnTarget() {
        let window = Date.now.addingTimeInterval(-86400 * 14)...Date.now
        // The verdict reads `expected` — the per-day bar — and never the drawn plan line, so
        // this passes nil for `goal`: a chart with a plan drawn on it and no bar to judge
        // against must colour nothing.
        func chart(_ values: [Double], goal: [Double], lowerIsBetter: Bool) -> TrendChart {
            let dates = values.indices.map { Date.now.addingTimeInterval(Double($0) * 86400) }
            return TrendChart(
                title: "t", unit: "lb",
                points: values.indices.map { .init(date: dates[$0], value: values[$0]) },
                goal: nil,
                expected: goal.indices.map { .init(date: dates[$0], value: goal[$0]) },
                lowerIsBetter: lowerIsBetter, window: window, note: nil, phase: nil
            )
        }
        // Falling series: under target is ahead, over is behind.
        let falling = chart([100, 98.5, 99.9], goal: [100, 99.0, 99.0], lowerIsBetter: true)
        XCTAssertNil(falling.ahead(0), "the first reading has nothing before it")
        XCTAssertEqual(falling.ahead(1), true)
        XCTAssertEqual(falling.ahead(2), false)

        // Climbing series: the same numbers must read the other way round.
        let climbing = chart([100, 100.5, 100.1], goal: [100, 100.3, 100.3], lowerIsBetter: false)
        XCTAssertEqual(climbing.ahead(1), true)
        XCTAssertEqual(climbing.ahead(2), false)

        // Exactly on target is on target.
        XCTAssertEqual(chart([100, 99.0], goal: [100, 99.0], lowerIsBetter: true).ahead(1), true)

        // And nothing is judged where the wash is switched off.
        var unjudged = chart([100, 98.5], goal: [100, 99.0], lowerIsBetter: true)
        unjudged.judgeable = false
        XCTAssertNil(unjudged.ahead(1))
    }

    /// The curve through the points may not invent a reading. Catmull-Rom does: a local minimum
    /// gets a curve that dips below the lowest point, so the chart shows a body fat that was
    /// never measured. Fritsch-Carlson flattens the tangent at a turning point instead.
    func testTheCurveCannotOvershootATurningPoint() {
        let points = [
            CGPoint(x: 0, y: 100), CGPoint(x: 10, y: 50), CGPoint(x: 20, y: 100),
        ]
        let tangents = TrendChart.monotoneTangents(points)
        XCTAssertEqual(tangents[1], 0, "the turning point is flat, so the curve cannot overshoot")
    }

    /// With nothing to model there is one chart and nothing to pair it with — the layout must
    /// not reach for a second series that does not exist.
    func testTheFallbackChartIsNotPaired() {
        let derived = BodyCompView.derive(
            readings: [reading(daysAgo: 0)], scans: [], calibration: nil, compGoal: nil
        )
        XCTAssertEqual(BodyCompView.rows(derived).map(\.id), ["Weight"])
    }

    /// A catalog with no scans again, at the chart layer: no scan means no composition to plot, so one chart
    /// of raw weight and no body-fat or lean line invented from a scale that cannot measure it.
    func testNoScanLeavesOneRawWeightChart() throws {
        let derived = BodyCompView.derive(
            readings: [reading(daysAgo: 1), reading(daysAgo: 0)], scans: [], calibration: nil,
            compGoal: nil
        )
        let series = BodyCompView.series(derived)
        XCTAssertEqual(series.map(\.title), ["Weight"])
        XCTAssertEqual(series[0].points.last?.value, 161.5)
        XCTAssertNil(series[0].goal)
        XCTAssertTrue(try XCTUnwrap(series[0].note).contains("No DEXA scan"))
    }

    /// The other way to have no composition, and it must not be explained as the first. Telling
    /// someone with two DEXA scans that they have none is a wrong answer that looks like a right
    /// one — and a fallback keyed on the wrong condition passes a test that only ever sets both.
    func testScansWithNoCalibrationSayWhichHalfIsMissing() throws {
        let derived = BodyCompView.derive(
            readings: [reading(daysAgo: 1), reading(daysAgo: 0)], scans: [scan],
            calibration: nil, compGoal: nil
        )
        let series = BodyCompView.series(derived)
        XCTAssertEqual(series.map(\.title), ["Weight"])
        let note = try XCTUnwrap(series[0].note)
        XCTAssertTrue(note.contains("No calibration"), note)
        XCTAssertFalse(note.contains("No DEXA scan"), note)
    }

    /// The card and the chart header print the same number. The card used to estimate at `now`
    /// while the charts modelled each reading on its own morning, so a reading a week old gave
    /// the two different projected leans — the same "one screen, two answers" defect this pass
    /// was opened to fix, an order of magnitude smaller. A `daysAgo: 0` reading cannot see it.
    func testTheCardAndTheChartAgreeOnAnOlderReading() {
        let derived = BodyCompView.derive(
            readings: [reading(daysAgo: 7)], scans: [scan], calibration: calibration,
            compGoal: goal
        )
        let series = BodyCompView.series(derived)
        XCTAssertEqual(series[1].points.last?.value, derived.estimate?.trueFatPct)
        XCTAssertEqual(series[2].points.last?.value, derived.estimate?.trueLeanLb)
        XCTAssertEqual(series[3].points.last?.value, derived.estimate?.trueFatLb)
    }

    /// The countdown is stated, and it is the authored rates that produce it — not a round
    /// number, and not one that re-bases itself on today so the target keeps its distance.
    func testTheGoalNoteNamesTheRatesAndALandingDate() throws {
        let derived = BodyCompView.derive(
            readings: [reading(daysAgo: 0)], scans: [scan], calibration: calibration,
            compGoal: goal
        )
        let note = try XCTUnwrap(derived.goalNote)
        XCTAssertTrue(note.contains("1.00"), note)
        XCTAssertTrue(note.contains("0.15"), note)
        XCTAssertTrue(note.contains("15%"), note)
        XCTAssertTrue(note.contains("2026"), note)
    }

    /// And once the target is met the note says so rather than naming a date in the past.
    func testAtTargetTheNoteSaysSo() {
        let leanScan = Scan(
            date: "2026-01-10", method: "dexa", weightLb: 150.0, fatLb: 18.0,
            leanBmcLb: 132.0, fatPct: 12.0, vatG: 200, bmdTotal: 1.1, bmdTScore: 0.0
        )
        let derived = BodyCompView.derive(
            readings: [reading(daysAgo: 0)], scans: [leanScan], calibration: calibration,
            compGoal: goal
        )
        XCTAssertEqual(derived.goalNote, "Target of 15% reached.")
    }

    // MARK: - Axis resolution

    private func chart(_ values: [Double]) -> TrendChart {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let points = values.enumerated().map { index, value in
            TrendChart.Point(
                date: start.addingTimeInterval(Double(index) * 86400), value: value
            )
        }
        return TrendChart(
            title: "Muscle mass", unit: "lb", points: points, goal: nil, expected: nil,
            window: start...start.addingTimeInterval(Double(values.count) * 86400),
            note: nil, phase: nil
        )
    }

    /// A lean series climbs a few thousandths of a pound a day, so a fortnight of it spans well under a pound. The
    /// axis has to frame that span rather than a rounded pound around it, or a real climb is
    /// drawn as a flat line.
    func testATightSeriesFillsTheFrame() {
        let bounds = chart([120.40, 120.45, 120.55]).bounds
        XCTAssertEqual(bounds.lo, 120.40, accuracy: 0.0001)
        XCTAssertEqual(bounds.hi, 120.55, accuracy: 0.0001)
    }

    /// And the labels naming those ends must differ. At one decimal both printed "120.5" — the
    /// same number twice, which is what reads as a chart that never moves.
    func testTheAxisLabelsCarryEnoughDecimalsToDiffer() {
        XCTAssertEqual(chart([120.40, 120.45, 120.50]).tickDecimals, 3)
        XCTAssertEqual(chart([120.2, 120.5]).tickDecimals, 2)
        XCTAssertEqual(chart([160.0, 162.5]).tickDecimals, 1)
    }

    /// The invariant the ladder exists for, stated directly and over the spans that actually
    /// occur: whatever the series, the two ends of the axis do not print the same string.
    func testTheTwoEndsOfTheAxisNeverPrintTheSameNumber() {
        for span in [0.01, 0.05, 0.1, 0.19, 0.2, 0.5, 1.9, 2.0, 5.0] {
            let panel = chart([120.0, 120.0 + span])
            let hi = String(format: "%.\(panel.tickDecimals)f", panel.bounds.hi)
            let lo = String(format: "%.\(panel.tickDecimals)f", panel.bounds.lo)
            XCTAssertNotEqual(hi, lo, "a \(span) lb span printed \(hi) at both ends")
        }
    }

    /// A genuinely flat series still needs a span to divide by, but a tenth of a pound of it —
    /// the old pound-wide pad put every real day inside the middle twentieth of the frame.
    func testAFlatSeriesGetsATenthOfAPound() {
        let bounds = chart([120.5, 120.5]).bounds
        XCTAssertEqual(bounds.hi - bounds.lo, 0.1, accuracy: 0.0001)
    }

    // MARK: - Backdated entry

    /// A morning missed and typed in on Wednesday belongs on Monday. The picker names a day and
    /// carries the clock time it opened with, so the day is what decides.
    func testABackdatedReadingIsStampedOnTheDayThePickerNames() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let monday = now.addingTimeInterval(-2 * 86400)
        let stamp = ScaleReadingEntrySheet.stamp(picked: monday, existing: nil, now: now)
        XCTAssertEqual(stamp, monday)
    }

    /// Logged today, stamped now — the same rule `LogStore.stamp(on:)` states for every other
    /// row in the app.
    func testTodaysReadingIsStampedAtTheMomentItIsLogged() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let todayAsThePickerReportsIt = Calendar.current.startOfDay(for: now)
        let stamp = ScaleReadingEntrySheet.stamp(
            picked: todayAsThePickerReportsIt, existing: nil, now: now
        )
        XCTAssertEqual(stamp, now)
    }

    /// And correcting a number on an existing row leaves its own stamp alone. Restamping it to
    /// now would move a Monday reading logged at 7am to whenever the typo was noticed, which the
    /// charts plot as a different morning.
    func testEditingAReadingKeepsTheTimeItWasLoggedAt() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let loggedAt = now.addingTimeInterval(-6 * 3600)
        let stamp = ScaleReadingEntrySheet.stamp(
            picked: Calendar.current.startOfDay(for: now), existing: loggedAt, now: now
        )
        XCTAssertEqual(stamp, loggedAt)
    }

    /// Moving an existing row to another day does restamp it — that is the whole point of the
    /// picker being editable on a row that already exists.
    func testMovingAReadingToAnotherDayRestampsIt() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let loggedAt = now.addingTimeInterval(-6 * 3600)
        let sunday = now.addingTimeInterval(-3 * 86400)
        let stamp = ScaleReadingEntrySheet.stamp(picked: sunday, existing: loggedAt, now: now)
        XCTAssertEqual(stamp, sunday)
    }

    /// The prefilled text is what `save` parses back, so it has to be lossless. Printing every
    /// field at one decimal would rewrite a reading logged at 183.46 lb to 183.5 the moment
    /// someone opened it and tapped Save with nothing touched.
    func testPrefillingAFieldSurvivesTheRoundTrip() throws {
        for value in [183.46, 18.25, 0.05, 161.0, 161.2] {
            let text = ScaleReadingEntrySheet.field(value)
            let parsed = try XCTUnwrap(Double(text), "\(value) printed as \(text)")
            XCTAssertEqual(parsed, value, accuracy: 0.0000001, "\(value) printed as \(text)")
        }
        XCTAssertEqual(ScaleReadingEntrySheet.field(161.2), "161.2")
        XCTAssertEqual(ScaleReadingEntrySheet.field(nil as Double?), "")
    }

    /// An emptied optional field clears the stored number; one that no longer parses keeps it.
    /// A decimal pad can produce "1.2.3", and dropping a logged value on a typo is silent.
    func testAnUnparseableOptionalFieldKeepsWhatWasStored() {
        XCTAssertNil(ScaleReadingEntrySheet.optional("", keeping: 23.1))
        XCTAssertEqual(ScaleReadingEntrySheet.optional("22.4", keeping: 23.1), 22.4)
        XCTAssertEqual(ScaleReadingEntrySheet.optional("1.2.3", keeping: 23.1), 23.1)
        XCTAssertEqual(ScaleReadingEntrySheet.optional("x", keeping: 7), 7)
        XCTAssertNil(ScaleReadingEntrySheet.optional("", keeping: 7))
    }
}
