import Foundation

/// Spreads a "four days a week" supplement across the week, and catches up when one is
/// missed.
///
/// A fixed set of days would make every miss permanent: skip Wednesday's B complex and the
/// week ends at three doses with nothing having noticed. The target is weekly, so the
/// question each morning is not "is today a B complex day" but "given what's been taken and
/// how many days are left, is one due today".
///
/// Pure, like the other engines: it takes the week's ticks and the date, and returns an
/// answer. No SwiftData, no clock of its own.
enum WeeklyQuota {

    struct Status {
        /// Whether a dose is due today.
        let due: Bool
        /// Doses taken so far this week, including today if it's ticked.
        let taken: Int
        /// Doses wanted across the week.
        let target: Int
        /// True when the remaining days exactly equal the remaining doses — miss today and
        /// the week can't be recovered.
        let mustCatchUp: Bool

        /// "2 of 4 this week", for the row under the name.
        var summary: String { "\(taken) of \(target) this week" }
    }

    /// Whether a quota supplement is due on `date`.
    ///
    /// - Parameters:
    ///   - target: doses wanted per week. 0 means "no quota — every day".
    ///   - date: the day being asked about.
    ///   - takenDays: `yyyy-MM-dd` keys this supplement was ticked on, any week.
    static func status(
        target: Int,
        on date: Date,
        takenDays: Set<String>,
        calendar: Calendar = .current
    ) -> Status {
        guard target > 0 else {
            return Status(due: true, taken: 0, target: 0, mustCatchUp: false)
        }

        let weekStart = PlanDates.weekStart(date)
        let week = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: weekStart) }
        let keys = week.map { PlanDates.isoDay.string(from: $0) }
        let todayKey = PlanDates.isoDay.string(from: date)
        let todayIndex = keys.firstIndex(of: todayKey) ?? 0

        let taken = keys.filter(takenDays.contains).count
        let alreadyTakenToday = takenDays.contains(todayKey)
        let outstanding = target - taken

        // Done for the week, or already taken today: nothing more owed.
        guard outstanding > 0, !alreadyTakenToday else {
            return Status(due: false, taken: taken, target: target, mustCatchUp: false)
        }

        // Days left including today. When the doses owed equal the days remaining, every
        // remaining day is mandatory — that's the catch-up the fixed schedule never did.
        let daysLeft = keys.count - todayIndex
        if outstanding >= daysLeft {
            return Status(due: true, taken: taken, target: target, mustCatchUp: true)
        }

        // Otherwise follow an even spread over the week, so four doses land Mon/Wed/Fri/Sun
        // rather than bunching into the first four days.
        return Status(
            due: preferredDays(target: target).contains(todayIndex),
            taken: taken,
            target: target,
            mustCatchUp: false
        )
    }

    /// Evenly spaced day indices across a 7-day week: 4/week → Mon, Wed, Fri, Sun.
    static func preferredDays(target: Int) -> Set<Int> {
        guard target > 0 else { return [] }
        guard target < 7 else { return Set(0..<7) }
        return Set((0..<target).map { Int(round(Double($0) * 6.0 / Double(target - 1 == 0 ? 1 : target - 1))) })
    }
}
