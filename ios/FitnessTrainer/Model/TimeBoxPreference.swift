import Foundation

/// "I have N minutes today", stored for today only.
///
/// Two `@AppStorage` keys rather than a `@Model`: the minute count, and the day it was set
/// on. A count whose day is not today is ignored, which gives per-day behaviour with no new
/// SwiftData entity and therefore no schema version — the same reasoning as
/// `TrainingLocation`, and the same note in `CLAUDE.md` about version checksums applies.
///
/// Zero means no box. Storing an optional in `@AppStorage` costs more than reserving a value
/// that cannot otherwise occur, and a zero-minute session is not a thing anyone asks for.
///
/// Mirrors `TimeBoxPreference` in the Android app's `ui/TimeBoxPreference.kt`.
enum TimeBoxPreference {
    static let minutesKey = "timeBox.minutes"
    static let dateKey = "timeBox.date"

    /// What the chip row offers. `Full` is 0.
    static let options = [0, 45, 30, 20]

    /// A stable day identity for comparison — not for display.
    static func dayKey(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    }

    /// The box in force right now, or nil for a full session.
    ///
    /// Yesterday's thirty minutes must not silently shorten today: "a meeting ran long" is a
    /// statement about one day, and the control that sets it is the one on that day's screen.
    static func active(minutes: Int, storedDay: String, today: Date) -> Int? {
        guard minutes > 0, storedDay == dayKey(today) else { return nil }
        return minutes
    }

    static func label(_ minutes: Int) -> String { minutes == 0 ? "Full" : "\(minutes)" }
}
