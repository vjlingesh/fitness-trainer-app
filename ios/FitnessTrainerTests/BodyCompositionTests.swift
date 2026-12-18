import Foundation
import XCTest
@testable import FitnessTrainer

/// `BodyComposition` replaced the additive-offset model as what drives the numbers on screen
/// and the lean figure behind the macros. These are the cases that say why it is shaped the
/// way it is, and the guards that keep it from emitting a body that cannot exist.
final class BodyCompositionTests: XCTestCase {

    // Two example scans a year apart. `lean_bmc_lb` 120.0 -> 122.0 over the 365 days between
    // them is where `leanDriftLbPerDay` comes from, the same way a real catalog fits it.
    private let firstScan = Scan(
        date: "2025-01-10", method: "dexa", weightLb: 160.0, fatLb: 40.0,
        leanBmcLb: 120.0, fatPct: 25.0, vatG: 400, bmdTotal: 1.1, bmdTScore: 0.0
    )
    private let secondScan = Scan(
        date: "2026-01-10", method: "dexa", weightLb: 160.0, fatLb: 38.0,
        leanBmcLb: 122.0, fatPct: 23.75, vatG: 380, bmdTotal: 1.1, bmdTScore: 0.0
    )
    private let calibration = Calibration(weightBiasLb: 1.5, leanDriftLbPerDay: 2.0 / 365)

