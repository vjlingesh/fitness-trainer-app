import Foundation

/// Turns a DEXA scan plus a same-day scale reading into a correction applied to every other
/// scale reading. Pure: values in, a value out.
///
/// Corrects body fat percentage only, never weight — a single anchor confounds a weight
/// offset with clothing and hydration, and weight is only ever compared as a trend, where a
/// constant bias cancels out anyway.
enum BodyCalibration {

    /// A scale reading, reduced to what calibration needs from it.
    struct Reading {
        let date: Date
        let bodyFatPct: Double
    }

    /// One DEXA-vs-scale pair: the offset to add to a raw scale reading to approximate DEXA.
    struct Anchor {
        let date: Date
        let offsetPct: Double
    }

    enum Correction {
        case uncalibrated(raw: Double)
        case corrected(raw: Double, value: Double, stale: Bool)
    }

    /// A scan contributes an anchor only when a scale reading falls on the *same calendar
    /// day* as it, read in `timeZone`. A 14-month-old scan paired with today's reading would
    /// bake 14 months of real recomposition into "the offset" — see the design spec's worked
    /// example.
    ///
    /// A calendar day rather than a ±24h span because the two apps store a reading's time
    /// differently — ios keeps the capture instant, droid start-of-day — so the same span
    /// meant "the day before but not the day after" here and "day −1, day and day +1, tie
    /// broken by row order" there. "Same-day reading" is also what the design spec's prose
    /// says, and it is representable identically in both languages.
    static func anchors(
        scans: [Scan], readings: [Reading], timeZone: TimeZone = .current
    ) -> [Anchor] {
        let formatter: DateFormatter = {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            f.timeZone = timeZone
            // A fixed format needs a fixed locale and calendar. Under a device set to a
            // non-Gregorian region every scan date would fail to parse and every anchor
            // would vanish — on screen, indistinguishable from "no scans".
            f.locale = Locale(identifier: "en_US_POSIX")
            f.calendar = Calendar(identifier: .gregorian)
            return f
        }()
        return scans.compactMap { scan in
            guard let scanDate = formatter.date(from: scan.date) else { return nil }
            let scanDay = formatter.string(from: scanDate)
            // Earliest reading of that day when there is more than one: deterministic, and a
            // morning reading is the one a scan appointment is paired with anyway.
            guard let paired = readings
                .filter({ formatter.string(from: $0.date) == scanDay })
                .min(by: { $0.date < $1.date })
            else { return nil }
            return Anchor(date: scanDate, offsetPct: scan.fatPct - paired.bodyFatPct)
        }
    }

    private static let staleAfterDays: Double = 180

    /// Zero anchors -> uncalibrated. One -> that flat offset everywhere. Two or more ->
    /// linear interpolation between the anchors bracketing `reading.date`, held flat outside
    /// the range.
    static func correctedFatPct(for reading: Reading, anchors: [Anchor]) -> Correction {
        guard !anchors.isEmpty else { return .uncalibrated(raw: reading.bodyFatPct) }
        let sorted = anchors.sorted { $0.date < $1.date }

        let offset: Double
        if sorted.count == 1 {
            offset = sorted[0].offsetPct
        } else if reading.date <= sorted.first!.date {
            offset = sorted.first!.offsetPct
        } else if reading.date >= sorted.last!.date {
            offset = sorted.last!.offsetPct
        } else {
            let after = sorted.first { $0.date >= reading.date }!
            let before = sorted.last { $0.date <= reading.date }!
            if after.date == before.date {
                offset = after.offsetPct
            } else {
                let span = after.date.timeIntervalSince(before.date)
                let elapsed = reading.date.timeIntervalSince(before.date)
                let t = elapsed / span
                offset = before.offsetPct + t * (after.offsetPct - before.offsetPct)
            }
        }

        let nearestAnchorDays = sorted
            .map { abs(reading.date.timeIntervalSince($0.date)) / 86400 }
            .min() ?? .infinity
        let stale = nearestAnchorDays > staleAfterDays

        return .corrected(raw: reading.bodyFatPct, value: reading.bodyFatPct + offset, stale: stale)
    }
}
