import SwiftData
import SwiftUI

/// The week as a strip of seven days plus a coverage readout. One line says whether the
/// week is on plan; the detail is there if you want it, folded away if you don't.
///
/// The window is a calendar week rather than a rolling seven days, and deliberately: the
/// muscle-exposure targets, the deficits and the supplement quotas are all defined per week
/// and reset on Monday. A trailing window would span two template weeks and couldn't be
/// compared against any of them. Paging back is how you see Friday's session on Monday.

/// One calendar day of the displayed week, resolved to whichever phase actually governs
/// that date — not necessarily the phase the week opens on. `weekDays` is what makes a
/// straddling week show each day's real content instead of one phase's template for all
/// seven.
private struct WeekDay: Identifiable {
    let date: Date
    let phase: Phase
    let template: DayTemplate
    var id: String { template.day }
}

struct WeekView: View {
    @EnvironmentObject private var plan: PlanStore
    @Query private var sessionLogs: [SessionLog]

    @State private var showDeficits = false
    @State private var previewing: WeekDay?
    /// Shared with the Workout tab so a previewed day describes the same variants the
    /// session itself will.
    @AppStorage(TrainingLocation.storageKey) private var location: TrainingLocation = .auto
    /// 0 is this week, -1 last, +1 next. Paging moves the whole screen together, so the
    /// numbers always describe the week being looked at. Capped at one week either side:
    /// further back is history the Body tab already summarises, and further forward is the
    /// same template repeating.
    @State private var weekOffset = 0

    private static let range = -1...1

    @State private var today = Date()
    @Environment(\.scenePhase) private var scenePhase

    /// The day the shown week is reckoned from — today when viewing this week, otherwise
    /// the Monday of the week being browsed.
    private var anchor: Date {
        weekOffset == 0
            ? today
            : Calendar.current.date(byAdding: .day, value: weekOffset * 7, to: today) ?? today
    }

    private var isThisWeek: Bool { weekOffset == 0 }

    var body: some View {
        let weekDays = self.weekDays
        let start = PlanDates.weekStart(anchor)
        let history = SessionResolver.history(from: sessionLogs, since: start)
            .filter { $0.date < start.addingTimeInterval(7 * 86_400) }
        // The weekly muscle quota is a property of one governing phase, not a per-day
        // thing, so it still reads off the anchor's own phase — unlike the day strip and
        // schedule below, which must show each day's real content once the window crosses
        // a boundary.
        let phase = plan.phase(on: anchor)
        let deficits = AdaptiveEngine.deficits(for: anchor, phase: phase, history: history)
        let targets = phase.muscleTargets

        Screen(title: "Week", subtitle: weekRange) {
            weekPager
            phaseCaption(weekDays)
            dayStrip(weekDays)
            status(deficits: deficits, targets: targets)
            schedule(weekDays)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { today = Date() }
        }
        // Same reason as `BodyView`: a tab first opened days after launch never saw a scene
        // phase change, and would draw its week around the day the app started.
        .onAppear { today = Date() }
        .sheet(item: $previewing) { weekDay in
            DayPreviewSheet(
                day: weekDay.template,
                date: weekDay.date,
                gymOpen: location.gymOpen(phase: weekDay.phase.gymOpen)
            )
                .presentationBackground(Theme.canvas)
        }
    }

    /// Each day of the displayed week, resolved to whichever phase actually governs its
    /// calendar date. Built from the fixed weekday order rather than from one phase's
    /// `week` array — a phase whose template didn't list every day in the same order would
    /// otherwise silently misalign the strip.
    private var weekDays: [WeekDay] {
        let start = PlanDates.weekStart(anchor)
        return PlanDates.weekOrder.enumerated().compactMap { index, key in
            let date = Calendar.current.date(byAdding: .day, value: index, to: start) ?? start
            let phase = plan.phase(on: date)
            guard let template = phase.day(key) else { return nil }
            return WeekDay(date: date, phase: phase, template: template)
        }
    }

    /// A one-line note for when the displayed week doesn't belong to one phase — the day
    /// strip and schedule already render each day's own content in that case; this is what
    /// says why, rather than leaving a changed Thursday unexplained.
    @ViewBuilder
    private func phaseCaption(_ weekDays: [WeekDay]) -> some View {
        let names = orderedPhaseNames(weekDays)
        if names.count > 1 {
            Text("Crosses phases: \(names.joined(separator: " → "))")
                .font(Theme.text(.caption))
                .foregroundStyle(Theme.inkMuted)
        }
    }

