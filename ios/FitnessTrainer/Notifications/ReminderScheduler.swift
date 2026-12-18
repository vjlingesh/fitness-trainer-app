import Foundation
import UserNotifications

/// Local notifications for the day, built from `DayPlanner`.
///
/// Everything is scheduled locally — remote push needs a paid developer account, and
/// nothing here needs a server anyway. Requests are rebuilt from scratch whenever the day
/// changes shape (app launch, a logged wake), which keeps them in step with the plan.
///
/// Today is timed off the real wake stamp; the rest of the week uses the catalog's default
/// wake, and each day gets rebuilt the moment that morning is actually logged.
///
/// Requests are *armed in advance* — iOS holds them and delivers on the trigger date whether
/// the app is running or not — but a pending request stays rewritable right up until it
/// fires. Every rebuild wipes the queue and re-adds it, so ticking a dose at 10:30 rewrites
/// the afternoon's banners to match. The one thing that can't be undone is a notification
/// that has already been delivered.
@MainActor
enum ReminderScheduler {

    /// iOS keeps only the 64 soonest-firing pending notifications per app and silently
    /// discards the rest, and one full day costs 12-18 requests. So the whole day shape is
    /// armed for the next few days only; beyond that just the morning nudge goes out, which
    /// is the one thing that doesn't need a wake stamp to be timed. Each morning's tap
    /// rebuilds the window anyway.
    static let daysAhead = 7
    static let fullyPlannedDays = 3
    static let pendingLimit = 64

    /// Notification categories, so the two sleep prompts can be answered from the banner.
    enum Category {
        static let wake = "WAKE_PROMPT"
        static let sleep = "SLEEP_PROMPT"
    }

    enum Action {
        static let wake = "LOG_WAKE"
        static let sleep = "LOG_SLEEP"
    }

