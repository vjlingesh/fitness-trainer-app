import SwiftData
import SwiftUI
import UserNotifications

/// Which tab is showing. A notification tap can move it, so it lives above the tab view.
@MainActor
final class Router: ObservableObject {
    @Published var tab: Tab

    enum Tab: String {
        case today, workout, body, week, more
    }

    /// Set `SCREENSHOT_TAB` in the scheme's environment to open straight onto a tab and
    /// skip the notification prompt — used when grabbing screenshots of the simulator.
    static var screenshotTab: Tab? {
        ProcessInfo.processInfo.environment["SCREENSHOT_TAB"].flatMap(Tab.init(rawValue:))
    }

    init() {
        tab = Self.screenshotTab ?? .today
    }
}

@main
struct FitnessTrainerApp: App {
    @StateObject private var plan = PlanStore()
    @StateObject private var router = Router()
    @StateObject private var ai = AISettings()
    @Environment(\.scenePhase) private var scenePhase
    private let container: ModelContainer
    /// The phone's health store. Off unless the switch in More is on, and read-only always.
    private let health: HealthReader = HealthKitReader()
    private let notificationDelegate: NotificationDelegate
    /// Non-nil when the on-disk store wouldn't open and the app is running on an empty
    /// in-memory one. Surfaced on Today so it can't be mistaken for a fresh install.
    private let storeError: Error?

    init() {
        switch ModelContainer.app() {
        case .success(let opened):
            container = opened
            storeError = nil
        case .failure(let error):
            // The store exists but won't open under this schema. Crashing here would leave
            // months of logs sealed in a file with no way to reach them, so the app comes
            // up on an empty in-memory store and says what happened instead.
            //
            // The force is the genuine last resort and not an oversight: `init` has to
            // produce a container, and an in-memory one failing means SwiftData cannot build
            // a store from the schema at all — there is no degraded mode left to fall back
            // to, and no UI to report it from. It is narrower than the crash this branch
            // exists to avoid, which is the on-disk store failing to *open*.
            // swiftlint:disable:next force_try
            container = try! ModelContainer.inMemory()
            storeError = error
        }
        // Wired here rather than in `.task`: tapping "I'm awake" on the lock screen while
        // the app is terminated launches it in the background purely to deliver that
        // response, and a delegate installed after the first render arrives too late — the
        // tap is dropped and the wake stamp never written.
        notificationDelegate = NotificationDelegate(container: container)
        UNUserNotificationCenter.current().delegate = notificationDelegate
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(plan)
                .environmentObject(router)
                .environmentObject(ai)
                .environment(\.storeFailure, storeError.map { "\($0)" })
                .task {
                    notificationDelegate.router = router
                    notificationDelegate.plan = plan
                    let context = container.mainContext
                    LogStore.seedPreferences(plan.plan.dayShape, in: context)
                    // Meal photos are never kept. This clears up after the build that did,
                    // flagging the rows in the same pass so a missing file never reads as a
                    // store that lost something.
                    LogStore.purgeMealPhotos(in: context)
                    ScreenshotSeed.populate(context, plan: plan.plan)
                    guard Router.screenshotTab == nil else { return }
                    await ReminderScheduler.requestAuthorization()
                    ReminderScheduler.registerCategories()
                    // Anything left from a previous day is asking about doses that are
                    // already taken or already missed.
                    await ReminderScheduler.clearDeliveredFromPreviousDays()
                    // Before the reschedule, because a wake stamp is what every movable
                    // event is placed against — arming a queue and then moving its anchor
                    // would leave the two disagreeing until the next foreground.
                    await importSleep()
                    await ReminderScheduler.reschedule(
                        store: plan,
                        preferences: LogStore.preferences(in: context),
                        wakeToday: LogStore.wakeTime(on: .now, in: context),
                        tickDays: LogStore.supplementTickDays(in: context),
                        takenAt: LogStore.supplementTickTimes(on: .now, in: context),
                        completed: LogStore.completedRefs(on: .now, in: context),
                        resolveSlots: SessionResolver.slotResolver(plan: plan, context: context)
                    )
                }
                // The nightly refresh. Reminders are armed a week out, but which session a
                // day contains is no longer fixed — `Rotation` reads recovery debt, and debt
                // decays by the hour, so a queue built last night can name the wrong session
                // this morning with nobody having touched anything. Rebuilding on the first
                // foreground of a new day is what keeps the two in step; `rescheduleIfDayChanged`
                // is a no-op on every other foreground.
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active, Router.screenshotTab == nil else { return }
                    let context = container.mainContext
                    Task {
                        // A morning read here rather than only at launch: the app is
                        // usually already running when the night's samples arrive, and a
                        // ring writes them when it syncs rather than when you get up.
                        let filled = await importSleep()
                        let preferences = LogStore.preferences(in: context)
                        let wake = LogStore.wakeTime(on: .now, in: context)
                        let ticks = LogStore.supplementTickDays(in: context)
                        let taken = LogStore.supplementTickTimes(on: .now, in: context)
                        let done = LogStore.completedRefs(on: .now, in: context)
                        let resolve = SessionResolver.slotResolver(plan: plan, context: context)
                        // A new anchor moves everything movable, so the queue is rebuilt
                        // outright rather than left to the day-changed check — which is a
                        // no-op on the morning this actually fires.
                        if filled {
                            await ReminderScheduler.reschedule(
                                store: plan, preferences: preferences, wakeToday: wake,
                                tickDays: ticks, takenAt: taken, completed: done,
                                resolveSlots: resolve
                            )
                        } else {
                            await ReminderScheduler.rescheduleIfDayChanged(
                                store: plan, preferences: preferences, wakeToday: wake,
                                tickDays: ticks, takenAt: taken, completed: done,
                                resolveSlots: resolve
                            )
                        }
                    }
                }
        }
        .modelContainer(container)
    }

    /// Take last night's wake from Health, when the switch is on and the morning has room.
    ///
    /// Returns whether anything was written. Silent in every other case, including a refused
    /// permission — HealthKit never says whether a read was granted, so "nothing came back"
    /// is the only answer there is, and it is the same answer as a night nobody recorded.
    @MainActor
    @discardableResult
    private func importSleep() async -> Bool {
        guard UserDefaults.standard.bool(forKey: HealthPreference.sleepImportKey) else { return false }
        let context = container.mainContext
        // Checked before the query as well as inside `fillWake`: a stamped morning needs no
        // reading at all, and this is the cheap half of that answer.
        guard LogStore.wakeTime(on: .now, in: context) == nil else { return false }
        let wake = await health.wakeTime(endingOn: .now)
        return LogStore.fillWake(fromHealth: wake, in: context)
    }
}

