import Foundation
import SwiftData

/// The handful of writes and lookups the views need. Keeping them here means no view
/// builds its own fetch descriptor or forgets to save.
enum LogStore {

    /// When a record written "for" `date` actually happened.
    ///
    /// The views hold the day in `@State` and re-stamp it on foreground and on appear, so
    /// `date` is the right *day* but is only as fresh as the last re-stamp — sitting on the
    /// Today tab from 06:00 and ticking breakfast at 08:30 would otherwise file the tick at
    /// 06:00. The timeline now shows a done row at its recorded time (`TodayView.settling`),
    /// which turns that drift into the number on screen.
    ///
    /// `now` is only taken when it falls on the same day the record is filed under: a row
    /// whose `date` and `dayKey` disagree is exactly what `LogStore.retime` refuses to
    /// create, and backfilling a past day must keep that day's stamp.
    static func stamp(on date: Date, now: Date = .now) -> Date {
        Calendar.current.isDate(now, inSameDayAs: date) ? now : date
    }

    // MARK: - Sessions

    /// The log row for a session on a date, creating it the first time it's touched.
    static func session(
        for date: Date,
        title: String,
        kind: String,
        muscles: [String],
        reason: String = "",
        wasSwapped: Bool = false,
        in context: ModelContext,
        createIfMissing: Bool = true
    ) -> SessionLog? {
        let dayStart = Calendar.current.startOfDay(for: date)
        let dayEnd = dayStart.addingTimeInterval(86_400)
        let descriptor = FetchDescriptor<SessionLog>(
            predicate: #Predicate { $0.date >= dayStart && $0.date < dayEnd && $0.slotTitle == title }
        )
        if let existing = try? context.fetch(descriptor).first { return existing }
        guard createIfMissing else { return nil }

        let created = SessionLog(
            date: stamp(on: date),
            slotTitle: title,
            kind: kind,
            muscles: muscles,
            wasSwapped: wasSwapped,
            reason: reason
        )
        context.insert(created)
        try? context.save()
        return created
    }