    static func requestAuthorization() async {
        _ = try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge])
    }

    /// Wipe Notification Centre. Called when a day starts or ends.
    ///
    /// Yesterday's reminders have no value the moment the day turns over — they're asking
    /// for doses that are either taken or missed, and neither is actionable now. Clearing
    /// on both the wake and sleep stamps means the list only ever holds today.
    static func clearDelivered() {
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }

    /// Delivered notifications belonging to a day other than `dayStamp`.
    ///
    /// Identifiers are `yyyy-MM-dd.event`, so the day is readable straight off them. Split
    /// out from the call site to keep it testable — the notification centre itself isn't,
    /// and `nonisolated` so a test doesn't need the main actor to ask a question about
    /// strings.
    nonisolated static func staleIdentifiers(delivered: [String], today dayStamp: String) -> [String] {
        delivered.filter { !$0.hasPrefix("\(dayStamp).") }
    }

    /// Drop anything left over from a previous day, keeping today's intact.
    static func clearDeliveredFromPreviousDays(now: Date = .now) async {
        let center = UNUserNotificationCenter.current()
        let dayStamp = PlanDates.isoDay.string(from: now)
        let delivered = await center.deliveredNotifications().map(\.request.identifier)
        let stale = staleIdentifiers(delivered: delivered, today: dayStamp)
        guard !stale.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: stale)
    }

    // MARK: - Staying current across the night

    /// The day the pending queue was last built for, as `yyyy-MM-dd`.
    ///
    /// Requests are armed a week ahead, but what a future day *contains* is no longer fixed:
    /// `Rotation` picks the session from recovery debt, and debt decays by the hour. A queue
    /// built on Monday evening can name the wrong session by Tuesday morning purely because
    /// the legs cooled overnight — no user action involved, so nothing else would trigger a
    /// rebuild.
    ///
    /// In `UserDefaults` rather than memory because the process does not survive the night
    /// either; the question is about the queue iOS is holding, which does.
    private nonisolated static let lastBuildDayKey = "reminders.lastBuildDay"

    nonisolated static var lastBuiltDay: String? {
        UserDefaults.standard.string(forKey: lastBuildDayKey)
    }

    /// Whether the queue was built for a day other than `now`'s.
    ///
    /// `nonisolated` and taking the stamp as an argument so the rule is a testable string
    /// comparison rather than something only observable through the notification centre.
    nonisolated static func isStale(lastBuilt: String?, now: Date) -> Bool {
        lastBuilt != PlanDates.isoDay.string(from: now)
    }

    nonisolated static func markBuilt(for date: Date) {
        UserDefaults.standard.set(PlanDates.isoDay.string(from: date), forKey: lastBuildDayKey)
    }

    /// Rebuild only if the day has turned over since the queue was armed.
    ///
    /// This is the nightly refresh, and it is deliberately not a background task: a
    /// free-provisioned sideloaded build gets no dependable background execution, and the
    /// morning wake prompt fires on a clock rather than on the rotation, so it lands before
    /// any session reminder of the new day. Between that tap and this check on foreground,
    /// the queue is rebuilt before anything rotation-dependent can fire.
    static func rescheduleIfDayChanged(
        store: PlanStore,
        preferences: [String: ReminderPreference],
        wakeToday: Date? = nil,
        tickDays: [String: Set<String>] = [:],
        takenAt: [String: Date] = [:],
        completed: Set<String> = [],
        resolveSlots: ((Date) -> [Slot])? = nil,
        from now: Date = .now
    ) async {
        guard isStale(lastBuilt: lastBuiltDay, now: now) else { return }
        await reschedule(
            store: store, preferences: preferences, wakeToday: wakeToday,
            tickDays: tickDays, takenAt: takenAt, completed: completed,
            resolveSlots: resolveSlots, from: now
        )
    }

    /// Register the action buttons. Idempotent — safe to call on every launch.
    static func registerCategories() {
        let wake = UNNotificationCategory(
            identifier: Category.wake,
            actions: [UNNotificationAction(identifier: Action.wake, title: "I'm awake", options: [])],
            intentIdentifiers: []
        )
        let sleep = UNNotificationCategory(
            identifier: Category.sleep,
            actions: [UNNotificationAction(identifier: Action.sleep, title: "Going to sleep", options: [])],
            intentIdentifiers: []
        )
        UNUserNotificationCenter.current().setNotificationCategories([wake, sleep])
    }

    /// Wipe and re-arm the next week of reminders.
    ///
    /// - Parameter wakeToday: today's logged wake stamp, if the morning has been tapped.
    /// - Parameter resolveSlots: what a given day's slots actually are, once the rotation
    ///   has had its say. Nil falls back to the weekday template, which is right for a
    ///   caller with no log rows to hand and wrong for everything else — a rolled session
    ///   would otherwise be reminded about under the wrong day's title, or not at all.
    static func reschedule(
        store: PlanStore,
        preferences: [String: ReminderPreference],
        wakeToday: Date? = nil,
        tickDays: [String: Set<String>] = [:],
        takenAt: [String: Date] = [:],
        completed: Set<String> = [],
        resolveSlots: ((Date) -> [Slot])? = nil,
        from now: Date = .now
    ) async {
        // Rebuilds come from four places — launch, the two Today buttons, the Settings
        // toggles and the notification actions. Without this, two overlapping runs would
        // interleave: the second wipes what the first added, then the first carries on
        // adding requests computed from the wake stamp the second already replaced.
        rebuildTask?.cancel()
        let task = Task {
            await rebuild(
                store: store, preferences: preferences, wakeToday: wakeToday,
                tickDays: tickDays, takenAt: takenAt, completed: completed,
                resolveSlots: resolveSlots, from: now
            )
        }
        rebuildTask = task
        await task.value
    }

    private static var rebuildTask: Task<Void, Never>?

    private static func rebuild(
        store: PlanStore,
        preferences: [String: ReminderPreference],
        wakeToday: Date?,
        tickDays: [String: Set<String>],
        takenAt: [String: Date],
        completed: Set<String>,
        resolveSlots: ((Date) -> [Slot])?,
        from now: Date
    ) async {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        // Stamped before the awaits, not after: a rebuild that gets cancelled part-way has
        // still replaced the queue, and re-running it on the next foreground is cheap
        // compared with leaving a half-armed day looking current.
        markBuilt(for: now)

        let calendar = Calendar.current
        var armed = 0
        for offset in 0..<daysAhead {
            if Task.isCancelled { return }
            guard let date = calendar.date(byAdding: .day, value: offset, to: now) else { continue }

            // A banner that fired before you ticked can't be recalled, but it can be taken
            // out of Notification Centre so it isn't still asking for a dose that's done.
            if offset == 0 {
                center.removeDeliveredNotifications(
                    withIdentifiers: completedIdentifiers(
                        for: date, store: store, wake: wakeToday,
                        tickDays: tickDays, takenAt: takenAt, completed: completed,
                        slots: resolveSlots?(date)
                    )
                )
            }
            let day = requests(
                for: date,
                store: store,
                preferences: preferences,
                wake: offset == 0 ? wakeToday : nil,
                // Quotas only apply to today: what gets taken tomorrow decides the rest of
                // the week, and guessing now would arm reminders the ticks will contradict.
                tickDays: offset == 0 ? tickDays : [:],
                takenAt: offset == 0 ? takenAt : [:],
                completed: offset == 0 ? completed : [],
                slots: resolveSlots?(date),
                fullDay: offset < fullyPlannedDays
            )
            for request in day {
                // A rebuild mid-morning must not re-arm what has already fired. A
                // non-repeating calendar trigger reports nil once its date has passed, so
                // an absent date means "past", not "unknown".
                guard let fires = triggerDate(request), fires > now else { continue }
                guard armed < pendingLimit else { return }
                try? await center.add(request)
                armed += 1
            }
        }
    }

    /// The notifications for one day. Separated out so it can be inspected in tests.
    /// - Parameter fullDay: false to arm only the morning nudge, for days far enough out
    ///   that their times are guesses and the notification budget is better spent nearer.
    static func requests(
        for date: Date,
        store: PlanStore,
        preferences: [String: ReminderPreference],
        wake: Date? = nil,
        tickDays: [String: Set<String>] = [:],
        takenAt: [String: Date] = [:],
        completed: Set<String> = [],
        slots: [Slot]? = nil,
        fullDay: Bool = true
    ) -> [UNNotificationRequest] {
        var out: [UNNotificationRequest] = []
        let dayStamp = PlanDates.isoDay.string(from: date)
        let daySlots = slots ?? store.slots(on: date)

        let events = DayPlanner.plan(
            date: date,
            wake: wake,
            shape: store.plan.dayShape,
            slots: daySlots,
            meals: store.meals(on: date),
            supplements: store.supplements(
                on: date,
                tickDays: tickDays,
                training: daySlots.contains { $0.creditsExposure }
            ),
            takenAt: takenAt,
            monthly: store.plan.monthly,
            recovery: store.plan.recovery
        )

        for event in events where fullDay {
            // Nothing already done needs asking for again.
            if isFullyDone(event, completed: completed) { continue }
            // A deferred dose is one the day had no clean slot for. It stays visible on
            // Today with its reason, but nudging you toward a dose the planner just decided
            // to skip would be worse than silence.
            guard !event.deferred else { continue }
            guard let key = preferenceKey(for: event), enabled(key, preferences) else { continue }
            switch event.kind {
            case .wake, .sleep:
                continue        // the wake prompt is scheduled below; sleep is the wind-down

            case .winddown:
                out.append(make(
                    id: "\(dayStamp).winddown",
                    title: "Wind down",
                    body: event.detail.isEmpty ? "Tap when you actually go to sleep." : event.detail,
                    at: event.time,
                    category: Category.sleep
                ))

            case .session:
                out.append(make(
                    id: "\(dayStamp).\(event.id)",
                    title: event.title,
                    body: event.detail.isEmpty ? "Tap to open today's session." : event.detail,
                    at: event.time,
                    userInfo: ["tab": "workout"]
                ))

            case .routine:
                // Fires on rest days too — that's the point of a daily block, and the hour
                // after waking is the one part of its timing that isn't negotiable.
                out.append(make(
                    id: "\(dayStamp).\(event.id)",
                    title: event.title,
                    body: event.detail.isEmpty ? "About ten minutes." : event.detail,
                    at: event.time
                ))

            case .supplement, .meal:
                out.append(make(
                    id: "\(dayStamp).\(event.id)",
                    title: event.title,
                    body: event.detail,
                    at: event.time
                ))
            }
        }

        // The morning nudge can't be wake-anchored — it's what produces the anchor — so it
        // stays on a clock, and is skipped once the morning is already logged.
        if wake == nil, let time = time(for: "prompt.wake", preferences) {
            out.append(make(
                id: "\(dayStamp).prompt.wake",
                title: "Morning",
                body: "Tap when you're up, and the day gets timed around it.",
                at: DayPlanner.clock(hour: time.hour ?? 7, minute: time.minute ?? 0, on: date),
                category: Category.wake,
                // Left at the ordinary level on purpose. This one fires while you may still
                // be asleep, and a reminder that punches through Focus to ask whether you're
                // awake is a reminder that decides the answer.
                level: .active
            ))
        }

        // Tomorrow's cooking, flagged an hour before the wind-down.
        if fullDay,
           let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: date),
           let winddown = events.first(where: { $0.kind == .winddown }),
           enabled("meal.prep", preferences) {
            let mains = store.meals(on: tomorrow).filter { $0.slot == "lunch" || $0.slot == "dinner" }
            if !mains.isEmpty {
                out.append(make(
                    id: "\(dayStamp).meal.prep",
                    title: "Prep for tomorrow",
                    body: mains.map(\.name).joined(separator: " · "),
                    at: winddown.time.addingTimeInterval(-3600)
                ))
            }
        }

        return out
    }

    // MARK: - Helpers

    /// Identifiers for today's events that are fully done — every supplement in the group
    /// ticked, the meal eaten, the session finished — so their delivered banners can go.
    private static func completedIdentifiers(
        for date: Date,
        store: PlanStore,
        wake: Date?,
        tickDays: [String: Set<String>],
        takenAt: [String: Date],
        completed: Set<String>,
        slots: [Slot]? = nil
    ) -> [String] {
        guard !completed.isEmpty else { return [] }
        let dayStamp = PlanDates.isoDay.string(from: date)
        let daySlots = slots ?? store.slots(on: date)
        var out = DayPlanner.plan(
            date: date,
            wake: wake,
            shape: store.plan.dayShape,
            slots: daySlots,
            meals: store.meals(on: date),
            supplements: store.supplements(
                on: date,
                tickDays: tickDays,
                training: daySlots.contains { $0.creditsExposure }
            ),
            takenAt: takenAt,
            monthly: store.plan.monthly,
            recovery: store.plan.recovery
        )
        .filter { isFullyDone($0, completed: completed) }
        .map { "\(dayStamp).\($0.id)" }

        // The session notification is keyed by slot id rather than the event id.
        out += daySlots
            .filter { completed.contains($0.title) }
            .map { "\(dayStamp).session.\($0.id)" }
        return out
    }

    /// Which preference switch governs an event.
    ///
    /// Supplement and meal events are keyed by the `day.yaml` event id — the same keys
    /// `LogStore.seedPreferences` creates from the same source, which is what keeps the
    /// switches in Settings wired to the requests made here.
    private static func preferenceKey(for event: DayPlanner.PlannedEvent) -> String? {
        switch event.kind {
        case .supplement: return "supp.\(event.id)"
        case .meal: return "meal.\(event.id)"
        case .session: return "session"
        case .routine: return "routine.\(event.id)"
        case .winddown: return "prompt.sleep"
        case .wake, .sleep: return nil
        }
    }

    /// Whether an event's completion is already covered by what's been logged.
    ///
    /// A routine ticks a `SessionLog` keyed by its title — the same way a session does —
    /// not by the exercise ids `refs` carries for the Today list. Matching a routine on
    /// `refs` against `completed`, which holds supplement/meal ids and session titles,
    /// can never succeed: the identity spaces don't overlap. Title match also covers a
    /// note-only routine, whose `refs` is empty and so would never satisfy the general check.
    ///
    /// Internal rather than private so it's directly testable, the same reasoning as
    /// `staleIdentifiers`.
    nonisolated static func isFullyDone(_ event: DayPlanner.PlannedEvent, completed: Set<String>) -> Bool {
        if event.kind == .routine { return completed.contains(event.title) }
        return !event.refs.isEmpty && event.refs.allSatisfy(completed.contains)
    }

    /// Unknown keys are on: a new event in `day.yaml` should fire, not go quiet.
    private static func enabled(_ key: String, _ preferences: [String: ReminderPreference]) -> Bool {
        preferences[key]?.enabled ?? true
    }

    private static func time(for key: String, _ preferences: [String: ReminderPreference]) -> DateComponents? {
        if let preference = preferences[key] {
            guard preference.enabled else { return nil }
            return DateComponents(hour: preference.hour, minute: preference.minute)
        }
        guard let fallback = ReminderPreference.defaults[key] else { return nil }
        return DateComponents(hour: fallback.0, minute: fallback.1)
    }

    private static func triggerDate(_ request: UNNotificationRequest) -> Date? {
        (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
    }

    /// How hard a reminder is allowed to push.
    ///
    /// `.timeSensitive` is the only lever iOS gives an app without Apple's approval: it
    /// breaks through Focus and the scheduled summary, and sits on the lock screen for an
    /// hour instead of being filed away. There is no API for a custom vibration — the haptic
    /// is whatever the alert sound triggers, decided by the ring switch and the phone's own
    /// haptic settings. Critical alerts, the ones that ignore silent mode, need an
    /// entitlement Apple grants case by case, so they're not on the table here.
    ///
    /// Needs the Time Sensitive Notifications capability on the target. Without it the level
    /// is ignored and delivery falls back to `.active`, which is what it was before — so this
    /// degrades quietly rather than failing.
    private static func make(
        id: String,
        title: String,
        body: String,
        at date: Date,
        category: String? = nil,
        userInfo: [String: String] = [:],
        level: UNNotificationInterruptionLevel = .timeSensitive
    ) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.interruptionLevel = level
        content.userInfo = userInfo
        if let category { content.categoryIdentifier = category }

        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute], from: date
        )
        return UNNotificationRequest(
            identifier: id,
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        )
    }
}
