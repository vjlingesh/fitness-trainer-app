import Foundation

/// The session the user picked for today over the rotation's own answer.
///
/// Stored like `TimeBoxPreference`, as `@AppStorage` scoped to the day it was made, so a
/// choice made on Friday never silently changes Saturday. One key holding "day|title" rather
/// than two, so a view that observes it re-renders on any change. Not a SwiftData model and
/// not part of the log export: it is a decision about one day's screen, and the session it
/// leads to is logged like any other.
enum SessionChoice {
    static let key = "sessionChoice"

    /// A stable day identity for comparison — not for display.
    static func dayKey(_ date: Date) -> String {
        TimeBoxPreference.dayKey(date)
    }

    /// The stored value for choosing `title` on `date`.
    static func encode(_ title: String, on date: Date) -> String {
        "\(dayKey(date))|\(title)"
    }

    /// The chosen session title in force on `today`, or nil to let the rotation decide.
    static func active(stored: String, today: Date) -> String? {
        let prefix = dayKey(today) + "|"
        guard stored.hasPrefix(prefix) else { return nil }
        let title = String(stored.dropFirst(prefix.count))
        return title.isEmpty ? nil : title
    }

    /// Read from the shared store. `SessionResolver` calls this so every screen that asks
    /// what today's session is gets the same answer the Workout screen shows.
    static func active(on date: Date, defaults: UserDefaults = .standard) -> String? {
        active(stored: defaults.string(forKey: key) ?? "", today: date)
    }
}