/// Shows notifications while the app is open, routes session taps to the Workout tab, and
/// answers the two sleep prompts.
///
/// The wake and sleep buttons work from the banner without opening the app, which is the
/// whole point of them — so this needs the model context and the plan to write the stamp
/// and re-time the rest of the day on the spot.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    @MainActor weak var router: Router?
    @MainActor weak var plan: PlanStore?

    /// The container, not a context: it's `Sendable`, so it can be handed over in
    /// `App.init` before any of the UI exists, and the main context is reached from it on
    /// the main actor when an action actually arrives.
    private let container: ModelContainer

    init(container: ModelContainer) {
        self.container = container
        super.init()
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        switch response.actionIdentifier {
        case ReminderScheduler.Action.wake:
            await log(.wake)
            return
        case ReminderScheduler.Action.sleep:
            await log(.sleep)
            return
        default:
            break
        }
        let info = response.notification.request.content.userInfo
        guard let tab = info["tab"] as? String, tab == "workout" else { return }
        await MainActor.run { router?.tab = .workout }
    }

    private enum Stamp { case wake, sleep }

    /// Write the stamp, then rebuild the day around it.
    @MainActor
    private func log(_ stamp: Stamp) async {
        guard let plan else { return }
        let context = container.mainContext
        let now = Date()
        switch stamp {
        case .wake:
            LogStore.markWake(at: now, in: context)
            // Only the backlog: this morning's reminders are still live.
            await ReminderScheduler.clearDeliveredFromPreviousDays(now: now)
        case .sleep:
            LogStore.markSleep(at: now, in: context)
            // The day is over, so all of it can go.
            ReminderScheduler.clearDelivered()
        }
        await ReminderScheduler.reschedule(
            store: plan,
            preferences: LogStore.preferences(in: context),
            wakeToday: LogStore.wakeTime(on: now, in: context),
            tickDays: LogStore.supplementTickDays(in: context),
            takenAt: LogStore.supplementTickTimes(on: now, in: context),
            completed: LogStore.completedRefs(on: now, in: context),
            resolveSlots: SessionResolver.slotResolver(plan: plan, context: context, now: now),
            from: now
        )
    }
}
