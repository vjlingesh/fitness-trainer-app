import Foundation

/// A proposed kcal adjustment from the trailing trend, never applied automatically — same
/// "proposed, never silent" pattern as OverloadSuggestion and the progression prompts. Pure.
///
/// Trends **weight**, not fat mass. It used to take a corrected-fat-mass series, which was
/// derived from the scale's body-fat reading — the one signal two paired DEXA/scale mornings
/// tend to show is directionally uninformative over a long span (the scale's reading can move
/// the opposite way to the DEXA's). Weight is the half of the scale that is excellent: the same
/// pairs typically agree to within a fraction of a pound. A constant weight bias also cancels
/// out of a slope, so this is robust to the calibration being a little wrong in a way a
/// fat-mass series never was.
/// `nutrition.yaml`'s own notes already say what settles it is the 3-week weight trend.
enum TrendCorrection {

    struct Suggestion {
        let deltaKcal: Int
        let reason: String
    }

    private static let minimumReadings = 10
    /// ~3500 kcal per lb, the standard estimate used to translate a pace gap into a daily
    /// kcal delta. Stated for fat, and applied here to a weight trend: over three weeks on a
    /// modest deficit most of a weight change is fat, and the alternative — a fat-mass series
    /// off the scale's body-fat reading — is not an approximation but a wrong sign.
    private static let kcalPerLb = 3500.0

    /// `readings`: (date, true weight in lb — scale weight minus the calibration's bias), any
    /// order. `targetLbPerWeek`: weight change per week, negative to lose, positive to gain, 0
    /// to hold — the phase's implied pace. `calendar` decides which calendar day a reading
    /// falls on when truncating the span below.
    static func suggest(
        readings: [(Date, Double)], targetLbPerWeek: Double, calendar: Calendar = .current
    ) -> Suggestion? {
        guard readings.count >= minimumReadings else { return nil }
        let sorted = readings.sorted { $0.0 < $1.0 }
        guard let first = sorted.first, let last = sorted.last else { return nil }
        // Truncate to whole calendar days before computing the span: two readings hours
        // apart on the same day must not produce a fractional-day, near-infinite rate.
        let firstDay = calendar.startOfDay(for: first.0)
        let lastDay = calendar.startOfDay(for: last.0)
        let days = lastDay.timeIntervalSince(firstDay) / 86400
        guard days > 0 else { return nil }

        let actualLbPerWeek = (last.1 - first.1) / days * 7
        let gapLbPerWeek = targetLbPerWeek - actualLbPerWeek

        // A gap under a tenth of a pound a week is noise, not a signal worth a suggestion.
        guard abs(gapLbPerWeek) >= 0.1 else { return nil }

        let deltaKcal = Int((gapLbPerWeek * kcalPerLb / 7).rounded(.toNearestOrAwayFromZero))
        let direction = deltaKcal < 0 ? "behind pace — reduce" : "ahead of pace — ease up"
        return Suggestion(
            deltaKcal: deltaKcal,
            reason: "Weight trend is \(direction) by \(String(format: "%.1f", abs(gapLbPerWeek))) lb/week"
        )
    }
}
