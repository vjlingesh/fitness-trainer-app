import XCTest
@testable import FitnessTrainer

final class BodyCalibrationTests: XCTestCase {

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 8) -> Date {
        var c = DateComponents()
        c.year = y; c.month = m; c.day = d; c.hour = h
        return Calendar.current.date(from: c)!
    }

    /// Builds a fixture `Date` from explicit UTC components, independent of the machine's
    /// local timezone — for pinning `anchors(timeZone:)` itself, `date(...)` above (which
    /// reads `Calendar.current`) would be circular.
    private func utcDate(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        var c = DateComponents()
        c.year = y; c.month = m; c.day = d; c.hour = h; c.minute = min
        return cal.date(from: c)!
    }

    private func scan(_ y: Int, _ m: Int, _ d: Int, fatPct: Double) -> Scan {
        Scan(
            date: "\(y)-\(String(format: "%02d", m))-\(String(format: "%02d", d))",
            method: "dexa", weightLb: 160, fatLb: 40, leanBmcLb: 120, fatPct: fatPct,
            vatG: 400, bmdTotal: 1.1, bmdTScore: 0.0
        )
    }

    private func reading(_ at: Date, fatPct: Double) -> BodyCalibration.Reading {
        .init(date: at, bodyFatPct: fatPct)
    }

    func testNoScansMeansUncalibrated() {
        let correction = BodyCalibration.correctedFatPct(
            for: reading(date(2026, 1, 10), fatPct: 18.0),
            anchors: []
        )
        guard case .uncalibrated(let raw) = correction else {
            return XCTFail("expected .uncalibrated")
        }
        XCTAssertEqual(raw, 18.0)
    }

    func testScanWithNoSameDayReadingContributesNoAnchor() {
        let anchors = BodyCalibration.anchors(
            scans: [scan(2025, 1, 10, fatPct: 25.0)],
            readings: [reading(date(2026, 1, 10), fatPct: 18.0)]  // a year later
        )
        XCTAssertTrue(anchors.isEmpty)
    }

    func testScanWithSameDayReadingYieldsOffset() {
        let anchors = BodyCalibration.anchors(
            scans: [scan(2026, 1, 10, fatPct: 24.0)],
            readings: [reading(date(2026, 1, 10), fatPct: 18.0)]
        )
        XCTAssertEqual(anchors.count, 1)
        XCTAssertEqual(anchors[0].offsetPct, 6.0, accuracy: 0.01)
    }

    func testSingleAnchorAppliesFlatEverywhere() {
        let anchors = BodyCalibration.anchors(
            scans: [scan(2026, 1, 10, fatPct: 24.0)],
            readings: [reading(date(2026, 1, 10), fatPct: 18.0)]
        )
        let correction = BodyCalibration.correctedFatPct(
            for: reading(date(2026, 1, 17), fatPct: 19.0),
            anchors: anchors
        )
        guard case .corrected(let raw, let value, let stale) = correction else {
            return XCTFail("expected .corrected")
        }
        XCTAssertEqual(raw, 19.0)
        XCTAssertEqual(value, 25.0, accuracy: 0.01)
        XCTAssertFalse(stale)
    }

    func testTwoAnchorsInterpolate() {
        let anchors = BodyCalibration.anchors(
            scans: [scan(2025, 1, 10, fatPct: 25.0), scan(2026, 1, 10, fatPct: 24.0)],
            readings: [
                reading(date(2025, 1, 10), fatPct: 20.0),
                reading(date(2026, 1, 10), fatPct: 18.0),
            ]
        )
        // Offset at first anchor: +5.0. Offset at second: +6.0. Midpoint date -> midpoint offset.
        // The gap between the two anchor dates is 365 days; derive the midpoint from the
        // anchors themselves rather than hardcoding a day count that would silently go stale.
        let firstAnchor = date(2025, 1, 10)
        let secondAnchor = date(2026, 1, 10)
        let totalDays = Calendar.current.dateComponents(
            [.day], from: firstAnchor, to: secondAnchor
        ).day!
        let midpoint = Calendar.current.date(
            byAdding: .day, value: totalDays / 2, to: firstAnchor
        )!
        let correction = BodyCalibration.correctedFatPct(
            for: reading(midpoint, fatPct: 20.0), anchors: anchors
        )
        guard case .corrected(_, let value, _) = correction else {
            return XCTFail("expected .corrected")
        }
        XCTAssertEqual(value, 20.0 + 5.5, accuracy: 0.2)
    }

    func testTheDayAfterTheScanDoesNotPair() {
        // The pairing rule is same calendar day, not a +/-24h span. Midnight on the 11th is
        // 16h from an 08:00 scan-day reading and would have paired under the old span rule
        // from one side only - the two apps disagreed about which side, because droid stores
        // a reading at start-of-day and ios at capture time.
        let anchors = BodyCalibration.anchors(
            scans: [scan(2026, 1, 10, fatPct: 24.0)],
            readings: [reading(date(2026, 1, 11, 0), fatPct: 18.0)]
        )
        XCTAssertTrue(anchors.isEmpty)
    }

    func testAnyTimeOnTheScanDayPairs() {
        // The other end of the same rule: a late-evening reading is still the scan's day.
        let anchors = BodyCalibration.anchors(
            scans: [scan(2026, 1, 10, fatPct: 24.0)],
            readings: [reading(date(2026, 1, 10, 23), fatPct: 18.0)]
        )
        XCTAssertEqual(anchors.count, 1)
    }

    func testTheEarliestReadingOfTheScanDayIsTheOneThatPairs() {
        // Two readings on the scan's day: the rule picks the earliest rather than leaving it
        // to list order, which is what made droid's tie a coin toss.
        let anchors = BodyCalibration.anchors(
            scans: [scan(2026, 1, 10, fatPct: 24.0)],
            readings: [
                reading(date(2026, 1, 10, 21), fatPct: 19.5),
                reading(date(2026, 1, 10, 7), fatPct: 18.0),
            ]
        )
        XCTAssertEqual(anchors.count, 1)
        XCTAssertEqual(anchors[0].offsetPct, 6.0, accuracy: 0.01)
    }

    func testTimeZoneParameterControlsScanDateParsing() {
        // Pins that `timeZone:` is actually injected into date-string parsing rather than
        // read from `.current` internally. Same scan date string, same reading instant, two
        // far-apart fixed zones -- the outcome must differ, and it must differ the way the
        // arithmetic says, not just "differently somehow".
        let kiritimati = TimeZone(identifier: "Pacific/Kiritimati")!  // UTC+14
        let farWest = TimeZone(identifier: "Etc/GMT+12")!             // UTC-12
        let readingInstant = utcDate(2026, 1, 10, 11, 0)               // 2026-01-10T11:00:00Z

        // Under UTC+14 the reading instant is 2026-01-11T01:00 local -- the scan's own day.
        let pairedUnderKiritimati = BodyCalibration.anchors(
            scans: [scan(2026, 1, 11, fatPct: 24.0)],
            readings: [reading(readingInstant, fatPct: 18.0)],
            timeZone: kiritimati
        )
        XCTAssertEqual(pairedUnderKiritimati.count, 1)

        // Under UTC-12 the same instant is 2026-01-09T23:00 local -- two days off the scan.
        let unpairedUnderFarWest = BodyCalibration.anchors(
            scans: [scan(2026, 1, 11, fatPct: 24.0)],
            readings: [reading(readingInstant, fatPct: 18.0)],
            timeZone: farWest
        )
        XCTAssertTrue(unpairedUnderFarWest.isEmpty)
    }

    func testAnchorOlderThan180DaysIsFlaggedStale() {
        let anchors = BodyCalibration.anchors(
            scans: [scan(2026, 1, 10, fatPct: 24.0)],
            readings: [reading(date(2026, 1, 10), fatPct: 18.0)]
        )
        let farLater = Calendar.current.date(byAdding: .day, value: 200, to: date(2026, 1, 10))!
        let correction = BodyCalibration.correctedFatPct(
            for: reading(farLater, fatPct: 18.0), anchors: anchors
        )
        guard case .corrected(_, _, let stale) = correction else {
            return XCTFail("expected .corrected")
        }
        XCTAssertTrue(stale)
    }
}
