import Foundation

/// Today's body composition from a morning scale weight, the newest DEXA scan and the
/// per-person constants in `metrics.calibration`. Pure: values in, a value out.
///
/// **The scale's body-fat reading is no part of this.** Comparing same-morning DEXA/scale
/// pairs months apart typically shows scale *weight* tracking DEXA closely at a near-constant
/// bias, while scale body fat can move in the opposite direction to DEXA and miss most of a
/// real lean gain. Over a long span that reading is not merely biased, it is directionally
/// uninformative, so no amount of offsetting rescues it.
///
/// What replaces it is the one signal the scans do carry: lean mass moves slowly and roughly
/// linearly. Project the newest scan's lean forward at the measured rate, subtract it from a
/// de-biased weight, and fat is the remainder.
///
///     trueWeight = scaleWeight − weightBiasLb
///     trueLean   = latestScan.leanBmcLb + leanDriftLbPerDay × daysSince(latestScan)
///     trueFat    = trueWeight − trueLean
///
/// Predicting a second DEXA from the first, this model beats the additive-offset model
/// `BodyCalibration` implements. That comparison is partly circular (the drift rate is fitted
/// from the same scans), so the structure is the claim, not the number.
///
/// A regression on the scale's body fat was considered and must not be built: with only a
/// couple of scale readings a fraction of a point apart, noise owns the slope.
///
/// No scan or no calibration → no estimate. Nil, never zeros and never another person's
/// numbers: a catalog that ships `scans: []` and authors no `calibration:` is a supported
/// state until the user has a DEXA.
enum BodyComposition {

    /// Lean mass alone, projected forward from the anchoring scan. Separate from `estimate`
    /// because this is the figure that scales RMR and it needs no scale reading at all — a
    /// morning with nothing weighed still has a lean estimate, and `EnergyTarget` still gets
    /// one.
    struct Projection {
        let leanLb: Double
        let daysSinceScan: Int
        /// The drift is an extrapolation and gets less trustworthy with distance. Past
        /// `staleAfterDays` the screen says so rather than the number quietly aging.
        let stale: Bool
    }

    struct Estimate {
        let trueWeightLb: Double
        let trueLeanLb: Double
        let trueFatLb: Double
        let trueFatPct: Double
        let daysSinceScan: Int
        let stale: Bool
        /// The projection put lean at or above total weight, which is not a body. Lean was
        /// clamped to the weight and fat floored at zero — flagged rather than silently
        /// emitted, because the honest reading of it is "the drift has run past reality".
        let clamped: Bool
    }

    /// Same threshold `BodyCalibration` uses for a stale anchor, and the same reason: past
    /// half a year the thing being carried forward is a guess about a body that has moved.
    static let staleAfterDays = 180

    /// Newest scan by ISO date. Sorted here rather than at each call site so the two callers
    /// (macros and the body-comp screen) cannot disagree about which scan anchors the model.
    static func latestScan(_ scans: [Scan]) -> Scan? {
        scans.max { $0.date < $1.date }
    }

    static func projectedLean(
        scans: [Scan], calibration: Calibration?, on date: Date, calendar: Calendar = .current
    ) -> Projection? {
        guard let calibration, let scan = latestScan(scans),
              let days = daysSince(scan.date, to: date, calendar: calendar)
        else { return nil }
        return Projection(
            leanLb: scan.leanBmcLb + calibration.leanDriftLbPerDay * Double(days),
            daysSinceScan: days,
            stale: abs(days) > staleAfterDays
        )
    }

    /// The whole picture, which additionally needs today's raw scale weight.
    static func estimate(
        scans: [Scan], calibration: Calibration?, scaleWeightLb: Double?, on date: Date,
        calendar: Calendar = .current
    ) -> Estimate? {
        guard let calibration, let scaleWeightLb,
              let projection = projectedLean(
                  scans: scans, calibration: calibration, on: date, calendar: calendar
              )
        else { return nil }

        let weight = scaleWeightLb - calibration.weightBiasLb
        guard weight > 0 else { return nil }

        let clamped = projection.leanLb > weight
        let lean = clamped ? weight : projection.leanLb
        let fat = weight - lean
        return Estimate(
            trueWeightLb: weight,
            trueLeanLb: lean,
            trueFatLb: fat,
            trueFatPct: fat / weight * 100,
            daysSinceScan: projection.daysSinceScan,
            stale: projection.stale,
            clamped: clamped
        )
    }

    /// Whole calendar days from the scan to `date`, read in `calendar`'s own timezone.
    ///
    /// Whole days rather than a fractional interval so the Kotlin twin's `ChronoUnit.DAYS`
    /// gives the same answer, and a fixed locale and Gregorian calendar for the same reason
    /// `BodyCalibration.anchors` uses them: under a device set to a non-Gregorian region every
    /// scan date would fail to parse and the estimate would vanish, which on screen is
    /// indistinguishable from "no scans".
    /// Not private: `BodyGoal` anchors on the same scan and must count the days to it by the
    /// same rule, and two copies of a date-parsing rule is how the real line and the goal line
    /// come to disagree about which day a reading falls on.
    static func daysSince(_ isoDate: String, to date: Date, calendar: Calendar) -> Int? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        guard let scanDate = formatter.date(from: isoDate) else { return nil }
        return calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: scanDate), to: calendar.startOfDay(for: date)
        ).day
    }
}
