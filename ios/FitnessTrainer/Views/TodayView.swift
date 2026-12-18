import SwiftData
import SwiftUI

/// The day as one instrument panel: what to train, what to take, what to eat, and how the
/// protein target is tracking.
struct TodayView: View {
    @EnvironmentObject private var plan: PlanStore
    @Environment(\.modelContext) private var context

    // Queried rather than fetched by hand, so ticking anything redraws the whole screen —
    // including the counters — without a refresh counter.
    @Query private var supplementTicks: [SupplementTick]
    @Query private var mealTicks: [MealTick]
    @Query private var mealLogs: [MealLog]
    @Query private var sessionLogs: [SessionLog]
    /// Only the engine's recovery input needs these, but they have to arrive as a query:
    /// recovery debt now counts the sets that were actually logged.
    @Query private var setLogs: [SetLog]
    @Query private var customExercises: [CustomExercise]
    @Query private var sleepLogs: [SleepLog]
    @Query private var overrideRows: [DayShapeOverride]
    @Query private var scaleReadings: [ScaleReading]

    /// Re-read when the app comes back to the foreground. A stored `let` would keep
    /// yesterday's date after the app sat open overnight, and every tick would then be
    /// written against yesterday's day key.
    @State private var today = Date()
    /// The meal slot whose capture sheet is open. Ticking the planned meal is still one
    /// tap; this is the other path, for the meals that weren't the plan.
    @State private var logging: Meal?
    /// The swap sheet's entry point: replacing a planned slot or adding one on top of the plan.
    @State private var swapping: SwapTarget?
    @AppStorage(SessionChoice.key) private var sessionChoice = "" // a Workout switch re-renders
    /// Set when logging something that wasn't planned. A separate flag from `logging`,
    /// which is keyed on a planned meal there isn't one of.
    @State private var loggingAdhoc = false
    /// The slot whose alternates list is open, if any.
    @State private var picking: Meal?
    /// The row whose time is being edited from the timeline.
    @State private var retiming: RetimeTarget?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.storeFailure) private var storeFailure

    private var todayKey: String { PlanDates.isoDay.string(from: today) }

    private func isTicked(supplement id: String) -> Bool {
        supplementTicks.contains { $0.supplementID == id && $0.dayKey == todayKey }
    }

    /// When each supplement was ticked today, so the doses that must stay clear of the
    /// minerals space themselves against what actually happened.
    private var takenAt: [String: Date] {
        supplementTicks
            .filter { $0.dayKey == todayKey }
            .reduce(into: [:]) { out, tick in
                out[tick.supplementID] = max(out[tick.supplementID] ?? tick.date, tick.date)
            }
    }

    /// Which days each supplement was ticked, from the live query — so ticking a quota
    /// supplement immediately settles whether it's owed again later in the week.
    private var tickDays: [String: Set<String>] {
        supplementTicks.reduce(into: [:]) { out, tick in
            out[tick.supplementID, default: []].insert(tick.dayKey)
        }
    }

    private func isTicked(meal id: String) -> Bool {
        mealTicks.contains { $0.mealID == id && $0.dayKey == todayKey }
    }

    var body: some View {
        Screen(
            title: today.formatted(.dateTime.weekday(.wide)),
            subtitle: today.formatted(.dateTime.day().month(.wide)) + " · " + shortPhase
        ) {
            storeWarning
            sleepPanel
            food
            timeline
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { today = Date() }
        }
        // A stale `today` here writes ticks against the wrong day key, so re-stamp on the
        // way in as well as on foreground — see `BodyView` for the case that leaks past the
        // scene phase check.
        .onAppear { today = Date() }
        .sheet(item: $logging) { meal in
            MealLogView(
                existing: loggedMeal(slot: meal.slot),
                slot: meal.slot,
                plannedMeal: meal
            )
            .presentationBackground(Theme.canvas)
        }
        .sheet(item: $swapping) { target in
            SwapSheet(replacing: target.slot, date: today)
                .presentationBackground(Theme.canvas)
        }
        .sheet(item: $picking) { meal in
            AlternatesView(planned: meal, date: today, targets: dynamicTargets.nutrients)
                .presentationBackground(Theme.canvas)
        }
        .sheet(isPresented: $loggingAdhoc) {
            MealLogView(existing: nil, slot: MealLog.adhocSlot, plannedMeal: nil)
                .presentationBackground(Theme.canvas)
        }
        .sheet(item: $retiming) { target in
            RetimeSheet(target: target) { time in
                let ok = correctTime(for: target, to: time)
                if ok { rearm() }
                return ok
            }
            .presentationBackground(Theme.canvas)
        }
    }

    /// Today's logged meal for a slot, if one was captured. Read from the live query, so
    /// saving the sheet redraws the row and the totals without a refresh counter.
    ///
    /// `.first` assumes at most one log per slot per day, which holds for every call site —
    /// both pass a planned meal's slot, and a planned slot is logged at most once. It does
    /// not hold for `MealLog.adhocSlot`: a day can carry several ad-hoc rows, and this must
    /// never be called with that slot.
    private func loggedMeal(slot: String) -> MealLog? {
        mealLogs.first { $0.dayKey == todayKey && $0.slot == slot }
    }

    /// An empty app after months of logging would otherwise look like a fresh install.
    @ViewBuilder
    private var storeWarning: some View {
        if let failure = storeFailure {
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                RuledHeader(title: "Logs not loaded")
                Text("The saved logs couldn't be opened, so nothing here is being recorded. "
                     + "Don't log today's work — reinstall from Xcode first.")
                    .font(Theme.text(.detail, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(failure)
                    .font(Theme.figure(11))
                    .foregroundStyle(Theme.inkFaint)
                    .lineLimit(3)
            }
        }
    }

    // MARK: - Sleep

    /// Today's row, which the whole day is timed from.
    private var todayLog: SleepLog? {
        sleepLogs.first { $0.dayKey == todayKey }
    }

    /// The row tonight's bedtime will land in — the same rule `markSleep` writes by, so the
    /// button label reads off the row that gets written.
    private var tonightLog: SleepLog? {
        let key = PlanDates.isoDay.string(from: PlanDates.sleepWakeDay(for: today))
        return sleepLogs.first { $0.dayKey == key }
    }

    private var wakeToday: Date? { todayLog?.wakeAt }

    @ViewBuilder
    private var sleepPanel: some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            RuledHeader(title: "Sleep", trailing: sleepFigure)

            if let wake = wakeToday {
                Text("Awake since \(clockLabel(wake)) — the day is timed from there.")
                    .font(Theme.text(.detail))
                    .foregroundStyle(Theme.inkFaint)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Tap when you're up and everything below re-times around it.")
                    .font(Theme.text(.detail))
                    .foregroundStyle(Theme.inkFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: Theme.Space.md) {
                InstrumentButton(
                    title: wakeToday == nil ? "I'm awake" : "Awake \(clockLabel(wakeToday!))",
                    systemImage: "sun.max",
                    filled: wakeToday == nil
                ) {
                    LogStore.markWake(at: Date(), in: context)
                    // Sweep yesterday's leftovers, but keep this morning's — a reminder
                    // that fired at 07:10 is still worth seeing at 07:15.
                    Task { await ReminderScheduler.clearDeliveredFromPreviousDays() }
                    rearm()
                }
                InstrumentButton(
                    title: tonightLog?.sleepAt == nil ? "Going to sleep" : "Slept \(clockLabel(tonightLog!.sleepAt!))",
                    systemImage: "moon",
                    filled: false
                ) {
                    LogStore.markSleep(at: Date(), in: context)
                    ReminderScheduler.clearDelivered()
                    rearm()
                }
            }
        }
    }

    /// Last night's duration, once both ends are stamped.
    private var sleepFigure: String? {
        guard let hours = todayLog?.hours else { return nil }
        return String(format: "%.1f h", hours)
    }

    /// Stamps an implied wake when the tick is wake-anchored, and mirrors what the "I'm
    /// awake" button does beyond the stamp itself so the app ends up in the same state
    /// either way. `rearm()` still runs separately at every call site afterwards.
    private func implyWakeIfNeeded(wakeAnchored: Bool) {
        guard wakeAnchored, LogStore.implyWake(at: Date(), in: context) else { return }
        Task { await ReminderScheduler.clearDeliveredFromPreviousDays() }
    }

    /// Re-arm the week's notifications so a stamp takes effect immediately.
    private func rearm() {
        let preferences = LogStore.preferences(in: context)
        let wake = LogStore.wakeTime(on: today, in: context)
        let ticks = LogStore.supplementTickDays(in: context)
        let takenToday = LogStore.supplementTickTimes(on: today, in: context)
        let done = LogStore.completedRefs(on: today, in: context)
        let resolve = SessionResolver.slotResolver(plan: plan, context: context, now: today)
        Task {
            await ReminderScheduler.reschedule(
                store: plan, preferences: preferences, wakeToday: wake,
                tickDays: ticks, takenAt: takenToday, completed: done,
                resolveSlots: resolve
            )
        }
    }

    // MARK: - Timeline

    private var events: [DayPlanner.PlannedEvent] {
        Self.settling(
            DayPlanner.plan(
                date: today,
                wake: wakeToday,
                shape: plan.plan.dayShape,
                slots: effectiveSlots,
                meals: plan.meals(on: today),
                supplements: plan.supplements(on: today, tickDays: tickDays, training: isTrainingToday),
                takenAt: takenAt,
                overrides: overrides,
                monthly: plan.plan.monthly,
                recovery: plan.plan.recovery
            ),
            recorded: recordedTime
        )
    }

    /// Move every done row to when it actually happened, and re-sort.
    ///
    /// The planner settles a supplement group itself — it is handed `takenAt` — but it is
    /// never handed the meal, session and routine records, so those rows keep the plan's
    /// arithmetic however late they were ticked or corrected. Correcting lunch to 14:30 then
    /// showed 12:45 in the same place on the timeline while the sheet, which reads the
    /// record, showed 14:30: the correction looked like it hadn't been written.
    ///
    /// `.supplement` is deliberately left alone. `DayPlanner.separate` spaces the gap-bearing
    /// doses against their settled neighbours, and re-timing one here after that pass would
    /// undo the spacing it just computed.
    ///
    /// A `pinned` row settles like any other: a class ticked at 19:40 happened at 19:40,
    /// whatever the studio booked. The pin stays on because it still says why the *plan* put
    /// it there and why the sheet won't offer a move — that flag is about the booking, not
    /// about the row's time.
    static func settling(
        _ events: [DayPlanner.PlannedEvent],
        recorded: (DayPlanner.PlannedEvent) -> Date?
    ) -> [DayPlanner.PlannedEvent] {
        events.map { event in
            guard event.kind != .supplement, let at = recorded(event) else { return event }
            var settled = event
            settled.time = at
            // Nothing renders `settled` yet — `TimelineEntry` reads `pinned` and `moved` —
            // but the field means "this time is a fact", which is now true of this row, and
            // leaving it false would make the value lie to the next reader.
            settled.settled = true
            // A fact outranks a plan-move: the row is where it happened, not where it was
            // put, so the "I chose this" mark would be describing the wrong thing.
            settled.moved = false
            return settled
        }
        // `id` breaks ties: `sorted(by:)` is not documented as stable, and two rows ticked in
        // one sitting can carry the same stamp to the second. Without it the pair could swap
        // places between redraws.
        .sorted { ($0.time, $0.id) < ($1.time, $1.id) }
    }

    /// Today's one-day plan changes, read from the `@Query`'d rows rather than a fresh
    /// fetch — `overrideRows` is what makes this view redraw when one is written or
    /// cleared, so building the dict from anything else would drop that reactivity.
    private var overrides: [String: Date] {
        overrideRows
            .filter { $0.dayKey == todayKey }
            .reduce(into: [:]) { out, row in out[row.eventID] = row.at }
    }

    private var timeline: some View {
        let events = self.events
        // Only what's actually expected today counts. `as_needed` items are shown at their
        // time but stay out of the ratio — fibre_supplement on a low-veg day isn't a missed dose.
        let scheduled = plan.supplements(on: today, tickDays: tickDays, training: isTrainingToday)
        let due = scheduled.filter { $0.frequency != "as_needed" }
        let taken = due.filter { isTicked(supplement: $0.id) }

        return VStack(alignment: .leading, spacing: Theme.Space.md) {
            RuledHeader(title: "The day", trailing: "\(taken.count)/\(due.count) supp")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(events) { event in
                    TimelineEntry(
                        time: clockLabel(event.time),
                        pinned: event.pinned,
                        moved: event.moved,
                        onTapTime: retimable(event) ? { retiming = retimeTarget(for: event) } : nil
                    ) {
                        entry(event)
                    }
                }
            }
        }
    }

    /// The markers — waking, wind-down, lights out — have no plan event to move and no
    /// tick to correct, so they stay plain `Text` rather than gaining an affordance that
    /// does nothing.
    private func retimable(_ event: DayPlanner.PlannedEvent) -> Bool {
        switch event.kind {
        case .wake, .winddown, .sleep: return false
        case .supplement, .meal, .session, .routine: return true
        }
    }

    private func retimeTarget(for event: DayPlanner.PlannedEvent) -> RetimeTarget {
        RetimeTarget(
            id: event.id, title: event.title, at: recordedTime(event) ?? event.time,
            pinned: event.pinned, done: isEventDone(event), overrideID: overrideID(for: event)
        )
    }

    /// The `day.yaml` event id an override write/clear must use, or `nil` when this row
    /// offers no plan-move. `static` and non-private, unlike its neighbours here, so
    /// `RetimeTargetTests` can walk every id `DayPlanner.PlannedEvent` actually produces
    /// without standing up a whole view.
    static func overrideID(for event: DayPlanner.PlannedEvent) -> String? {
        // A monthly recovery row is placed at wake+4h and never consults `overrides`, so a
        // move here would write a key `DayPlanner` never reads.
        if event.id.hasPrefix("monthly.") { return nil }
        // A floating slot has no event id of its own — it shares `day.yaml`'s single
        // `session`-kind event (`home_session`). Moving one moves every floating slot for
        // the day, which is coherent with `DayPlanner` already spacing them off one
        // placement (`placed.addingTimeInterval(index * 30 * 60)`).
        if event.id.hasPrefix("session.") { return "home_session" }
        return event.id
    }

    private func overrideID(for event: DayPlanner.PlannedEvent) -> String? {
        Self.overrideID(for: event)
    }

    /// When `event` actually happened, from the tick or log `isEventDone` found true — not
    /// `event.time`, which for anything but a settled supplement group is the plan's
    /// arithmetic, not a fact. Seeding the sheet from that would let "Correct" rewrite a
    /// real tick to the planned time whenever the wheel wasn't touched.
    ///
    /// `static` and array-taking, like `LogStore`'s helpers, rather than reading `@Query`
    /// state directly — that's what lets `RetimeTargetTests` exercise it without a view.
    static func recordedTime(
        _ event: DayPlanner.PlannedEvent,
        today: Date,
        todayKey: String,
        meals: [Meal],
        mealLogs: [MealLog],
        mealTicks: [MealTick],
        supplementTicks: [SupplementTick],
        sessionLogs: [SessionLog]
    ) -> Date? {
        switch event.kind {
        case .supplement:
            return supplementTicks
                .filter { event.refs.contains($0.supplementID) && $0.dayKey == todayKey }
                .map(\.date).max()
        case .meal:
            guard let meal = meals.first(where: { $0.id == event.refs.first }) else { return nil }
            // Same precedence as `LogStore.dayNutrients` and `correctTime`: the log beats
            // its own tick.
            if let log = mealLogs.first(where: { $0.dayKey == todayKey && $0.slot == meal.slot }) {
                return log.date
            }
            return mealTicks.first { $0.mealID == meal.id && $0.dayKey == todayKey }?.date
        case .session:
            return doneSessionLog(title: event.refs.first ?? event.title, sessionLogs: sessionLogs, today: today)?.date
        case .routine:
            // Routine titles are never prefixed the way an optional floating session's is
            // (see the comment on `isEventDone`'s `.session`/`.routine` split below), so
            // `event.refs` — exercise ids here, not the title — must not be used as a
            // fallback.
            return doneSessionLog(title: event.title, sessionLogs: sessionLogs, today: today)?.date
        case .wake, .winddown, .sleep:
            return nil
        }
    }

    private func recordedTime(_ event: DayPlanner.PlannedEvent) -> Date? {
        Self.recordedTime(
            event, today: today, todayKey: todayKey, meals: plan.meals(on: today),
            mealLogs: mealLogs, mealTicks: mealTicks, supplementTicks: supplementTicks,
            sessionLogs: sessionLogs
        )
    }

    /// The done session log for a title on today, if one exists — the lookup `isEventDone`,
    /// `correctTime` and `recordedTime` all share for `.session`/`.routine`.
    static func doneSessionLog(title: String, sessionLogs: [SessionLog], today: Date) -> SessionLog? {
        let day = Calendar.current.startOfDay(for: today)
        return sessionLogs.first {
            $0.slotTitle == title && Calendar.current.startOfDay(for: $0.date) == day && $0.done
        }
    }

    private func doneSessionLog(title: String) -> SessionLog? {
        Self.doneSessionLog(title: title, sessionLogs: sessionLogs, today: today)
    }

    /// Whether this row already happened, in the same terms `RetimeSheet` needs: a tick or
    /// a done session log, not just `PlannedEvent.settled` — a supplement group is settled
    /// only when every dose in it was actually taken. A meal counts as done from either
    /// record — logging it stands in for ticking it just as it does everywhere else on this
    /// screen (`loggedMeal`, `LogStore.dayNutrients`) — since a logged-only meal still has a
    /// real time to correct.
    private func isEventDone(_ event: DayPlanner.PlannedEvent) -> Bool {
        switch event.kind {
        case .supplement:
            return !event.refs.isEmpty && event.refs.allSatisfy { isTicked(supplement: $0) }
        case .meal:
            guard let meal = plan.meals(on: today).first(where: { $0.id == event.refs.first }) else {
                return false
            }
            return isTicked(meal: meal.id) || loggedMeal(slot: meal.slot) != nil
        case .session:
            // Optional floating slots are prefixed ("Optional: <title>") in `event.title`
            // by `DayPlanner`, but `SessionLog.slotTitle` stores the raw title — which
            // `event.refs` also carries here (`refs: [slot.title]`). Match through that.
            return isDone(title: event.refs.first ?? event.title)
        case .routine:
            // The planner never prefixes a routine's title, and `event.refs` here is
            // exercise ids rather than a title, so the `.session` fallback above would be
            // wrong for this case — the branches genuinely differ.
            return isDone(title: event.title)
        case .wake, .winddown, .sleep:
            return false
        }
    }

    /// Correct when `target` actually happened, dispatching to the tick or log that
    /// `isEventDone` found true. Re-derives the event from `events` rather than trusting
    /// stale data in `target`, since the sheet can stay open across a redraw.
    private func correctTime(for target: RetimeTarget, to time: Date) -> Bool {
        guard let event = events.first(where: { $0.id == target.id }) else { return false }
        switch event.kind {
        case .supplement:
            let matches = supplementTicks.filter {
                event.refs.contains($0.supplementID) && $0.dayKey == todayKey
            }
            guard !matches.isEmpty else { return false }
            // Check every match is correctable before writing any of them — mutating
            // `tick.date` inside the same predicate that's still deciding the other matches
            // would make the result depend on iteration order.
            guard matches.allSatisfy({ LogStore.isCorrectable(time, from: $0.date) }) else {
                return false
            }
            for match in matches { _ = LogStore.retime(supplementTick: match, to: time, in: context) }
            return true
        case .meal:
            guard let meal = plan.meals(on: today).first(where: { $0.id == event.refs.first }) else {
                return false
            }
            return LogStore.retime(
                meal: meal.slot, mealID: meal.id, to: time,
                logs: mealLogs, ticks: mealTicks, on: todayKey, in: context
            )
        case .session:
            // See `isEventDone`'s `.session` case: match on the unprefixed title, which
            // `event.refs` carries for a session and `event.title` does not always.
            guard let log = doneSessionLog(title: event.refs.first ?? event.title) else { return false }
            return LogStore.retime(session: log, to: time, in: context)
        case .routine:
            guard let log = doneSessionLog(title: event.title) else { return false }
            return LogStore.retime(session: log, to: time, in: context)
        case .wake, .winddown, .sleep:
            return false
        }
    }

    @ViewBuilder
    private func entry(_ event: DayPlanner.PlannedEvent) -> some View {
        switch event.kind {
        case .wake:
            MarkerRow(title: "Woke up", detail: wakeNote(event.time), systemImage: "sun.max")
        case .winddown:
            MarkerRow(title: event.title, detail: event.detail, systemImage: "moon.stars")
        case .sleep:
            MarkerRow(
                title: event.title,
                detail: lateDoseNote(before: event.time) ?? event.detail,
                systemImage: "bed.double"
            )

        case .session:
            if let slot = plan.slots(on: today).first(where: { $0.title == event.refs.first }) {
                TickRow(
                    isOn: isDone(slot),
                    title: event.title,
                    detail: slot.detail.isEmpty ? nil : slot.detail,
                    figure: event.pinned ? "booked" : nil
                ) {
                    toggleDone(slot, session: nil)
                }
                if !slot.ref.isEmpty {
                    Button {
                        swapping = .replacing(slot)
                    } label: {
                        HStack(spacing: Theme.Space.md) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(Theme.text(.callout, weight: .medium))
                                .frame(width: 22, height: 22)
                            Text("Did something else")
                                .font(Theme.text(.callout, weight: .medium))
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(Theme.done)
                        .padding(.vertical, Theme.Space.md)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

        case .routine:
            // The morning mobility block. It isn't a slot — it runs on rest days too — but
            // it's logged through the same session log so adherence reads the same way.
            // The drills themselves live on the Workout tab: seven names on one line turned
            // this row into the densest thing on the timeline, and the timeline's job is
            // when, not how.
            TickRow(
                isOn: isDone(title: event.title),
                title: event.optional ? "Optional: \(event.title)" : event.title,
                detail: drillCount(event.refs),
                note: event.detail.isEmpty ? nil : event.detail
            ) {
                // A monthly item (`monthly.<ref>`) is recovery, not resistance work — no
                // muscles, so it heats nothing on the body map and credits no exposure.
                //
                // A daily block is different: it warms what it warms. The list comes off the
                // *event* rather than off its drills, because a warm-up drill carries no
                // `muscles:` by design — `muscleTargets` reads those and a leg swing tagged
                // `quads` would credit a quad session nobody did. `muscleTargets` never looks
                // at the day shape, so this can only reach the heat map, where
                // `TrainingRecord.intensity` scales mobility to 0.35. Warm, not trained.
                implyWakeIfNeeded(wakeAnchored: plan.plan.isWakeAnchored(eventID: event.id))
                let isMonthly = event.id.hasPrefix("monthly.")
                toggleDone(
                    title: event.title,
                    kind: isMonthly ? "recovery" : "mobility",
                    muscles: isMonthly ? [] : event.muscles
                )
            }

        case .meal:
            if let meal = plan.meals(on: today).first(where: { $0.id == event.refs.first }) {
                let logged = loggedMeal(slot: meal.slot)
                VStack(alignment: .leading, spacing: 0) {
                    TickRow(
                        isOn: isTicked(meal: meal.id) || logged != nil,
                        title: meal.name,
                        detail: meal.slot,
                        figure: logged.map { "\($0.proteinG) g" } ?? "\(meal.proteinG) g"
                    ) {
                        LogStore.toggle(meal: meal.id, on: today, in: context)
                        implyWakeIfNeeded(wakeAnchored: plan.plan.isWakeAnchored(eventID: event.id))
                        rearm()
                    }

                    // Two more paths, and they answer different questions — which is why they
                    // are two controls and not one menu. "Don't fancy it" wants the list we
                    // wrote and needs no network; "log what you ate" wants the estimator.
                    HStack(spacing: Theme.Space.lg) {
                        if logged == nil && !plan.plan.nutrition.alternates.isEmpty {
                            Button { picking = meal } label: {
                                HStack(spacing: Theme.Space.sm) {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                        .font(Theme.text(.caption, weight: .semibold))
                                    Text("Don't fancy it?").font(Theme.text(.caption))
                                }
                                .foregroundStyle(Theme.inkFaint)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            logging = meal
                        } label: {
                            HStack(spacing: Theme.Space.sm) {
                                Image(systemName: logged == nil ? "camera" : "square.and.pencil")
                                    .font(Theme.text(.caption, weight: .semibold))
                                Text(logged.map { "\($0.kcal) kcal logged — edit" } ?? "Log what you ate")
                                    .font(Theme.text(.caption))
                            }
                            .foregroundStyle(Theme.inkFaint)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.bottom, Theme.Space.md)
                }
            }

        case .supplement:
            VStack(alignment: .leading, spacing: 0) {
                if event.deferred {
                    Text(event.deferredReason)
                        .font(Theme.text(.caption, weight: .medium))
                        .foregroundStyle(Theme.inkMuted)
                        .padding(.top, Theme.Space.md)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !event.detail.isEmpty {
                    Text(event.detail)
                        .font(Theme.text(.caption))
                        .foregroundStyle(Theme.inkFaint)
                        .padding(.top, Theme.Space.md)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(supplements(in: event).enumerated()), id: \.element.id) { index, supplement in
                    if index > 0 { RowRule(inset: 0) }
                    TickRow(
                        isOn: isTicked(supplement: supplement.id),
                        title: supplement.name,
                        detail: quotaLabel(supplement) ?? (supplement.withFood ? "with food" : nil),
                        note: supplement.owned ? nil : "not bought yet",
                        figure: supplement.dose
                    ) {
                        LogStore.toggle(supplement: supplement.id, on: today, in: context)
                        implyWakeIfNeeded(wakeAnchored: plan.plan.isWakeAnchored(eventID: event.id))
                        // Ticking changes the shape of the rest of the day — the doses
                        // spaced against this one move, and a weekly quota may now be met.
                        // Pending notifications are still rewritable until they fire, so
                        // re-arm rather than leave banners that contradict the screen.
                        rearm()
                    }
                    // Still tappable if you take it anyway — the planner's job is to say
                    // today isn't a good day for it, not to hide the row.
                    .opacity(event.deferred ? 0.55 : 1)
                }
            }
        }
    }

    /// The gap between when you got up and when the plan wanted you up.
    ///
    /// Without this a 09:00 start looks like a normal day, because everything downstream
    /// silently shifted to accommodate it. The target is the point of comparison; the day
    /// still runs off the real stamp.
    private func wakeNote(_ actual: Date) -> String? {
        guard wakeToday != nil else { return "assumed \(plan.plan.dayShape.wakeDefault)" }
        let target = DayPlanner.clock(plan.plan.dayShape.wakeDefault, on: today)
        let minutes = Int(actual.timeIntervalSince(target) / 60)
        guard abs(minutes) >= 30 else { return nil }
        let hours = abs(minutes) / 60
        let mins = abs(minutes) % 60
        let amount = hours > 0 ? "\(hours) h \(mins) min" : "\(mins) min"
        return minutes > 0
            ? "\(amount) after the \(plan.plan.dayShape.wakeDefault) target"
            : "\(amount) before the \(plan.plan.dayShape.wakeDefault) target"
    }

    /// What a late magnesium actually costs tonight.
    ///
    /// The two hours is how long magnesium takes to peak, so it's a property of the dose,
    /// not of bedtime — chasing the tick with a later bedtime would reintroduce exactly the
    /// drift that fixing bedtime removed. So the row reports the gap you've actually got and
    /// leaves the target alone.
    private func lateDoseNote(before bedtime: Date) -> String? {
        let bedtimeSlot = plan.plan.supplements.filter { $0.daySlot == "bedtime" && !$0.standby }
        let ids = Set(bedtimeSlot.map(\.id))
        let takenTonight = supplementTicks
            .filter { ids.contains($0.supplementID) && $0.dayKey == todayKey }
            .map(\.date)
        guard let latest = takenTonight.max() else { return nil }

        let minutes = Int(bedtime.timeIntervalSince(latest) / 60)
        guard minutes < 105 else { return nil }     // near enough to the 2 h intent
        if minutes < 0 {
            return "Magnesium taken after this — sleep when tired, take it earlier tomorrow"
        }
        return "Magnesium \(minutes) min ago, not 2 h — fine tonight, earlier tomorrow"
    }

    /// "2 of 4 this week" for quota supplements, and a nudge on the day the week stops
    /// being recoverable.
    private func quotaLabel(_ supplement: Supplement) -> String? {
        guard let status = plan.quota(for: supplement, on: today, tickDays: tickDays) else {
            return nil
        }
        return status.mustCatchUp ? "\(status.summary) · last chance this week" : status.summary
    }

    private func supplements(in event: DayPlanner.PlannedEvent) -> [Supplement] {
        plan.supplements(on: today, tickDays: tickDays, training: isTrainingToday).filter { event.refs.contains($0.id) }
    }

    private func clockLabel(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)).minute())
    }

    private var shortPhase: String {
        let name = plan.phase(on: today).name
        return name.split(separator: " -").first.map(String.init) ?? name
    }

    /// The day as it actually stands, with any session the rotation rolled in. The timeline
    /// and the supplement list both read this rather than the weekday template, so a rolled
    /// leg day gets its slot on the timeline and its pre- and post-workout doses.
    private var effectiveSlots: [Slot] {
        SessionResolver.effectiveSlots(
            on: today, plan: plan, logs: sessionLogs, sets: setLogs, customExercises: customExercises
        )
    }

    private var isTrainingToday: Bool {
        effectiveSlots.contains { $0.creditsExposure }
    }

    /// Read by the food panel and handed to the alternates sheet, which must not disagree.
    private var dynamicTargets: Nutrition.Targets {
        plan.targets(
            readings: scaleReadings,
            sessionKinds: effectiveSlots.filter(\.creditsExposure).map(\.kind)
        )
    }

    /// Names the source of the computed macro figures, so a wrong assumption (the RMR report's
    /// non-exercise factor is an unverified "Sedentary" dropdown answer) stays visible rather
    /// than anonymous. Nil with no RMR at all: that path is the plan's own standing target.
    private var energyCaption: String? {
        guard let rmr = plan.plan.metrics.rmr else { return nil }
        let kind = effectiveSlots.filter(\.creditsExposure).map(\.kind).first
        let dayLabel = kind.map { "\($0) day" } ?? "rest day"
        // "Measured" only when it was: an RMR authored as `lab_estimate` must not read as
        // silently precise.
        let source = rmr.method == "indirect_calorimetry" ? "measured RMR" : "estimated RMR"
        return "from \(source) · \(dayLabel)"
    }

    // MARK: - Food

    /// Just the running totals. The meals themselves are ticked off in the timeline, at the
    /// time they're due.
    ///
    /// A slot that was actually logged counts for what was logged; a slot that was only
    /// ticked counts for what the plan said it would be. Counting both would double a meal
    /// that was ticked and then photographed, which is the common order.
    /// The day against its targets: energy and protein as the two figures worth reading at
    /// arm's length, then carbs, fat and the tracked micronutrients as quiet rows beneath.
    ///
    /// The targets are the recommended intake for this body and this goal — computed from the
    /// measured RMR and the catalog's own micronutrient targets — so the bars mean something
    /// specific rather than being generic RDA percentages.
    private var food: some View {
        let targets = dynamicTargets.nutrients
        let intake = todayIntake
        let eaten = intake.total

        return VStack(alignment: .leading, spacing: Theme.Space.md) {
            RuledHeader(title: "Food", trailing: foodCount(intake))
            HStack(alignment: .bottom, spacing: Theme.Space.xl) {
                figure(value: eaten.macros.protein, target: targets.macros.protein, unit: "g protein")
                figure(value: eaten.kcal, target: targets.kcal, unit: "kcal")
            }
            if let energyCaption {
                Text(energyCaption)
                    .font(Theme.text(.caption))
                    .foregroundStyle(Theme.inkFaint)
            }

            VStack(spacing: 0) {
                nutrientRow("Carbs", eaten.macros.carbs, targets.macros.carbs, "g")
                RowRule(inset: 0)
                nutrientRow("Fat", eaten.macros.fat, targets.macros.fat, "g")

                // Micronutrients are shown under the same heading but never mixed into the
                // macro figures above — the plan tracks them for a medical reason, not as
                // part of the energy budget.
                ForEach(plan.plan.nutrition.micronutrients.filter { $0.target != nil }) { nutrient in
                    RowRule(inset: 0)
                    nutrientRow(
                        nutrient.label,
                        eaten.micros[nutrient.id],
                        nutrient.target ?? 0,
                        nutrient.unit
                    )
                }
            }

            // Extras are listed rather than folded into the planned rows: a 400 kcal
            // surprise should read as one.
            if !adhocToday.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    RuledHeader(title: "Extra")
                    VStack(spacing: 0) {
                        ForEach(Array(adhocToday.enumerated()), id: \.element.id) { index, row in
                            if index > 0 { RowRule(inset: 0) }
                            HStack(spacing: Theme.Space.md) {
                                Text(label(for: row))
                                    .font(Theme.text(.callout))
                                    .foregroundStyle(Theme.ink)
                                    .lineLimit(1)
                                Spacer(minLength: Theme.Space.sm)
                                Text("\(row.kcal) kcal")
                                    .font(Theme.figure(11))
                                    .foregroundStyle(Theme.inkFaint)
                            }
                            .padding(.vertical, Theme.Space.sm)
                        }
                    }
                }
            }

            InstrumentButton(title: "I'm eating now", systemImage: "fork.knife", filled: false) {
                loggingAdhoc = true
            }
        }
    }

    /// Today's ad-hoc rows, oldest first, from the live query.
    private var adhocToday: [MealLog] {
        mealLogs
            .filter { $0.dayKey == todayKey && $0.slot == MealLog.adhocSlot }
            .sorted { $0.date < $1.date }
    }

    /// What names an ad-hoc row in the Extra list. A photo-only capture has no typed note,
    /// but it isn't blank: `estimateJSON` still holds the model's `described` sentence, the
    /// one thing that survives the photo. Same preference order as
    /// `MealLogView.estimatorContext`'s prior-meal labels — described, then note, then a
    /// placeholder for a fully manual, undescribed row.
    private func label(for row: MealLog) -> String {
        let described = (try? OpenRouterClient.decode(MealEstimate.self, from: row.estimateJSON))?
            .described ?? ""
        return [described, row.note].first { !$0.isEmpty } ?? "Unnamed"
    }

    /// "2 logged · 1 extra", or nil when nothing has been recorded with numbers.
    ///
    /// `intake.loggedCount` counts every logged row, ad-hoc ones included, so "logged" here
    /// is that total minus the ad-hoc rows — the count of rows that stand in for a planned
    /// meal. Reporting both `loggedCount` and `adhocCount` as-is would read as double
    /// counting: two ad-hoc rows and nothing else would print "2 logged · 2 extra" for what
    /// is two things eaten, not four.
    private func foodCount(_ intake: LogStore.Intake) -> String? {
        let plannedLogged = intake.loggedCount - intake.adhocCount
        var parts: [String] = []
        if plannedLogged > 0 { parts.append("\(plannedLogged) logged") }
        if intake.adhocCount > 0 { parts.append("\(intake.adhocCount) extra") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// One tracked number: what's in, what's wanted, and how far along.
    private func nutrientRow(_ title: String, _ value: Int, _ target: Int, _ unit: String) -> some View {
        HStack(spacing: Theme.Space.md) {
            Text(title)
                .font(Theme.text(.callout))
                .foregroundStyle(Theme.inkMuted)
                .frame(width: 64, alignment: .leading)
            RatioMeter(value: Double(value), target: Double(max(target, 1)))
            Spacer(minLength: Theme.Space.sm)
            Text("\(value) / \(target) \(unit)")
                .font(Theme.figure(11))
                .foregroundStyle(Theme.inkFaint)
        }
        .padding(.vertical, Theme.Space.sm)
    }

    /// The one place today's totals are computed, shared with the coach so the two can't
    /// report different numbers for the same day.
    private var todayIntake: LogStore.Intake {
        LogStore.dayNutrients(
            logs: mealLogs,
            ticks: mealTicks,
            planned: plan.meals(on: today),
            supplements: plan.plan.supplements,
            supplementTicks: supplementTicks,
            on: today
        )
    }

    private func figure(value: Int, target: Int, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(value)")
                    .font(Theme.figure(28, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Text("/ \(target)")
                    .font(Theme.figure(13))
                    .foregroundStyle(Theme.inkFaint)
            }
            RatioMeter(value: Double(value), target: Double(target))
                .frame(width: 110)
            Text(unit)
                .font(Theme.text(.micro))
                .foregroundStyle(Theme.inkFaint)
        }
    }

    // MARK: - Helpers

    private func isDone(_ slot: Slot) -> Bool { isDone(title: slot.title) }

    private func isDone(title: String) -> Bool {
        let day = Calendar.current.startOfDay(for: today)
        return sessionLogs.contains {
            $0.slotTitle == title
                && Calendar.current.startOfDay(for: $0.date) == day
                && $0.done
        }
    }

    /// How much a routine is, without listing it. The drills are on the Workout tab.
    private func drillCount(_ ids: [String]) -> String? {
        let known = ids.filter { plan.catalog[$0] != nil }
        guard !known.isEmpty else { return nil }
        return "\(known.count) drills · see Workout"
    }

    /// Tick or un-tick a routine.
    ///
    /// [muscles] is what the tick warms, and it is empty for everything that warms nothing —
    /// meditation, a monthly recovery item. `SessionResolver.loadHistory` falls back to the
    /// stored muscle list for rows with no sets, which is exactly what this writes.
    private func toggleDone(title: String, kind: String, muscles: [String] = []) {
        guard let log = LogStore.session(
            for: today, title: title, kind: kind, muscles: muscles,
            reason: "", wasSwapped: false, in: context
        ) else { return }
        // Re-stamp the muscles on every tick: a row created before the catalog declared them
        // would otherwise keep warming nothing for as long as it exists.
        log.muscles = muscles
        log.toggleDone()
        try? context.save()
        rearm()
    }

    private func toggleDone(_ slot: Slot, session: AdaptiveEngine.Session?) {
        guard let log = LogStore.session(
            for: today, title: slot.title, kind: slot.kind, muscles: slot.muscles,
            reason: session?.reason ?? "", wasSwapped: session?.isSwap ?? false,
            in: context
        ) else { return }
        // `SessionLog.toggleDone` clears a stale swap record along with the flip — a plain
        // tick is the last word on whether the slot happened, which is what SwapSheet's
        // "Did something else" row sits beside.
        log.toggleDone()
        try? context.save()
        // An unbooked slot floats on the wake anchor (day.yaml's `home_session`); a slot
        // with a `time` is a booked class at a fixed clock time and says nothing about
        // wake. A slot carries no `DayEvent` id of its own to look up directly, so this
        // reads the single `session`-kind event's real `anchor` instead of assuming wake
        // just because the slot floats.
        implyWakeIfNeeded(wakeAnchored: slot.time.isEmpty && plan.plan.floatingSessionIsWakeAnchored)
        rearm()
    }
}

/// The swap sheet's two entry points: replacing a planned slot, or adding a session on top
/// of it. An enum rather than nesting `Slot??` to encode the third "not showing" state —
/// this reads at the call site and matches how `logging: Meal?` already drives its own
/// sheet with `.sheet(item:)`.
enum SwapTarget: Identifiable {
    case replacing(Slot)
    case bonus

    var id: String {
        switch self {
        case .replacing(let slot): return slot.id
        case .bonus: return "bonus"
        }
    }

    var slot: Slot? {
        if case .replacing(let slot) = self { return slot }
        return nil
    }
}
