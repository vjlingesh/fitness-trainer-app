import Foundation

/// The goal trajectory the body-comp charts draw behind the real one. Pure: values in, a
/// value out.
///
/// **It starts at the newest DEXA scan, never at a scale reading or at an estimate.** The scan
/// is the only measured composition there is; anchoring the goal on `BodyComposition`'s output
/// would let the line drift with the very estimate it exists to be judged against, and a goal
/// that moves toward you is not a goal.
///
///     goalFat  = scan.fatLb     − fatLossLbPerWeek  × weeks
///     goalLean = scan.leanBmcLb + leanGainLbPerWeek × weeks
///
/// Weight and body-fat percentage follow from those two, which is what keeps the three charts
/// telling one story: the weight goal line is not authored, it is fat + lean.
///
/// **The line flattens at the target and does not run past it.** The goal is 15% body fat, not
/// zero, so once the trajectory reaches `targetFatPct` every later day holds that composition.
/// Without the clamp the shadow line keeps descending forever and the chart quietly restates
/// the goal as "lose fat indefinitely".
enum BodyGoal {

    /// The goal composition on one day. Same four numbers `BodyComposition.Estimate` carries,
    /// so a chart can plot the real series and this one through the same accessor.
    struct Point {
        let weightLb: Double
        let leanLb: Double
        let fatLb: Double
        let fatPct: Double
    }

    /// Weeks from the anchoring scan to `targetFatPct` at the authored rates.
    ///
    /// Solving `(F − f·t) / (F − f·t + L + g·t) = p` for t, with p the target as a fraction:
    ///
    ///     t = (F(1 − p) − p·L) / (f(1 − p) + p·g)
    ///
    /// **Zero means "already there", and the caller has to say so rather than print a date.**
    /// A negative answer would mean "the goal was reached before the scan", which as a chart is
    /// a line drawn backwards and as a sentence is a landing date in the past. The denominator
    /// cannot be zero: the loader requires `fat_loss_lb_per_week > 0`.
    static func weeksToTarget(scan: Scan, goal: CompGoal) -> Double {
        let p = goal.targetFatPct / 100
        let numerator = scan.fatLb * (1 - p) - p * scan.leanBmcLb
        let denominator = goal.fatLossLbPerWeek * (1 - p) + p * goal.leanGainLbPerWeek
        guard denominator > 0 else { return 0 }
        return max(0, numerator / denominator)
    }

    /// The goal composition `daysSinceScan` days after the anchor, held flat at both ends.
    ///
    /// Days rather than a `Date` so the arithmetic is testable without a calendar.
    ///
    /// **Before the anchor it holds at the scan rather than running the rates backwards.** That
    /// was the first version and it does not survive a long reading log: a reading 300 days
    /// older than the scan projects to 72.8 lb of fat, or 39.8%, and since the chart's y-range
    /// spans the goal series too, one old reading flattens the real line — the thing this whole
    /// screen exists to plot — into a smear. It also says something untrue. The goal begins at
    /// the measurement it is anchored to; there was no goal before it.
    static func projected(scan: Scan, goal: CompGoal, daysSinceScan: Int) -> Point {
        let limit = weeksToTarget(scan: scan, goal: goal)
        let weeks = Double(daysSinceScan) / 7
        let clamped = min(max(weeks, 0), limit)
        let fat = scan.fatLb - goal.fatLossLbPerWeek * clamped
        let lean = scan.leanBmcLb + goal.leanGainLbPerWeek * clamped
        let weight = fat + lean
        return Point(
            weightLb: weight,
            leanLb: lean,
            fatLb: fat,
            // Guarded rather than assumed positive. The clamp keeps fat above the target
            // share, so this cannot fire on real data — and a body of zero weight is still a
            // division this must not perform.
            fatPct: weight > 0 ? fat / weight * 100 : 0
        )
    }

    /// **The daily goal, re-anchored to yesterday.** Where one measurement should sit given the
    /// measurement before it and the days between them: `previous + ratePerWeek / 7 x days`.
    ///
    /// This is the line the charts draw, and it is a different question from `projected`. That
    /// one asks "where should I be by March if I never miss"; a fixed trajectory from a scan
    /// months back is a verdict on the whole block, so a bad fortnight sinks it and no single
    /// good day visibly recovers it. This asks "given where I was yesterday, where should I be
    /// today" — which is answerable every morning, and is what makes a day's reading legible as
    /// progress or slippage rather than as a dot on a long line.
    ///
    /// A rate per week over 7 days rather than per day: the authored number is a weekly one and
    /// dividing it here keeps one definition of the rate. `days` is whole calendar days, so two
    /// readings on one morning expect no change at all — which is correct, and is why the
    /// verdict on a same-day pair is "level" rather than a division by zero.
    static func dailyExpectation(previous: Double, ratePerWeek: Double, days: Int) -> Double {
        previous + ratePerWeek / 7 * Double(days)
    }

    /// The long-run goal series for a set of dates, oldest first, or nil when there is no goal
    /// to draw.
    ///
    /// Kept, and no longer what the charts plot — `goalNote` states where this lands, and it is
    /// what `weeksToTarget` answers. The screen draws `dailyExpectation` instead.
    ///
    /// Nil rather than an empty array: an empty series and "this catalog authors no goal" are
    /// different states, and the chart draws nothing for one and says so for the other.
    static func series(
        scans: [Scan], goal: CompGoal?, on dates: [Date], calendar: Calendar = .current
    ) -> [Point]? {
        guard let goal, let scan = BodyComposition.latestScan(scans) else { return nil }
        return dates.compactMap { date in
            BodyComposition.daysSince(scan.date, to: date, calendar: calendar)
                .map { projected(scan: scan, goal: goal, daysSinceScan: $0) }
        }
    }
}
