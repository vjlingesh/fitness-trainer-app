import XCTest
@testable import FitnessTrainer

final class TrendCorrectionTests: XCTestCase {

    private func date(daysAgo: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: -daysAgo, to: .now)!
    }

    func testFewerThanTenReadingsReturnsNil() {
        let readings = (0..<5).map { (date(daysAgo: $0 * 2), 40.0) }
        let result = TrendCorrection.suggest(
            readings: readings, targetLbPerWeek: -0.5
        )
        XCTAssertNil(result)
    }

    func testOnPaceReturnsNil() {
        // 21 days, losing exactly 0.5 lb fat mass/week -> 1.5 lb over the window
        let readings = (0..<21).map { day -> (Date, Double) in
            (date(daysAgo: 20 - day), 40.0 - Double(day) * (1.5 / 20))
        }
        let result = TrendCorrection.suggest(readings: readings, targetLbPerWeek: -0.5)
        XCTAssertNil(result)
    }

    func testOffPaceSuggestsDeficitIncrease() {
        // Flat weight over 21 days against a -0.5 lb/week target -> behind pace
        let readings = (0..<21).map { day -> (Date, Double) in
            (date(daysAgo: 20 - day), 40.0)
        }
        let result = TrendCorrection.suggest(readings: readings, targetLbPerWeek: -0.5)
        XCTAssertNotNil(result)
        XCTAssertLessThan(result!.deltaKcal, 0)
    }

    func testAheadOfPaceSuggestsEasingUp() {
        // Losing 2x the target rate -> ease off, positive delta
        let readings = (0..<21).map { day -> (Date, Double) in
            (date(daysAgo: 20 - day), 40.0 - Double(day) * (3.0 / 20))
        }
        let result = TrendCorrection.suggest(readings: readings, targetLbPerWeek: -0.5)
        XCTAssertNotNil(result)
        XCTAssertGreaterThan(result!.deltaKcal, 0)
    }

    func testAllReadingsSameCalendarDayReturnsNil() {
        // Ten readings hours apart but on one calendar day must not read as a fractional-day
        // span with an effectively unbounded rate -- the day-truncation guard's whole job.
        let base = Calendar.current.date(bySettingHour: 6, minute: 0, second: 0, of: .now)!
        let readings = (0..<10).map { i -> (Date, Double) in
            (Calendar.current.date(byAdding: .hour, value: i, to: base)!, 40.0 + Double(i) * 0.1)
        }
        let result = TrendCorrection.suggest(readings: readings, targetLbPerWeek: -0.5)
        XCTAssertNil(result)
    }

    func testExactTieRoundsAwayFromZero() {
        // Flat readings -> actualLbPerWeek is exactly 0, so gapLbPerWeek is exactly the
        // literal target below and deltaKcal lands on the exact tie -250.5, which must round
        // to -251 (away from zero), not -250.
        let readings = (0..<10).map { (date(daysAgo: 9 - $0), 40.0) }
        let result = TrendCorrection.suggest(readings: readings, targetLbPerWeek: -0.501)
        XCTAssertEqual(result?.deltaKcal, -251)
    }

    /// Builds a fixture `Date` from explicit UTC components, independent of the machine's
    /// local timezone -- same pattern as `BodyCalibrationTests.utcDate`.
    private func utcDate(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        var c = DateComponents()
        c.year = y; c.month = m; c.day = d; c.hour = h; c.minute = min
        return cal.date(from: c)!
    }

    func testCalendarParameterControlsDayTruncation() {
        // Pins that `calendar:` is actually injected into the day-truncation, not read from
        // `.current` internally -- same shape as BodyCalibration's timezone test. Two instants
        // 2 hours apart, straddling UTC midnight: under UTC that is a 1-day span (a real
        // suggestion); under Kiritimati (UTC+14, the same offset both instants shift by) it is
        // still the same local calendar day (nil). Nine filler readings at the earlier instant
        // keep `first`/`last` fixed regardless of the >=10-reading floor.
        let early = utcDate(2026, 9, 3, 23, 0)
        let late = utcDate(2026, 9, 4, 1, 0)
        var readings = Array(repeating: (early, 40.0), count: 9)
        readings.append((late, 39.0))

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let underUTC = TrendCorrection.suggest(readings: readings, targetLbPerWeek: 0.0, calendar: utc)
        XCTAssertNotNil(underUTC)

        var kiritimati = Calendar(identifier: .gregorian)
        kiritimati.timeZone = TimeZone(identifier: "Pacific/Kiritimati")!
        let underKiritimati = TrendCorrection.suggest(
            readings: readings, targetLbPerWeek: 0.0, calendar: kiritimati
        )
        XCTAssertNil(underKiritimati)
    }
}