    private var utc: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }

    private func utcDate(_ year: Int, _ month: Int, _ day: Int, hour: Int = 8) -> Date {
        var components = DateComponents()
        components.year = year; components.month = month; components.day = day; components.hour = hour
        return utc.date(from: components)!
    }

    // MARK: - No estimate rather than a wrong one

    /// A catalog with no scans and no `calibration:` is a supported state, and the whole reason
    /// the return type is optional. Nil, not zeros — a zeroed body reads on
    /// screen like a measurement.
    func testNoCalibrationMeansNoEstimate() {
        XCTAssertNil(BodyComposition.projectedLean(
            scans: [secondScan], calibration: nil, on: utcDate(2026, 1, 12), calendar: utc
        ))
        XCTAssertNil(BodyComposition.estimate(
            scans: [secondScan], calibration: nil, scaleWeightLb: 161.5,
            on: utcDate(2026, 1, 12), calendar: utc
        ))
    }

    func testNoScanMeansNoEstimate() {
        XCTAssertNil(BodyComposition.projectedLean(
            scans: [], calibration: calibration, on: utcDate(2026, 1, 12), calendar: utc
        ))
        XCTAssertNil(BodyComposition.estimate(
            scans: [], calibration: calibration, scaleWeightLb: 161.5,
            on: utcDate(2026, 1, 12), calendar: utc
        ))
    }

    /// A morning with nothing weighed still has a lean figure, and that asymmetry is the reason
    /// `projectedLean` is a separate entry point: `EnergyTarget`'s lean scaling must not start
    /// depending on whether someone stood on the scale.
    func testAMissingScaleWeightCostsTheEstimateButNotTheProjection() {
        XCTAssertNotNil(BodyComposition.projectedLean(
            scans: [secondScan], calibration: calibration, on: utcDate(2026, 1, 12), calendar: utc
        ))
        XCTAssertNil(BodyComposition.estimate(
            scans: [secondScan], calibration: calibration, scaleWeightLb: nil,
            on: utcDate(2026, 1, 12), calendar: utc
        ))
    }

    /// An unparseable scan date must not silently become "day zero" — it becomes no estimate,
    /// the same answer as no scan. Same failure mode `BodyCalibration.anchors` guards.
    func testAnUnparseableScanDateYieldsNoEstimate() {
        let broken = Scan(
            date: "January 10, 2026", method: "dexa", weightLb: 160.0, fatLb: 38.0,
            leanBmcLb: 122.0, fatPct: 23.75, vatG: 380, bmdTotal: 1.1, bmdTScore: 0.0
        )
        XCTAssertNil(BodyComposition.projectedLean(
            scans: [broken], calibration: calibration, on: utcDate(2026, 1, 12), calendar: utc
        ))
    }

    // MARK: - The arithmetic

    /// Two days past the second scan at a 161.5 lb scale weight. The figure worth reading is
    /// the body fat: about 23.7% against whatever the scale's own body-fat reading says.
    func testCompositionTwoDaysAfterTheSecondScan() throws {
        let estimate = try XCTUnwrap(BodyComposition.estimate(
            scans: [firstScan, secondScan], calibration: calibration, scaleWeightLb: 161.5,
            on: utcDate(2026, 1, 12), calendar: utc
        ))
        XCTAssertEqual(estimate.daysSinceScan, 2)
        XCTAssertEqual(estimate.trueWeightLb, 160.0, accuracy: 0.0001)
        XCTAssertEqual(estimate.trueLeanLb, 122.010959, accuracy: 0.0001)
        XCTAssertEqual(estimate.trueFatLb, 37.989041, accuracy: 0.0001)
        XCTAssertEqual(estimate.trueFatPct, 23.7432, accuracy: 0.001)
        XCTAssertFalse(estimate.stale)
        XCTAssertFalse(estimate.clamped)
    }

    /// The drift is what the model has instead of the scale's body-fat reading, so it has to
    /// actually accumulate. 100 days is 0.5479 lb of lean, and every pound of it comes off fat.
    func testLeanDriftAccumulatesAndFatAbsorbsIt() throws {
        let near = try XCTUnwrap(BodyComposition.estimate(
            scans: [secondScan], calibration: calibration, scaleWeightLb: 161.5,
            on: utcDate(2026, 1, 10), calendar: utc
        ))
        let later = try XCTUnwrap(BodyComposition.estimate(
            scans: [secondScan], calibration: calibration, scaleWeightLb: 161.5,
            on: utcDate(2026, 4, 20), calendar: utc
        ))
        XCTAssertEqual(later.daysSinceScan, 100)
        XCTAssertEqual(later.trueLeanLb - near.trueLeanLb, 200.0 / 365, accuracy: 0.0001)
        XCTAssertEqual(near.trueFatLb - later.trueFatLb, 200.0 / 365, accuracy: 0.0001)
        // Weight is untouched by the drift — it comes from the scale, minus a constant.
        XCTAssertEqual(later.trueWeightLb, near.trueWeightLb, accuracy: 0.0001)
    }

    /// The newest scan anchors the projection, not the first one in the array and not the one
    /// the caller happened to sort to the front.
    func testTheNewestScanAnchorsRegardlessOfArrayOrder() throws {
        let forward = try XCTUnwrap(BodyComposition.projectedLean(
            scans: [firstScan, secondScan], calibration: calibration,
            on: utcDate(2026, 1, 10), calendar: utc
        ))
        let reversed = try XCTUnwrap(BodyComposition.projectedLean(
            scans: [secondScan, firstScan], calibration: calibration,
            on: utcDate(2026, 1, 10), calendar: utc
        ))
        XCTAssertEqual(forward.leanLb, 122.0, accuracy: 0.0001)
        XCTAssertEqual(reversed.leanLb, forward.leanLb, accuracy: 0.0001)
        XCTAssertEqual(forward.daysSinceScan, 0)
    }

    /// The 365-day span the drift was fitted over, re-run: projecting the first scan forward
    /// must land on the second scan's measured lean. This is the model's own definition and it
    /// is what makes the constant checkable rather than a magic number.
    func testProjectingTheFirstScanForwardReachesTheSecond() throws {
        let projection = try XCTUnwrap(BodyComposition.projectedLean(
            scans: [firstScan], calibration: calibration, on: utcDate(2026, 1, 10), calendar: utc
        ))
        XCTAssertEqual(projection.daysSinceScan, 365)
        XCTAssertEqual(projection.leanLb, secondScan.leanBmcLb, accuracy: 0.01)
    }

    // MARK: - Guards

    /// 180 days is the same threshold `BodyCalibration` uses for a stale anchor. Both sides of
    /// it, because a boundary asserted from one side passes against a comparison inverted.
    func testStalenessFiresPastOneHundredAndEightyDays() throws {
        let fresh = try XCTUnwrap(BodyComposition.projectedLean(
            scans: [secondScan], calibration: calibration,
            on: utcDate(2026, 7, 9), calendar: utc  // 180 days
        ))
        XCTAssertEqual(fresh.daysSinceScan, 180)
        XCTAssertFalse(fresh.stale)

        let stale = try XCTUnwrap(BodyComposition.projectedLean(
            scans: [secondScan], calibration: calibration,
            on: utcDate(2026, 7, 10), calendar: utc  // 181 days
        ))
        XCTAssertEqual(stale.daysSinceScan, 181)
        XCTAssertTrue(stale.stale)
    }

    /// Lean above total weight is not a body. Clamp and flag rather than emit a negative fat
    /// mass — which is what an unguarded model does after enough years of drift, or on a
    /// morning weighed several pounds light.
    func testLeanIsClampedToWeightAndFatNeverGoesNegative() throws {
        let estimate = try XCTUnwrap(BodyComposition.estimate(
            scans: [secondScan], calibration: calibration, scaleWeightLb: 118.0,
            on: utcDate(2026, 1, 10), calendar: utc
        ))
        XCTAssertTrue(estimate.clamped)
        XCTAssertEqual(estimate.trueLeanLb, estimate.trueWeightLb, accuracy: 0.0001)
        XCTAssertEqual(estimate.trueFatLb, 0.0, accuracy: 0.0001)
        XCTAssertEqual(estimate.trueFatPct, 0.0, accuracy: 0.0001)
    }

    /// A scale weight at or under the bias leaves no body to describe. Nil rather than a zero
    /// or negative weight sailing into a percentage.
    func testANonPositiveTrueWeightYieldsNoEstimate() {
        XCTAssertNil(BodyComposition.estimate(
            scans: [secondScan], calibration: calibration, scaleWeightLb: 1.5,
            on: utcDate(2026, 1, 10), calendar: utc
        ))
    }

    /// `calendar` is injected, not read from `.current` — same shape as `BodyCalibration`'s
    /// timezone test. An instant just past UTC midnight is the day after the scan in UTC and
    /// still the scan's own day in Honolulu (UTC−10).
    func testTheCalendarParameterDecidesWhichDayItIs() throws {
        let justPastMidnight = utcDate(2026, 1, 11, hour: 1)

        let underUTC = try XCTUnwrap(BodyComposition.projectedLean(
            scans: [secondScan], calibration: calibration, on: justPastMidnight, calendar: utc
        ))
        XCTAssertEqual(underUTC.daysSinceScan, 1)

        var honolulu = Calendar(identifier: .gregorian)
        honolulu.timeZone = TimeZone(identifier: "Pacific/Honolulu")!
        let underHonolulu = try XCTUnwrap(BodyComposition.projectedLean(
            scans: [secondScan], calibration: calibration, on: justPastMidnight, calendar: honolulu
        ))
        XCTAssertEqual(underHonolulu.daysSinceScan, 0)
    }
}