    static func sessions(from start: Date, to end: Date, in context: ModelContext) -> [SessionLog] {
        let descriptor = FetchDescriptor<SessionLog>(
            predicate: #Predicate { $0.date >= start && $0.date < end },
            sortBy: [SortDescriptor(\.date)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    // MARK: - Sets and notes, over query results

    /// These take the rows rather than fetching them, so a view can pass its `@Query`
    /// results in and have SwiftUI redraw when they change. The `in context:` variants below
    /// are for the writers and for callers outside a view.

    static func sets(_ all: [SetLog], for session: SessionLog, exerciseID: String) -> [SetLog] {
        all.filter { $0.sessionID == session.id && $0.exerciseID == exerciseID }
            .sorted { $0.setIndex < $1.setIndex }
    }

    /// The most recent day's sets logged for an exercise before `date`, to show as targets.
    static func previousSets(_ all: [SetLog], exerciseID: String, before date: Date) -> [SetLog] {
        let earlier = all
            .filter { $0.exerciseID == exerciseID && $0.date < date }
            .sorted { $0.date > $1.date }
        guard let latest = earlier.first else { return [] }
        let sameDay = Calendar.current.startOfDay(for: latest.date)
        return earlier
            .filter { Calendar.current.startOfDay(for: $0.date) == sameDay }
            .sorted { $0.setIndex < $1.setIndex }
    }

    /// The best set ever logged for an exercise, **within one way of loading it**.
    ///
    /// `loadType` is required rather than optional, and that is the point. A band set and a
    /// weighted set of the same exercise can't be ranked against each other at all: there is
    /// no pound value for a medium band, and inventing one puts a fictional number at the top
    /// of the history. So they're two histories, and the caller asks for the one matching the
    /// set about to be logged.
    ///
    /// Within weights: heaviest, reps breaking a tie. Within bands: the position on the scale,
    /// reps breaking a tie — and only among sets on the same band type, since a medium loop
    /// band and a medium flat band are different tensions.
    static func personalRecord(_ all: [SetLog], exerciseID: String, loadType: LoadType) -> SetLog? {
        let candidates = all.filter {
            $0.exerciseID == exerciseID && LoadType(wire: $0.loadType) == loadType
        }
        guard loadType == .band else {
            return candidates.max { a, b in a.weight != b.weight ? a.weight < b.weight : a.reps < b.reps }
        }
        return candidates.max { a, b in
            let left = BandTension(rawValue: a.bandTension ?? "")?.step ?? -1
            let right = BandTension(rawValue: b.bandTension ?? "")?.step ?? -1
            return left != right ? left < right : a.reps < b.reps
        }
    }

    static func notes(_ all: [ExerciseNote], for session: SessionLog, exerciseID: String) -> [ExerciseNote] {
        all.filter { $0.sessionID == session.id && $0.exerciseID == exerciseID }
            .sorted { $0.date < $1.date }
    }

    // MARK: - Sets and notes

    static func sets(for session: SessionLog, in context: ModelContext) -> [SetLog] {
        let id = session.id
        let descriptor = FetchDescriptor<SetLog>(
            predicate: #Predicate { $0.sessionID == id },
            sortBy: [SortDescriptor(\.setIndex)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    static func sets(for session: SessionLog, exerciseID: String, in context: ModelContext) -> [SetLog] {
        let id = session.id
        let descriptor = FetchDescriptor<SetLog>(
            predicate: #Predicate { $0.sessionID == id && $0.exerciseID == exerciseID },
            sortBy: [SortDescriptor(\.setIndex)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    /// The most recent sets logged for an exercise before `session`, to show as targets.
    static func previousSets(exerciseID: String, before date: Date, in context: ModelContext) -> [SetLog] {
        let descriptor = FetchDescriptor<SetLog>(
            predicate: #Predicate { $0.exerciseID == exerciseID && $0.date < date },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        let all = (try? context.fetch(descriptor)) ?? []
        guard let latest = all.first else { return [] }
        let sameDay = Calendar.current.startOfDay(for: latest.date)
        return all
            .filter { Calendar.current.startOfDay(for: $0.date) == sameDay }
            .sorted { $0.setIndex < $1.setIndex }
    }

    static func addSet(
        to session: SessionLog,
        exercise: Exercise,
        weight: Double,
        reps: Int,
        in context: ModelContext,
        now: Date = .now,
        loadType: LoadType = .weight,
        tension: BandTension? = nil
    ) {
        let index = sets(for: session, exerciseID: exercise.id, in: context).count + 1
        context.insert(SetLog(
            sessionID: session.id,
            exerciseID: exercise.id,
            exerciseName: exercise.name,
            setIndex: index,
            weight: weight,
            reps: reps,
            date: stamp(for: session, now: now),
            loadType: loadType.rawValue,
            bandTension: loadType == .band ? tension?.rawValue : nil
        ))
        try? context.save()
    }

    /// Corrects a set already logged — the wrong weight or rep count keyed in by mistake.
    /// Leaves `setIndex` and `date` alone: this is a correction to what happened, not a
    /// new event, so it must not reorder the set or move it to another day.
    static func updateSet(_ set: SetLog, weight: Double, reps: Int, in context: ModelContext) {
        set.weight = max(0, weight)
        set.reps = max(1, reps)
        try? context.save()
    }

    /// Which day a set belongs to.
    ///
    /// Logging today keeps the real clock time. Back-filling Thursday's session on Friday
    /// morning stamps it against Thursday — otherwise the set would count toward the wrong
    /// day everywhere that groups by date, which is most places.
    private static func stamp(for session: SessionLog, now: Date) -> Date {
        let calendar = Calendar.current
        return calendar.isDate(session.date, inSameDayAs: now) ? now : session.date
    }

    static func addNote(to session: SessionLog, exerciseID: String, text: String, in context: ModelContext) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        context.insert(ExerciseNote(sessionID: session.id, exerciseID: exerciseID, text: text))
        try? context.save()
    }

    static func notes(for session: SessionLog, in context: ModelContext) -> [ExerciseNote] {
        let id = session.id
        let descriptor = FetchDescriptor<ExerciseNote>(
            predicate: #Predicate { $0.sessionID == id },
            sortBy: [SortDescriptor(\.date)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    // MARK: - Ticks

    /// Which days each supplement was ticked on, for the weekly quota arithmetic.
    static func supplementTickDays(in context: ModelContext) -> [String: Set<String>] {
        let ticks = (try? context.fetch(FetchDescriptor<SupplementTick>())) ?? []
        return ticks.reduce(into: [:]) { out, tick in
            out[tick.supplementID, default: []].insert(tick.dayKey)
        }
    }

    /// Everything already done today, keyed the way `DayPlanner.PlannedEvent.refs` names it:
    /// supplement ids, meal ids, and the titles of finished sessions.
    ///
    /// Used to clear notifications that have already been delivered — a banner asking for
    /// something you've ticked is worse than no banner.
    static func completedRefs(on date: Date, in context: ModelContext) -> Set<String> {
        let day = PlanDates.isoDay.string(from: date)
        var out: Set<String> = []

        let supplements = FetchDescriptor<SupplementTick>(predicate: #Predicate { $0.dayKey == day })
        for tick in (try? context.fetch(supplements)) ?? [] { out.insert(tick.supplementID) }

        let meals = FetchDescriptor<MealTick>(predicate: #Predicate { $0.dayKey == day })
        for tick in (try? context.fetch(meals)) ?? [] { out.insert(tick.mealID) }

        let dayStart = Calendar.current.startOfDay(for: date)
        let dayEnd = dayStart.addingTimeInterval(86_400)
        let sessions = FetchDescriptor<SessionLog>(
            predicate: #Predicate { $0.date >= dayStart && $0.date < dayEnd && $0.done }
        )
        for log in (try? context.fetch(sessions)) ?? [] { out.insert(log.slotTitle) }

        return out
    }

    /// When each supplement was ticked on a given day, for spacing rules that should
    /// measure from what actually happened rather than from the plan.
    static func supplementTickTimes(on date: Date, in context: ModelContext) -> [String: Date] {
        let day = PlanDates.isoDay.string(from: date)
        let descriptor = FetchDescriptor<SupplementTick>(predicate: #Predicate { $0.dayKey == day })
        let ticks = (try? context.fetch(descriptor)) ?? []
        return ticks.reduce(into: [:]) { out, tick in
            out[tick.supplementID] = max(out[tick.supplementID] ?? tick.date, tick.date)
        }
    }

    static func isTicked(supplement id: String, on date: Date, in context: ModelContext) -> Bool {
        let day = PlanDates.isoDay.string(from: date)
        let descriptor = FetchDescriptor<SupplementTick>(
            predicate: #Predicate { $0.supplementID == id && $0.dayKey == day }
        )
        return ((try? context.fetch(descriptor)) ?? []).isEmpty == false
    }

    static func toggle(supplement id: String, on date: Date, in context: ModelContext) {
        let day = PlanDates.isoDay.string(from: date)
        let descriptor = FetchDescriptor<SupplementTick>(
            predicate: #Predicate { $0.supplementID == id && $0.dayKey == day }
        )
        let existing = (try? context.fetch(descriptor)) ?? []
        if existing.isEmpty {
            context.insert(SupplementTick(supplementID: id, date: stamp(on: date)))
        } else {
            existing.forEach(context.delete)
        }
        try? context.save()
    }

    static func isTicked(meal id: String, on date: Date, in context: ModelContext) -> Bool {
        let day = PlanDates.isoDay.string(from: date)
        let descriptor = FetchDescriptor<MealTick>(predicate: #Predicate { $0.mealID == id && $0.dayKey == day })
        return ((try? context.fetch(descriptor)) ?? []).isEmpty == false
    }

    static func toggle(meal id: String, on date: Date, in context: ModelContext) {
        let day = PlanDates.isoDay.string(from: date)
        let descriptor = FetchDescriptor<MealTick>(predicate: #Predicate { $0.mealID == id && $0.dayKey == day })
        let existing = (try? context.fetch(descriptor)) ?? []
        if existing.isEmpty {
            context.insert(MealTick(mealID: id, date: stamp(on: date)))
        } else {
            existing.forEach(context.delete)
        }
        try? context.save()
    }

    // MARK: - Meal logs

    /// Everything eaten on one day, oldest first.
    static func mealLogs(on date: Date, in context: ModelContext) -> [MealLog] {
        let day = PlanDates.isoDay.string(from: date)
        let descriptor = FetchDescriptor<MealLog>(
            predicate: #Predicate { $0.dayKey == day },
            sortBy: [SortDescriptor(\.date)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    /// What has been eaten today, counting both ways of recording it.
    ///
    /// There are two, and any screen that reads one and not the other is lying. `MealTick`
    /// means the planned meal happened and is still the one-tap common case; `MealLog` is
    /// what was actually eaten, with numbers. A slot that was logged counts for what was
    /// logged and its tick is ignored, because ticking and then photographing the same meal
    /// is the normal order and would otherwise count twice — except for `MealLog.adhocSlot`,
    /// which names no planned meal and so never suppresses one: a street snack filed as
    /// ad-hoc always adds on top of whatever was ticked.
    ///
    /// This exists as one function rather than as the same filter written on two screens —
    /// the coach reporting a different total than the panel above it is what happens when
    /// there are two.
    ///
    /// Takes the rows rather than fetching them, like the other array-taking helpers, so a
    /// view under `@Query` redraws when they change.
    static func dayNutrients(
        logs: [MealLog],
        ticks: [MealTick],
        planned: [Meal],
        supplements: [Supplement] = [],
        supplementTicks: [SupplementTick] = [],
        on date: Date
    ) -> Intake {
        let day = PlanDates.isoDay.string(from: date)
        let logged = logs.filter { $0.dayKey == day }
        // A logged row suppresses a tick whose slot it shares. `MealLog.adhocSlot` is never
        // a planned meal's slot, so this can never suppress a planned tick on an ad-hoc
        // row's account — the invariant `AdhocMealTests` pins directly.
        let loggedSlots = Set(logged.map(\.slot))
        let tickedIDs = Set(ticks.filter { $0.dayKey == day }.map(\.mealID))
        let ticked = planned.filter { tickedIDs.contains($0.id) && !loggedSlots.contains($0.slot) }

        let food = (logged.map(\.nutrients) + ticked.map(\.nutrients))
            .reduce(Nutrients.zero, +)

        // Pills are most of the day's vitamin D and magnesium. A micronutrient total that
        // counts only food isn't a total, and the ceilings exist precisely because several
        // products stack the same mineral.
        let takenIDs = Set(supplementTicks.filter { $0.dayKey == day }.map(\.supplementID))
        let fromSupplements = supplements
            .filter { takenIDs.contains($0.id) }
            .map(\.nutrients)
            .reduce(Nutrients.zero, +)

        return Intake(
            food: food,
            fromSupplements: fromSupplements,
            loggedCount: logged.count,
            tickedCount: ticked.count,
            adhocCount: logged.filter { $0.slot == MealLog.adhocSlot }.count
        )
    }

    /// A day's intake, and where it came from.
    ///
    /// Food and supplements are kept apart rather than summed on the spot, because the two
    /// answer different questions: a macro total is about what was eaten, while a
    /// micronutrient ceiling is mostly about what was swallowed from a bottle.
    struct Intake: Equatable {
        var food: Nutrients = .zero
        var fromSupplements: Nutrients = .zero
        /// How the total was arrived at, for a screen that wants to say so.
        var loggedCount = 0
        var tickedCount = 0
        /// Rows that were eaten on top of the plan rather than instead of part of it. What
        /// lets a screen say "plus two extras" instead of presenting a total it can't
        /// explain.
        var adhocCount = 0

        /// Everything, for comparing against a daily target.
        var total: Nutrients { food + fromSupplements }

    }

    /// Earlier meals worth showing the model as examples of this person's own portions.
    ///
    /// Corrected rows come first and unedited ones fill in behind: a number the user fixed
    /// by hand is evidence, and a number the model produced and nobody looked at is just
    /// the model's opinion repeated back to it.
    static func priorMeals(
        slot: String, limit: Int = 4, before date: Date, in context: ModelContext
    ) -> [MealLog] {
        let descriptor = FetchDescriptor<MealLog>(
            predicate: #Predicate { $0.slot == slot && $0.date < date },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        let rows = (try? context.fetch(descriptor)) ?? []
        let corrected = rows.filter(\.edited)
        return Array((corrected + rows.filter { !$0.edited }).prefix(limit))
    }

    /// Earlier meals that read like the one being written down now, best first.
    ///
    /// The other half of `priorMeals`, and deliberately not folded into it: that one asks
    /// "how does this person portion a dinner", which is a question about the slot, and this
    /// one asks "have they eaten *this* before", which is a question about the food. A dal
    /// logged at lunch answers the second and not the first.
    ///
    /// Takes the rows rather than the context because the repeat list is drawn in a view
    /// body, where a fetch would run on every render — the screen already holds every meal
    /// in a `@Query`, and one person's log is a few hundred rows to rank in memory.
    ///
    /// Empty when the note has no words in it — see `MealSimilarity.rank`.
    static func similarMeals(
        to note: String, slot: String, among logs: [MealLog], limit: Int = 3, before date: Date
    ) -> [MealLog] {
        let byID = Dictionary(logs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ranked = MealSimilarity.rank(
            query: note,
            slot: slot,
            in: repeatCandidates(from: logs, before: date),
            limit: limit
        )
        return ranked.compactMap { byID[$0.id] }
    }

    /// The rows a repeat could be drawn from, as the plain values the ranking takes.
    ///
    /// Split out because building one of these decodes `estimateJSON` per row, and the
    /// screen re-ranks on every keystroke: the ranking is cheap to repeat and this is not.
    /// A view builds the list once when its `@Query` changes and re-ranks against it.
    static func repeatCandidates(from logs: [MealLog], before date: Date) -> [MealSimilarity.Candidate] {
        logs.filter { $0.date < date }.map {
            MealSimilarity.Candidate(
                id: $0.id, slot: $0.slot, text: $0.searchText, edited: $0.edited, date: $0.date
            )
        }
    }

    /// Delete every meal photo an earlier build left on disk, and flag the rows that named
    /// one — so a missing file reads as expected rather than as a store that lost something.
    ///
    /// Nothing writes photos any more: they live in memory for the length of one estimate
    /// and the model's `described` sentence is what survives. This runs on launch purely to
    /// clear up after the build that did keep them.
    static func purgeMealPhotos(in context: ModelContext) {
        guard MealPhoto.purgeLegacyFiles() else { return }
        let descriptor = FetchDescriptor<MealLog>(predicate: #Predicate { !$0.photoDeleted })
        for log in (try? context.fetch(descriptor)) ?? [] where !log.photoFilename.isEmpty {
            log.photoDeleted = true
        }
        try? context.save()
    }

    // MARK: - Coach thread

    static func chatThread(in context: ModelContext) -> [ChatMessage] {
        let descriptor = FetchDescriptor<ChatMessage>(sortBy: [SortDescriptor(\.date)])
        return (try? context.fetch(descriptor)) ?? []
    }

    static func clearChat(in context: ModelContext) {
        chatThread(in: context).forEach(context.delete)
        try? context.save()
    }

    // MARK: - Sleep

    /// The night that ends on `date`, created empty the first time it's touched.
    static func sleepLog(on date: Date, in context: ModelContext) -> SleepLog {
        let day = PlanDates.isoDay.string(from: date)
        let descriptor = FetchDescriptor<SleepLog>(predicate: #Predicate { $0.dayKey == day })
        if let existing = try? context.fetch(descriptor).first { return existing }
        let created = SleepLog(dayKey: day)
        context.insert(created)
        try? context.save()
        return created
    }

    /// Stamp a wake time. The row is keyed by the day you wake on, so this is today's.
    static func markWake(at date: Date, in context: ModelContext) {
        let log = sleepLog(on: date, in: context)
        log.wakeAt = date
        try? context.save()
    }

    /// Stamp a bedtime against the row for the morning it ends on — tomorrow's for a 22:30
    /// bedtime, but *today's* for a 00:30 one. `PlanDates.sleepWakeDay` owns that rule;
    /// adding a day unconditionally would file a post-midnight bedtime a night late and
    /// report a 30-hour sleep.
    static func markSleep(at date: Date, in context: ModelContext) {
        let log = sleepLog(on: PlanDates.sleepWakeDay(for: date), in: context)
        log.sleepAt = date
        try? context.save()
    }

    /// If today has no wake stamp yet, a tick of a wake-anchored event is itself evidence
    /// of when the day started — stamp it, the way an explicit tap would. Callers pass the
    /// tick's own time, not a back-calculation from the event's offset: ticking breakfast
    /// (wake+45) at 08:00 stamps 08:00, even though the real wake was closer to 07:15. That
    /// costs some accuracy on the events it reshuffles, but it's the literal behaviour that
    /// was chosen over guessing backwards from an offset.
    ///
    /// Gated to before 11:00: `breakfast` allows up to `latest: "10:30"` and
    /// `morning_supps` up to `latest: "10:35"`, so the whole wake-anchored morning block is
    /// over by then, and a tick past it says nothing about when the day started. The
    /// cutoff isn't tidiness — `SleepLog.hours` is `wakeAt.timeIntervalSince(sleepAt)`, so a
    /// wake-anchored item ticked at 20:00 would stamp a 20:00 "wake" and report tonight's
    /// row as a 21-hour night.
    ///
    /// Never overwrites an existing stamp, explicit or already implied — there is no field
    /// to tell the two apart, and the rule is that only the first tick (or tap) of the
    /// morning counts.
    @discardableResult
    static func implyWake(at date: Date, in context: ModelContext) -> Bool {
        guard wakeTime(on: date, in: context) == nil else { return false }
        guard Calendar.current.component(.hour, from: date) < 11 else { return false }
        markWake(at: date, in: context)
        return true
    }

    /// Take a wake time from the phone's health store, if today has room for one.
    ///
    /// A fill, never a correction — `SleepImport` owns every reason to refuse, and the one
    /// that matters is that a stamp already on the row is the person's own account of their
    /// morning. Returns whether anything was written, so a caller can decide whether the
    /// day needs rebuilding around a new anchor.
    @discardableResult
    static func fillWake(fromHealth wake: Date?, now: Date = .now, in context: ModelContext) -> Bool {
        // Read before writing. `sleepLog(on:)` creates the row it can't find, and "the store
        // has nothing yet" is the *normal* answer here — a ring writes when it syncs, not
        // when you get up — so touching it first would insert an empty night on every
        // foreground of an unstamped morning, and the log export carries every row there is.
        guard wake != nil else { return false }
        let day = PlanDates.isoDay.string(from: now)
        let descriptor = FetchDescriptor<SleepLog>(predicate: #Predicate { $0.dayKey == day })
        let existing = (try? context.fetch(descriptor))?.first
        guard let stamp = SleepImport.wakeToFill(
            recorded: existing?.wakeAt, sleepAt: existing?.sleepAt, fromHealth: wake, now: now
        ) else { return false }
        sleepLog(on: now, in: context).wakeAt = stamp
        try? context.save()
        return true
    }

    /// Today's wake stamp, or nil while the morning tap hasn't happened yet.
    static func wakeTime(on date: Date, in context: ModelContext) -> Date? {
        let day = PlanDates.isoDay.string(from: date)
        let descriptor = FetchDescriptor<SleepLog>(predicate: #Predicate { $0.dayKey == day })
        return (try? context.fetch(descriptor))?.first?.wakeAt
    }

    // MARK: - Retiming

    /// Whether `time` is a legitimate correction for something that already happened.
    ///
    /// Two rules, both load-bearing. It cannot be in the future, because a ticked box is a
    /// claim of fact and `SleepLog.hours` and the coach both read these times as one. And it
    /// cannot leave its own day: `dayKey` decides which screen a row appears on, so a
    /// cross-midnight correction would make the row vanish from the day being looked at.
    static func isCorrectable(_ time: Date, from original: Date, now: Date = .now) -> Bool {
        guard time <= now else { return false }
        return Calendar.current.isDate(time, inSameDayAs: original)
    }

    /// Correct when a supplement was taken. `dayKey` is reassigned, not left stale.
    static func retime(
        supplementTick tick: SupplementTick, to time: Date, now: Date = .now,
        in context: ModelContext
    ) -> Bool {
        guard isCorrectable(time, from: tick.date, now: now) else { return false }
        tick.date = time
        tick.dayKey = PlanDates.isoDay.string(from: time)
        try? context.save()
        return true
    }

    static func retime(
        mealTick tick: MealTick, to time: Date, now: Date = .now, in context: ModelContext
    ) -> Bool {
        guard isCorrectable(time, from: tick.date, now: now) else { return false }
        tick.date = time
        tick.dayKey = PlanDates.isoDay.string(from: time)
        try? context.save()
        return true
    }

    /// Correct when a meal was actually eaten. `dayKey` is `yyyy-MM-dd` like the ticks'
    /// (not `PlanDates.dayKey`, which is `SessionLog`'s weekday name), so the same
    /// formatter reassigns it.
    static func retime(
        mealLog log: MealLog, to time: Date, now: Date = .now, in context: ModelContext
    ) -> Bool {
        guard isCorrectable(time, from: log.date, now: now) else { return false }
        log.date = time
        log.dayKey = PlanDates.isoDay.string(from: time)
        try? context.save()
        return true
    }

    /// Correct a planned meal's time, preferring a logged slot over its own tick.
    ///
    /// `dayNutrients` already reads a day this way — a logged slot beats its own tick,
    /// because ticking a meal and then photographing it is the normal order — and a
    /// correction follows the same rule rather than a different one: fix the record that
    /// actually describes what happened.
    static func retime(
        meal slot: String, mealID: String, to time: Date, now: Date = .now,
        logs: [MealLog], ticks: [MealTick], on dayKey: String, in context: ModelContext
    ) -> Bool {
        if let log = logs.first(where: { $0.dayKey == dayKey && $0.slot == slot }) {
            return retime(mealLog: log, to: time, now: now, in: context)
        }
        guard let tick = ticks.first(where: { $0.mealID == mealID && $0.dayKey == dayKey }) else {
            return false
        }
        return retime(mealTick: tick, to: time, now: now, in: context)
    }

    /// A session carries `dayKey` as the weekday name rather than a date, so it is
    /// reassigned through `PlanDates.dayKey` instead.
    static func retime(
        session log: SessionLog, to time: Date, now: Date = .now, in context: ModelContext
    ) -> Bool {
        guard isCorrectable(time, from: log.date, now: now) else { return false }
        log.date = time
        log.dayKey = PlanDates.dayKey(time)
        try? context.save()
        return true
    }

    // MARK: - One-day plan overrides

    /// Move a planned event for one day. Nothing is marked done.
    static func setOverride(
        dayKey: String, eventID: String, at time: Date, in context: ModelContext
    ) {
        let key = DayShapeOverride.key(dayKey: dayKey, eventID: eventID)
        let existing = (try? context.fetch(
            FetchDescriptor<DayShapeOverride>(predicate: #Predicate { $0.key == key })
        ))?.first
        if let existing {
            existing.at = time
        } else {
            context.insert(DayShapeOverride(dayKey: dayKey, eventID: eventID, at: time))
        }
        try? context.save()
    }

    static func clearOverride(dayKey: String, eventID: String, in context: ModelContext) {
        let key = DayShapeOverride.key(dayKey: dayKey, eventID: eventID)
        for row in (try? context.fetch(
            FetchDescriptor<DayShapeOverride>(predicate: #Predicate { $0.key == key })
        )) ?? [] {
            context.delete(row)
        }
        try? context.save()
    }

    /// One day's overrides, in the shape `DayPlanner` takes them.
    static func overrides(on date: Date, in context: ModelContext) -> [String: Date] {
        let day = PlanDates.isoDay.string(from: date)
        let rows = (try? context.fetch(
            FetchDescriptor<DayShapeOverride>(predicate: #Predicate { $0.dayKey == day })
        )) ?? []
        // `key` is unique per dayKey|eventID, so this dedup is defensive rather than load-
        // bearing — `max` just makes the fallback deterministic instead of order-dependent.
        return Dictionary(rows.map { ($0.eventID, $0.at) }, uniquingKeysWith: { max($0, $1) })
    }

    // MARK: - Reminder preferences

    static func preferences(in context: ModelContext) -> [String: ReminderPreference] {
        let rows = (try? context.fetch(FetchDescriptor<ReminderPreference>())) ?? []
        return Dictionary(uniqueKeysWithValues: rows.map { ($0.key, $0) })
    }

    /// Create any missing preference rows, so Settings lists exactly the switches that the
    /// scheduler actually consults.
    ///
    /// The per-event rows come from `day.yaml` rather than a hard-coded list: the scheduler
    /// keys its requests by event id, so seeding a parallel set of slot-named keys would
    /// show the user toggles that silence nothing.
    static func seedPreferences(_ shape: DayShape? = nil, in context: ModelContext) {
        var wanted = ReminderPreference.defaults
        for event in shape?.events ?? [] {
            guard let key = ReminderPreference.key(for: event) else { continue }
            wanted[key] = (0, 0)        // placed by the planner; the clock is unused
        }

        let existing = preferences(in: context)
        for (key, time) in wanted where existing[key] == nil {
            context.insert(ReminderPreference(key: key, hour: time.0, minute: time.1))
        }
        // Drop rows for events that no longer exist, so Settings can't show a dead switch.
        for (key, row) in existing where wanted[key] == nil {
            context.delete(row)
        }
        try? context.save()
    }

    // MARK: - Custom and pinned exercises

    static func customExercises(in context: ModelContext) -> [CustomExercise] {
        (try? context.fetch(FetchDescriptor<CustomExercise>())) ?? []
    }

    /// Creates a custom exercise, or returns the existing row if this name was typed before —
    /// `CustomExercise.slug` is what makes re-typing the same name resolve to the same id.
    static func addCustomExercise(name: String, muscles: [String], in context: ModelContext) -> CustomExercise {
        let id = CustomExercise.slug(for: name)
        if let existing = try? context.fetch(
            FetchDescriptor<CustomExercise>(predicate: #Predicate { $0.id == id })
        ).first {
            return existing
        }
        let created = CustomExercise(id: id, name: name, muscles: muscles)
        context.insert(created)
        try? context.save()
        return created
    }

    static func pinnedExercises(in context: ModelContext) -> [PinnedExercise] {
        (try? context.fetch(FetchDescriptor<PinnedExercise>())) ?? []
    }

    static func pin(exerciseID: String, exerciseName: String, toSlot slotTitle: String, in context: ModelContext) {
        let key = PinnedExercise.key(slotTitle: slotTitle, exerciseID: exerciseID)
        guard (try? context.fetch(
            FetchDescriptor<PinnedExercise>(predicate: #Predicate { $0.key == key })
        ).first) == nil else { return }
        context.insert(PinnedExercise(slotTitle: slotTitle, exerciseID: exerciseID, exerciseName: exerciseName))
        try? context.save()
    }

    static func unpin(exerciseID: String, fromSlot slotTitle: String, in context: ModelContext) {
        let key = PinnedExercise.key(slotTitle: slotTitle, exerciseID: exerciseID)
        let rows = (try? context.fetch(
            FetchDescriptor<PinnedExercise>(predicate: #Predicate { $0.key == key })
        )) ?? []
        rows.forEach(context.delete)
        try? context.save()
    }
}