    /// Phase names in the order they first appear across the week, without repeats.
    private func orderedPhaseNames(_ weekDays: [WeekDay]) -> [String] {
        var seen: Set<String> = []
        var names: [String] = []
        for weekDay in weekDays where !seen.contains(weekDay.phase.id) {
            seen.insert(weekDay.phase.id)
            names.append(weekDay.phase.name)
        }
        return names
    }

    private var weekRange: String {
        let start = PlanDates.weekStart(anchor)
        let end = start.addingTimeInterval(6 * 86_400)
        let range = start.formatted(.dateTime.day().month()) + " – " + end.formatted(.dateTime.day().month())
        if isThisWeek { return range }
        return "\(range) · \(weekOffset < 0 ? "last" : "next") week"
    }

    /// Back as far as there are logs; forward only to this week, since a future week is
    /// just the template and the Schedule list already shows it.
    private var weekPager: some View {
        HStack(spacing: Theme.Space.lg) {
            Button {
                withAnimation(Theme.settle) { weekOffset -= 1 }
            } label: {
                Image(systemName: "chevron.left")
                    .font(Theme.text(.callout, weight: .bold))
                    .foregroundStyle(weekOffset > Self.range.lowerBound ? Theme.inkMuted : Theme.inert)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Previous week")
            .disabled(weekOffset <= Self.range.lowerBound)

            Spacer()

            if !isThisWeek {
                Button {
                    withAnimation(Theme.settle) { weekOffset = 0 }
                } label: {
                    Text("This week")
                        .font(Theme.text(.detail, weight: .semibold))
                        .foregroundStyle(Theme.done)
                }
                .buttonStyle(.plain)
            }

            Spacer()

            Button {
                withAnimation(Theme.settle) { weekOffset += 1 }
            } label: {
                Image(systemName: "chevron.right")
                    .font(Theme.text(.callout, weight: .bold))
                    .foregroundStyle(weekOffset < Self.range.upperBound ? Theme.inkMuted : Theme.inert)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next week")
            .disabled(weekOffset >= Self.range.upperBound)
        }
    }

    // MARK: - Day strip

    private func dayStrip(_ weekDays: [WeekDay]) -> some View {
        let logsByDay = self.logsByDay
        let todayKey = isThisWeek ? PlanDates.dayKey(today) : ""

        return HStack(spacing: Theme.Space.sm) {
            ForEach(weekDays) { weekDay in
                let day = weekDay.template
                let trainingSlots = day.slots.filter { $0.creditsExposure }
                let dayLogs = logsByDay[day.day] ?? []
                let done = Self.isDayDone(logs: dayLogs)
                let missed = Self.isDayMissed(
                    trainingSlots: trainingSlots, logs: dayLogs, dayKey: day.day, todayKey: todayKey,
                    doneElsewhere: movedTitles(from: day.day)
                )

                VStack(spacing: 6) {
                    Text(String(day.day.prefix(1)))
                        .font(Theme.text(.micro, weight: .semibold))
                        .foregroundStyle(day.day == todayKey ? Theme.ink : Theme.inkFaint)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(fill(done: done, missed: missed, hasTraining: !trainingSlots.isEmpty))
                        .frame(height: 44)
                        .overlay {
                            if day.day == todayKey {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(Theme.ink, lineWidth: 1.5)
                            }
                        }
                }
            }
        }
    }

    /// Titles completed this week on a day other than `dayKey`.
    private func movedTitles(from dayKey: String) -> Set<String> {
        Set(doneDayByTitle.filter { $0.value != dayKey }.keys)
    }

    private func fill(done: Bool, missed: Bool, hasTraining: Bool) -> Color {
        if done { return Theme.done }
        if missed { return Theme.accent.opacity(0.85) }
        return hasTraining ? Theme.inert : Theme.inert.opacity(0.45)
    }

    /// Whether any of a day's logs represent training actually completed. Not keyed by
    /// slot title on purpose: a swap's replacement and a bonus session both have titles
    /// that by definition aren't in the day's template, so a title-keyed lookup structurally
    /// can't see either.
    static func isDayDone(logs: [SessionLog]) -> Bool {
        logs.contains { $0.done && $0.countsAsTraining }
    }

    /// Whether a training day was skipped outright, as opposed to swapped for something
    /// else. A planned slot that was swapped away carries `wasSwapped` even when what
    /// replaced it doesn't itself count as training (a mobility class, say) — that's still
    /// not a missed day, just not a credited one either.
    /// - Parameter doneElsewhere: titles completed on some *other* day this week. A session
    ///   that rolled forward and was done on Tuesday leaves Monday with no log row of its
    ///   own, and reading that as a miss is the grid lying about a week that went fine.
    static func isDayMissed(
        trainingSlots: [Slot], logs: [SessionLog], dayKey: String, todayKey: String,
        doneElsewhere: Set<String> = []
    ) -> Bool {
        guard !trainingSlots.isEmpty, !trainingSlots.allSatisfy(\.optional),
              PlanDates.isEarlierInWeek(dayKey, than: todayKey), !isDayDone(logs: logs)
        else { return false }
        let swapped = trainingSlots.contains { slot in
            logs.first { $0.slotTitle == slot.title }?.wasSwapped == true
        }
        // Every training slot the day planned turned up somewhere else in the week.
        let allMoved = trainingSlots.allSatisfy { doneElsewhere.contains($0.title) }
        return !swapped && !allMoved
    }

    // MARK: - Status

    @ViewBuilder
    private func status(deficits: [String: Int], targets: [String: Int]) -> some View {
        let behind = deficits.count

        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(Theme.settle) { showDeficits.toggle() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.md) {
                    // Monospace is for figures; the all-clear is a word, so it gets the
                    // text face.
                    Text(behind == 0 ? "On plan" : "\(behind)")
                        .font(behind == 0
                              ? Theme.text(.verdict, weight: .semibold)
                              : Theme.figure(28, weight: .semibold))
                        .foregroundStyle(behind == 0 ? Theme.done : Theme.accent)
                    Text(behind == 0
                         ? "nothing owed this week"
                         : "muscle group\(behind == 1 ? "" : "s") behind")
                        .font(Theme.text(.callout))
                        .foregroundStyle(Theme.inkMuted)
                    Spacer()
                    if behind > 0 {
                        Image(systemName: showDeficits ? "chevron.up" : "chevron.down")
                            .font(Theme.text(.caption, weight: .semibold))
                            .foregroundStyle(Theme.inkFaint)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(behind == 0)

            if showDeficits && behind > 0 {
                VStack(spacing: Theme.Space.sm) {
                    let ordered = deficits.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
                    ForEach(ordered, id: \.key) { muscle, owed in
                        let target = targets[muscle] ?? owed
                        HStack(spacing: Theme.Space.md) {
                            Text(muscle.replacingOccurrences(of: "_", with: " "))
                                .font(Theme.text(.detail))
                                .foregroundStyle(Theme.inkMuted)
                                .frame(width: 120, alignment: .leading)
                            SegmentMeter(done: max(0, target - owed), total: target)
                            Text("\(max(0, target - owed))/\(target)")
                                .font(Theme.figure(12))
                                .foregroundStyle(Theme.inkFaint)
                        }
                    }
                }
                .padding(.top, Theme.Space.lg)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    // MARK: - Schedule

    private func schedule(_ weekDays: [WeekDay]) -> some View {
        let logs = logsByKey
        let todayKey = isThisWeek ? PlanDates.dayKey(today) : ""
        let multiPhase = Set(weekDays.map(\.phase.id)).count > 1
        let doneDay = doneDayByTitle
        let plannedDay = plannedDayByTitle(weekDays)
        let byDay = logsByDay

        return VStack(alignment: .leading, spacing: Theme.Space.lg) {
            RuledHeader(title: "Schedule")
            ForEach(weekDays) { weekDay in
                let day = weekDay.template
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    // Tapping opens what's actually in that day. The Workout tab only ever
                    // shows today, so without this there's no way to see Thursday's
                    // movements before Thursday.
                    Button {
                        previewing = weekDay
                    } label: {
                        HStack(spacing: Theme.Space.sm) {
                            Text(day.day.uppercased())
                                .font(Theme.figure(12, weight: .bold))
                                .foregroundStyle(day.day == todayKey ? Theme.ink : Theme.inkFaint)
                            if day.day == todayKey {
                                Text("today").labelStyleSmallCaps()
                            }
                            // Only shown once the week actually straddles a boundary — the
                            // common case has one phase for all seven days and this would be
                            // noise there.
                            if multiPhase {
                                Text(weekDay.phase.name)
                                    .font(Theme.text(.caption))
                                    .foregroundStyle(Theme.inkFaint)
                                    .lineLimit(1)
                            }
                            Image(systemName: "chevron.right")
                                .font(Theme.text(.tick, weight: .semibold))
                                .foregroundStyle(Theme.inkFaint)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    ForEach(day.slots) { slot in
                        let log = logs["\(day.day)|\(slot.title)"]
                        // Where this session actually happened, when that wasn't here.
                        let movedTo = log?.done == true ? nil : doneDay[slot.title]
                        HStack(alignment: .top, spacing: Theme.Space.md) {
                            marker(
                                slot: slot, log: log, dayKey: day.day,
                                todayKey: todayKey, doneOn: movedTo
                            )
                            VStack(alignment: .leading, spacing: 1) {
                                Text(slot.optional ? "\(slot.title) (optional)" : slot.title)
                                    .font(Theme.text(.callout))
                                    .foregroundStyle(log?.done == true ? Theme.inkMuted : Theme.ink)
                                if let movedTo {
                                    Text("done \(movedTo)")
                                        .font(Theme.text(.caption))
                                        .foregroundStyle(Theme.done)
                                }
                                if let log, log.wasSwapped, !log.reason.isEmpty {
                                    Text(log.reason)
                                        .font(Theme.text(.caption))
                                        .foregroundStyle(Theme.accentText)
                                }
                            }
                            Spacer()
                        }
                    }

                    // Sessions logged on this day that the day's own template never named:
                    // a session the rotation rolled here, a swap's replacement, an extra.
                    // The grid is still the plan, but a plan that says nothing about a day
                    // eighteen sets were logged on is not a week you can read.
                    ForEach(extras(on: day, logs: byDay[day.day] ?? []), id: \.id) { log in
                        HStack(alignment: .top, spacing: Theme.Space.md) {
                            Circle()
                                .fill(log.done ? Theme.done : Theme.rule)
                                .frame(width: 7, height: 7)
                                .padding(.top, 6)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(log.slotTitle)
                                    .font(Theme.text(.callout))
                                    .foregroundStyle(log.done ? Theme.inkMuted : Theme.ink)
                                Text(plannedDay[log.slotTitle].map { "rolled from \($0)" } ?? "off plan")
                                    .font(Theme.text(.caption))
                                    .foregroundStyle(Theme.inkFaint)
                            }
                            Spacer()
                        }
                    }
                }
            }
        }
    }

    /// Rows the day's template doesn't name. Deliberately keyed by title rather than by
    /// slot id: three producers already write titles that aren't planned slot titles, and
    /// the rotation is the fourth.
    private func extras(on day: DayTemplate, logs: [SessionLog]) -> [SessionLog] {
        let planned = Set(day.slots.map(\.title))
        return logs.filter { !planned.contains($0.slotTitle) }.sorted { $0.date < $1.date }
    }

    private func marker(
        slot: Slot, log: SessionLog?, dayKey: String, todayKey: String, doneOn: String? = nil
    ) -> some View {
        let missed = Self.isMissed(
            slot: slot, log: log, dayKey: dayKey, todayKey: todayKey, doneOn: doneOn
        )
        return Circle()
            .fill(log?.done == true ? Theme.done : (missed ? Theme.accent : Theme.rule))
            .frame(width: 7, height: 7)
            .padding(.top, 6)
    }

    /// Whether a scheduled slot should read as a missed training exposure. Static and
    /// internal so the rule is pinned by a test rather than only rendered — a slot
    /// deliberately replaced by something else (`wasSwapped`) is not a deficit, even though
    /// `done` stays false on its own row, which is what distinguishes it from a plain miss.
    /// - Parameter doneOn: the day this slot's session was actually completed on, when that
    ///   is not this day. A rolled session is moved, not missed.
    static func isMissed(
        slot: Slot, log: SessionLog?, dayKey: String, todayKey: String, doneOn: String? = nil
    ) -> Bool {
        log?.done != true && log?.wasSwapped != true && doneOn == nil && slot.creditsExposure
            && !slot.optional && PlanDates.isEarlierInWeek(dayKey, than: todayKey)
    }

    /// This week's logs, the one filter both `logsByKey` and `logsByDay` build from —
    /// two independent re-filters of `sessionLogs` by the same window is exactly the shape
    /// that let the day strip drift out of sync with the per-slot marker.
    private var weekLogs: [SessionLog] {
        let start = PlanDates.weekStart(anchor)
        let end = start.addingTimeInterval(7 * 86_400)
        return sessionLogs.filter { $0.date >= start && $0.date < end }
    }

    private var logsByKey: [String: SessionLog] {
        Dictionary(weekLogs.map { ("\($0.dayKey)|\($0.slotTitle)", $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// A day's logs as a collection rather than only by planned-slot title, for the day
    /// strip — see `isDayDone`/`isDayMissed`.
    private var logsByDay: [String: [SessionLog]] {
        Dictionary(grouping: weekLogs, by: \.dayKey)
    }

    /// Session titles completed this week, and the day each landed on.
    ///
    /// The grid is drawn from the template, but a rolled session is filed under the day it
    /// happened. Without this, Monday's leg day reads as missed all week because its row
    /// lives on Tuesday — the grid saying the plan failed when it did exactly what it is
    /// now designed to do.
    private var doneDayByTitle: [String: String] {
        weekLogs
            .filter(\.done)
            .reduce(into: [:]) { out, log in out[log.slotTitle] = log.dayKey }
    }

    /// Which weekday the phase files each movable session under, so a row that turned up
    /// somewhere else can say where it came from.
    private func plannedDayByTitle(_ weekDays: [WeekDay]) -> [String: String] {
        var out: [String: String] = [:]
        for phase in uniquePhases(weekDays) {
            for candidate in Rotation.movable(in: phase) {
                out[candidate.slot.title] = candidate.dayKey
            }
        }
        return out
    }

    private func uniquePhases(_ weekDays: [WeekDay]) -> [Phase] {
        var seen: Set<String> = []
        return weekDays.compactMap { seen.insert($0.phase.id).inserted ? $0.phase : nil }
    }
}

/// What a day actually contains, before it arrives.
///
/// The Workout tab resolves today and only today, so this is the one place to see
/// Thursday's movements on Monday — with the last weights logged against each, since the
/// useful question about a future session is what you'll be trying to beat.
struct DayPreviewSheet: View {
    let day: DayTemplate
    let date: Date
    let gymOpen: Bool

    @EnvironmentObject private var plan: PlanStore
    @Query private var setLogs: [SetLog]
    @Query private var sleepLogs: [SleepLog]

    /// The whole day, timed. Home sessions, meals and supplements carry no clock of their
    /// own — the planner derives them from the wake anchor — so without running it here the
    /// preview could only show times for booked classes, and the question the screen exists
    /// to answer is how the session sits against lunch, the electrolytes and the yin class.
    private var events: [DayPlanner.PlannedEvent] {
        DayPlanner.plan(
            date: date,
            wake: wakeThatMorning,
            shape: plan.plan.dayShape,
            slots: plan.slots(on: date),
            meals: plan.meals(on: date),
            supplements: plan.supplements(on: date),
            monthly: plan.plan.monthly,
            recovery: plan.plan.recovery
        )
    }

    /// A past day uses the wake actually logged; a future one falls back to the target, so
    /// the times read as "about this" rather than a promise.
    private var wakeThatMorning: Date? {
        let key = PlanDates.isoDay.string(from: date)
        return sleepLogs.first { $0.dayKey == key }?.wakeAt
    }

    /// When each slot is expected, keyed by title — the planner names sessions by title.
    private var slotTimes: [String: Date] {
        events.filter { $0.kind == .session }.reduce(into: [:]) { out, event in
            if let title = event.refs.first { out[title] = event.time }
        }
    }

    /// Future days are a plan; today and the days behind it are a log you can still write
    /// to. Back-filling matters because a session logged the morning after is otherwise
    /// recorded against the wrong day.
    private var isWritable: Bool {
        Calendar.current.startOfDay(for: date) <= Calendar.current.startOfDay(for: .now)
    }

    var body: some View {
        NavigationStack {
            content
        }
    }

    private var content: some View {
        Screen(title: dayName, subtitle: summary) {
            if isWritable, day.slots.contains(where: \.logsSets) {
                NavigationLink {
                    WorkoutView(date: date)
                } label: {
                    HStack(spacing: Theme.Space.sm) {
                        Image(systemName: "square.and.pencil")
                            .font(Theme.text(.callout, weight: .bold))
                        Text(Calendar.current.isDateInToday(date) ? "Log this session" : "Review or add sets")
                            .font(Theme.text(.body, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .foregroundStyle(Theme.canvas)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.done))
                }
                .buttonStyle(.plain)
            }

            timeline

            ForEach(day.slots) { slot in
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    RuledHeader(
                        title: slot.optional ? "\(slot.title) (optional)" : slot.title,
                        trailing: slotHeading(slot)
                    )

                    if !slot.detail.isEmpty, plan.exercises(for: slot).isEmpty {
                        Text(slot.detail)
                            .font(Theme.text(.detail))
                            .foregroundStyle(Theme.inkFaint)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    ForEach(Array(plan.exercises(for: slot).enumerated()), id: \.element.id) { index, exercise in
                        if index > 0 { RowRule(inset: 0) }
                        movement(exercise)
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    /// The day in order — session, meals, supplements — so the alignment between them is
    /// visible at a glance rather than inferred.
    private var timeline: some View {
        VStack(alignment: .leading, spacing: 0) {
            RuledHeader(
                title: "The day",
                trailing: wakeThatMorning == nil ? "from \(plan.plan.dayShape.wakeDefault)" : nil
            )
            ForEach(events.filter { $0.kind != .wake }) { event in
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.md) {
                    Text(clock(event.time))
                        .font(Theme.figure(12, weight: event.pinned ? .semibold : .regular))
                        .foregroundStyle(event.pinned ? Theme.ink : Theme.inkFaint)
                        .frame(width: 46, alignment: .leading)
                    Text(event.title)
                        .font(Theme.text(.detail))
                        .foregroundStyle(event.kind == .session ? Theme.ink : Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if event.pinned {
                        Text("booked").labelStyleSmallCaps()
                    }
                }
                .padding(.vertical, 5)
            }
        }
    }

    /// A booked class shows its real time; anything else shows the planner's estimate.
    private func slotHeading(_ slot: Slot) -> String? {
        if !slot.time.isEmpty { return slot.time }
        guard let time = slotTimes[slot.title] else { return nil }
        return "~\(clock(time))"
    }

    private func clock(_ time: Date) -> String {
        time.formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)).minute())
    }

    private var dayName: String {
        ["Mon": "Monday", "Tue": "Tuesday", "Wed": "Wednesday", "Thu": "Thursday",
         "Fri": "Friday", "Sat": "Saturday", "Sun": "Sunday"][day.day] ?? day.day
    }

    private var summary: String {
        let training = day.slots.filter(\.creditsExposure).count
        let movements = day.slots.reduce(0) { $0 + $1.exerciseIds.count }
        if movements == 0 {
            return training == 0 ? "Rest and recovery" : "\(training) booked"
        }
        return "\(movements) movement\(movements == 1 ? "" : "s")"
    }

    private func movement(_ exercise: Exercise) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(exercise.name)
                    .font(Theme.text(.rowTitle, weight: .medium))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Text(lastLogged(exercise) ?? "—")
                    .font(Theme.figure(12))
                    .foregroundStyle(Theme.inkFaint)
            }
            Text(exercise.instructions(gymOpen: gymOpen))
                .font(Theme.text(.caption))
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, Theme.Space.sm)
    }

    /// The heaviest set from the most recent day this movement was logged — the number to
    /// beat, rather than a full history nobody reads in a preview.
    private func lastLogged(_ exercise: Exercise) -> String? {
        let sets = LogStore.previousSets(setLogs, exerciseID: exercise.id, before: date)
        guard let best = sets.max(by: { ($0.weight, $0.reps) < ($1.weight, $1.reps) }) else {
            return nil
        }
        return best.weight > 0
            ? "\(Int(best.weight)) lb × \(best.reps)"
            : "\(best.reps) reps"
    }
}
