import Foundation

/// Date helpers shared by the stores, the engine and the views.
///
/// Deliberately not actor-isolated: SwiftData model initialisers stamp day keys, and
/// those run wherever the context happens to be.
enum PlanDates {

    static let isoDay: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let dayKeys = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    /// Monday-first weekday order, matching the catalog's week.
    static let weekOrder = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    /// "Mon" ... "Sun", the keys used throughout the catalog.
    static func dayKey(_ date: Date) -> String {
        dayKeys[Calendar.current.component(.weekday, from: date) - 1]
    }

    private static let weekdayName: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEE")
        return f
    }()

    private static let shortDate: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("d MMM")
        return f
    }()

    /// How to name a past day inside a sentence — "yesterday", "Tuesday", "14 Aug".
    ///
    /// A weekday name is only unambiguous for the week just gone: "Tuesday" nine days back
    /// is a different Tuesday from the one the reader will picture, so past that it becomes
    /// a date. Today and yesterday get their own words because nobody says "same as Monday"
    /// about lunch four hours ago.
    static func relativeDayLabel(
        _ date: Date, from now: Date = .now, calendar: Calendar = .current
    ) -> String {
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)
        ).day ?? 0
        switch days {
        case 0: return "today"
        case 1: return "yesterday"
        case 2...6: return weekdayName.string(from: date)
        default: return shortDate.string(from: date)
        }
    }

    /// Small-hours bedtimes belong to the night that just ended, not the one starting.
    static let sleepCutoffHour = 4

    /// The morning a sleep stamp belongs to.
    ///
    /// A night is keyed by the day you wake on, so going to bed at 22:30 files against
    /// tomorrow — but going to bed at 00:30 files against *today*, because that is already
    /// the morning it ends on. Anything before `sleepCutoffHour` counts as the same night:
    /// a 03:00 bedtime is a very late one, not a very early one.
    static func sleepWakeDay(for stamp: Date, calendar: Calendar = .current) -> Date {
        if calendar.component(.hour, from: stamp) < sleepCutoffHour { return stamp }
        return calendar.date(byAdding: .day, value: 1, to: stamp) ?? stamp
    }

    /// Monday 00:00 of the week containing `date`.
    static func weekStart(_ date: Date = .now) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start
        return calendar.startOfDay(for: start ?? date)
    }

    /// True when `dayKey` falls earlier in the week than `todayKey`.
    static func isEarlierInWeek(_ dayKey: String, than todayKey: String) -> Bool {
        guard let a = weekOrder.firstIndex(of: dayKey), let b = weekOrder.firstIndex(of: todayKey) else {
            return false
        }
        return a < b
    }

    /// Which week of the month a date falls in, 1-6, counting calendar weeks from the 1st
    /// — a month whose 1st falls late in a week can push its last few days into a 6th.
    /// `monthly.yaml` only defines weeks 1-4, so weeks 5-6 place nothing.
    ///
    /// Here rather than in `PlanStore` for the same reason the rest of these are: `PlanStore`
    /// is `@MainActor` and this is called from the pure planner.
    static func weekOfMonth(_ date: Date, calendar: Calendar = .current) -> Int {
        calendar.component(.weekOfMonth, from: date)
    }
}
