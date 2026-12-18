import Foundation

/// When a night recorded by the phone's health store may become this app's wake stamp.
/// Pure: dates in, a date or nothing out.
///
/// The wake stamp is the most load-bearing number in the app — everything movable in the day
/// is placed as an offset from it — and it has always come from a tap. A ring that knows when
/// its wearer woke is better evidence than a tap made twenty minutes later, but it is not
/// permission to overwrite what the person said. So this only ever *fills*, and only when the
/// reading survives every reason to distrust it.
enum SleepImport {

    /// The window a reading is trusted as a morning in, 04:00 up to 11:00.
    ///
    /// Both ends are borrowed rather than invented. The late end is `implyWake`'s: the whole
    /// wake-anchored morning block is over by 10:35, so anything past it says nothing about
    /// when the day started. The early end is `PlanDates.sleepCutoffHour`, which already
    /// decides that before 04:00 is still last night.
    ///
    /// Without this a real sample on the right day is accepted as a morning when it is
    /// plainly not one, and two of those are routine. A ring records brief wakes all night,
    /// so a phone picked up at 02:10 finds an asleep stretch ending 01:55 — later than a
    /// 23:30 bedtime, which `sleepWakeDay` filed on *today's* row, so it clears every other
    /// guard. The day would then be re-anchored to 01:55 and the reminder queue rebuilt
    /// around it, putting breakfast in the middle of the night. An afternoon nap on a day
    /// nothing was tapped is the same failure at the other end.
    ///
    /// The cost is a genuine 11:30 lie-in going unfilled, which is the same cost
    /// `implyWake` already pays, and it costs nothing that a tap can't fix.
    static let earliestHour = PlanDates.sleepCutoffHour
    static let latestHour = 11

    /// The wake stamp to write, or nil to leave the day alone.
    ///
    /// - `recorded`: what the app already has for today, from a tap or from `implyWake`.
    /// - `sleepAt`: last night's bedtime stamp, when there is one.
    /// - `fromHealth`: what the health store says, for the night ending today.
    static func wakeToFill(
        recorded: Date?,
        sleepAt: Date?,
        fromHealth: Date?,
        now: Date,
        calendar: Calendar = .current
    ) -> Date? {
        // A stamp that exists is the person's own account of their morning. There is
        // deliberately no field distinguishing a tap from an implied stamp (see
        // `LogStore.implyWake`), so "only fill an implied one" is not a rule this could
        // express even if it wanted to — and the first thing of the morning still counts.
        guard recorded == nil, let wake = fromHealth else { return nil }

        // The row is keyed by the morning a night ends on, so a reading from another day
        // belongs to another row and writing it here reports a night that didn't happen.
        guard calendar.isDate(wake, inSameDayAs: now) else { return nil }

        // A wake in the future is a clock disagreement, not a morning.
        guard wake <= now else { return nil }

        // And a real sample at a plausible-looking time is still not necessarily a morning.
        let hour = calendar.component(.hour, from: wake)
        guard (earliestHour..<latestHour).contains(hour) else { return nil }

        // `SleepLog.hours` is `wakeAt - sleepAt`. A reading at or before the bedtime already
        // stamped would make that zero or negative, which is a worse record than none.
        if let sleepAt, wake <= sleepAt { return nil }

        return wake
    }
}
