import SwiftData
import SwiftUI

/// The gym screen. Read at arm's length, operated with a thumb: no keyboard, big steppers,
/// last session's numbers sitting right above today's so the target is obvious.
///
/// Driven by a date rather than fixed to today, so the same screen serves three jobs: the
/// Workout tab, reviewing what was actually lifted last Friday, and back-filling a session
/// logged the morning after. Writes land on `date`, which is what keeps a late entry honest.
struct WorkoutView: View {
    var date: Date = Date()

    @EnvironmentObject private var plan: PlanStore
    @Environment(\.modelContext) private var context
    @StateObject private var timer = RestTimer()

    /// Drives both the engine and the redraw. The sets query is what makes a logged set
    /// update the subtitle — previously a hand-bumped revision counter did that.
    @Query private var sessionLogs: [SessionLog]
    @Query private var setLogs: [SetLog]
    @Query private var customExercises: [CustomExercise]
    @Query private var pinnedExercises: [PinnedExercise]
    @Query private var progressStates: [ExerciseProgressState]
    @Query private var painLogs: [PainLog]

    @State private var sessionNote = ""
    @State private var addingExercise = false

    /// Ladder anchors this session logged short of target, still to be asked about. Popped
    /// one at a time, because two prompts at once is a form, not a question.
    @State private var pendingPainChecks: [String] = []
    /// Answers given in *this* pass, carried into the verdict rather than re-read.
    ///
    /// The rows were written moments ago and `@Query` has not necessarily delivered them yet,
    /// so judging on what the query returns can mean judging on pain that isn't there.
    @State private var answeredPain: [PainLog] = []
    /// The rung changes being offered. Empty until every pain question has been answered.
    @State private var pendingVerdicts: [ExerciseProgression.Verdict] = []

    /// Showing the "did this already" day picker. Which day matters: a 72-hour glute
    /// window read a day late now mis-steers the *next* session as well as the body map.
    @State private var markingDone = false
    /// Adding a session on top of the plan. Today owns the *replacing* case — swapping out a
    /// planned slot is a decision about the day, and it stays on the timeline row that names
    /// the slot. This screen only ever adds.
    @State private var swapping: SwapTarget?
    /// Picking another of the week's sessions for today. See `SessionChoice`.
    @State private var switching = false
    /// Read so a switch re-renders this screen; `SessionResolver` reads the same key.
    @AppStorage(SessionChoice.key) private var sessionChoice = ""

    /// Gym or home, overriding the phase. See `TrainingLocation` for why this is
    /// `@AppStorage` and not a `@Model`.
    @AppStorage(TrainingLocation.storageKey) private var location: TrainingLocation = .auto

    /// Today's time box. See `TimeBoxPreference` for why this is two keys and not a model.
    @AppStorage(TimeBoxPreference.minutesKey) private var timeBoxMinutes = 0
    @AppStorage(TimeBoxPreference.dateKey) private var timeBoxDay = ""

    var body: some View {
        // A keyboard's own toolbar (the Done button in dismissKeyboardToolbar) only attaches
        // when a NavigationStack is present — without one, iOS silently drops it.
        NavigationStack {
            ZStack(alignment: .bottom) {
                content
                if timer.isRunning {
                    RestTimerBar(timer: timer)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(Theme.settle, value: timer.isRunning)
            .toolbar(.hidden, for: .navigationBar)
            .dismissKeyboardToolbar()
            .sheet(isPresented: $addingExercise) {
                AddExerciseSheet(
                    session: log,
                    slotTitle: session.slot?.title ?? "Unscheduled session",
                    catalog: plan.plan.exercises,
                    bodyGroups: plan.plan.body.groups,
                    groups: plan.plan.groups,
                    signals: signals
                )
                .presentationBackground(Theme.canvas)
            }
            .sheet(item: $swapping) { target in
                SwapSheet(replacing: target.slot, date: date)
                    .presentationBackground(Theme.canvas)
            }
            .sheet(isPresented: $switching) {
                SessionSwitchSheet(
                    date: date,
                    current: session.slot?.title,
                    completed: SessionResolver.completedRotationTitles(
                        on: date, plan: plan, logs: sessionLogs
                    )
                )
                .presentationBackground(Theme.canvas)
            }
            .confirmationDialog(
                "When did you do it?", isPresented: $markingDone, titleVisibility: .visible
            ) {
                Button("Today") { markAlreadyDone(on: date) }
                Button("Yesterday") {
                    markAlreadyDone(
                        on: Calendar.current.date(byAdding: .day, value: -1, to: date) ?? date
                    )
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Logs the session with no sets. The body map and the next session both read the day it happened.")
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        let session = self.session
        let extras = SessionResolver.extraExercises(
            slotTitle: session.slot?.title ?? "Unscheduled session",
            sessionID: log.id,
            planned: session.exercises,
            exercises: plan.catalog,
            customExercises: customExercises,
            pins: pinnedExercises,
            setLogs: setLogs
        )
        let displayed = session.exercises + extras

        if displayed.isEmpty {
            Screen(title: "Workout", subtitle: session.slot?.title ?? "Nothing scheduled") {
                sessionBlock(session)
                Panel {
                    VStack(alignment: .leading, spacing: Theme.Space.sm) {
                        Text("No sets to log").labelStyleSmallCaps()
                        Text(session.slot.map(emptyMessage) ?? "Rest day. Walk, stretch, sleep.")
                            .font(Theme.text(.body))
                            .foregroundStyle(Theme.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                // A rest day still has a morning block — that's the whole reason it's a day
                // event rather than a slot, so this screen has to show it here too.
                morningRoutines
                addExerciseButton
            }
        } else {
            let recovery = SessionResolver.recoveryDebt(
                on: date, plan: plan, logs: sessionLogs, sets: setLogs, customExercises: customExercises
            )
            Screen(title: session.slot?.title ?? "Workout", subtitle: subtitle(session, displayed: displayed)) {
                sessionBlock(session)

                // Two lines, not one, because they mean different things. The rotation's
                // reason is about deficit and earns the oxide accent; the fit note is a fact
                // about the calendar and must never wear it.
                if !session.fitNote.isEmpty {
                    Text(session.fitNote)
                        .font(Theme.text(.detail))
                        .foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !session.reason.isEmpty {
                    Text(session.reason)
                        .font(Theme.text(.detail))
                        .foregroundStyle(session.isSwap ? Theme.accentText : Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                LocationSwitch(
                    selection: $location,
                    phaseGymOpen: plan.phase(on: date).gymOpen
                )

                morningRoutines

                PrepBlock(
                    title: "Warm-up",
                    exercises: drills(session.slot?.warmupIds),
                    gymOpen: location.gymOpen(phase: plan.phase(on: date).gymOpen)
                )

                ForEach(Array(displayed.enumerated()), id: \.element.id) { index, exercise in
                    ExerciseBlock(
                        index: index + 1,
                        exercise: exercise,
                        log: log,
                        gymOpen: location.gymOpen(phase: plan.phase(on: date).gymOpen),
                        timer: timer,
                        recovery: recovery,
                        advisories: ExerciseAdvisory.reasons(for: exercise, signals: signals)
                    )
                }

                addExerciseButton

                PrepBlock(
                    title: "Cool-down",
                    exercises: drills(session.slot?.cooldownIds),
                    gymOpen: location.gymOpen(phase: plan.phase(on: date).gymOpen)
                )

                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    RuledHeader(title: "Session notes")
                    TextField("What felt off, what to change", text: $sessionNote, axis: .vertical)
                        .font(Theme.text(.body))
                        .lineLimit(3...8)
                        .padding(Theme.Space.md)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surface)
                        )
                        .onAppear { sessionNote = log.note }
                        .onChange(of: sessionNote) { _, new in
                            log.note = new
                            try? context.save()
                        }
                }

                if log.done {
                    HStack(spacing: Theme.Space.sm) {
                        Image(systemName: "checkmark").font(Theme.text(.caption, weight: .bold))
                        Text("Session logged").font(Theme.text(.body, weight: .semibold))
                    }
                    .foregroundStyle(Theme.done)
                    .frame(maxWidth: .infinity)
                } else {
                    InstrumentButton(title: "Finish session", systemImage: "checkmark") {
                        log.done = true
                        try? context.save()
                        beginProgressionReview()
                    }
                }

                // Ask first, then propose. A session short of its rep target might be a bad
                // day or might be the shoulder, and those want opposite responses — judging
                // before asking would step the user back for a bad day.
                if let asking = pendingPainChecks.first, let exercise = plan.exercise(asking) {
                    PainPromptCard(exercise: exercise) { severity in
                        answer(severity, for: asking)
                    }
                } else if let verdict = pendingVerdicts.first,
                          let anchor = plan.plan.exercisesByID[verdict.exerciseID] {
                    ProgressionPromptCard(
                        exercise: anchor,
                        nextRung: nextRung(for: verdict, anchor: anchor),
                        verdict: verdict,
                        onAccept: { apply(verdict, anchor: anchor) },
                        onDismiss: { pendingVerdicts.removeFirst() }
                    )
                }

                if timer.isRunning { Color.clear.frame(height: 56) }
            }
        }
    }

    // MARK: - The strength block

    /// What kind of session this is, and the two ways to record one without logging sets.
    ///
    /// This sat on Today until FT-002. Today is the day's timeline — sleep, food, body — and
    /// launching or recording a workout is this screen's job. Deliberately *not* a copy of
    /// the Today card: the session's title, its rotation note and its movements are all
    /// already on this screen, so repeating them here would print each of them twice, and
    /// "Start workout" has nowhere left to go once you are standing on the workout.
    @ViewBuilder
    private func sessionBlock(_ session: AdaptiveEngine.Session) -> some View {
        if let slot = session.slot {
            Panel {
                VStack(alignment: .leading, spacing: Theme.Space.md) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(kindLabel(slot)).labelStyleSmallCaps()
                        Spacer()
                        Text(slot.timeOfDay.uppercased())
                            .font(Theme.figure(11, weight: .semibold))
                            .foregroundStyle(Theme.inkFaint)
                    }

                    TimeBoxSwitch(minutes: $timeBoxMinutes, day: $timeBoxDay, date: date)

                    if log.done {
                        HStack(spacing: Theme.Space.sm) {
                            Image(systemName: "checkmark").font(Theme.text(.caption, weight: .bold))
                            Text("Logged").font(Theme.text(.callout, weight: .semibold))
                        }
                        .foregroundStyle(Theme.done)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    } else if session.exercises.isEmpty {
                        // A class or a booked slot logs no sets, so it never reaches the
                        // "Finish session" button at the foot of the list. This is its finish.
                        InstrumentButton(title: "Mark done", systemImage: "checkmark") {
                            log.done = true
                            try? context.save()
                        }
                    } else {
                        // Work that happened and never got marked leaves the rotation a
                        // session behind reality, and every day after it offers the same
                        // thing. This is how you tell it, without inventing sets you don't
                        // remember.
                        InstrumentButton(
                            title: "Did this already",
                            systemImage: "clock.arrow.circlepath",
                            filled: false
                        ) {
                            markingDone = true
                        }
                    }

                    // Not once the session is logged: switching then would move the sets
                    // already recorded under one title onto a screen showing another.
                    if !log.done {
                        InstrumentButton(
                            title: "Switch session",
                            systemImage: "arrow.left.arrow.right",
                            filled: false
                        ) {
                            switching = true
                        }
                    }

                    InstrumentButton(title: "Log another session", systemImage: "plus", filled: false) {
                        swapping = .bonus
                    }
                }
            }
        }
    }

    private func kindLabel(_ slot: Slot) -> String {
        switch slot.kind {
        case "strength": return "Strength"
        case "class": return "Class"
        case "cardio": return "Cardio"
        case "mobility": return "Mobility"
        default: return "Today"
        }
    }

    /// Record a session that happened but was never marked, on the day it happened.
    ///
    /// Writes the row the same way a class or a ticked mobility slot is written: done, with
    /// the session's own kind and muscles, and no sets. `SessionResolver.loadHistory` falls
    /// back to the stored muscle list for exactly these rows, so the body map warms and the
    /// rotation moves on. Sets aren't invented — half-remembered weights would poison the
    /// progression targets, which read the same history.
    ///
    /// Sets `done` rather than toggling it: this button is reachable twice, and a toggle
    /// would quietly undo the first press.
    private func markAlreadyDone(on day: Date) {
        let session = self.session
        guard let slot = session.slot else { return }
        guard let row = LogStore.session(
            for: day,
            title: slot.title,
            kind: session.logKind,
            muscles: session.logMuscles,
            reason: "Marked done after the fact — no sets recorded.",
            wasSwapped: false,
            in: context
        ) else { return }
        row.done = true
        try? context.save()
    }

    // MARK: - Ladder progression

    /// How far back a progression decision looks.
    ///
    /// Deliberately much longer than the window the rest of this screen uses: "three sessions
    /// at target" on a movement trained twice a week is two to three weeks of history, and a
    /// shorter window would never accumulate enough to advance anything.
    /// `ExerciseProgressState.since` is what actually bounds it once a rung has changed.
    private static let progressionLookbackDays = 56

    /// Finishing a session asks about whatever fell short, then offers a rung change. Both
    /// are questions; nothing moves without a tap.
    private func beginProgressionReview() {
        answeredPain = []
        pendingVerdicts = []
        pendingPainChecks = ExerciseProgression.needsPainCheck(
            sessionID: log.id,
            // The raw catalog, not the resolved one: a verdict is keyed by the anchor, and
            // `plan.catalog` serves the *rung's* content under the anchor's key.
            exercises: plan.plan.exercisesByID,
            patterns: plan.plan.progressionPatternsByID,
            sets: setLogs
        )
        if pendingPainChecks.isEmpty { judge() }
    }

    private func answer(_ severity: String, for exerciseID: String) {
        let entry = PainLog(exerciseID: exerciseID, date: date, severity: severity)
        context.insert(entry)
        try? context.save()
        answeredPain.append(entry)
        pendingPainChecks.removeFirst()
        if pendingPainChecks.isEmpty { judge() }
    }

    private func judge() {
        let since = Calendar.current.date(
            byAdding: .day, value: -Self.progressionLookbackDays, to: date
        ) ?? date
        pendingVerdicts = ExerciseProgression.verdicts(
            sessionID: log.id,
            exercises: plan.plan.exercisesByID,
            patterns: plan.plan.progressionPatternsByID,
            states: progressStates,
            sets: setLogs.filter { $0.date >= since },
            // The answers just given plus what the query already had, deduplicated by
            // identity — the fresh rows may not have arrived through `@Query` yet.
            pain: painLogs.filter { stored in
                stored.date >= since && !answeredPain.contains { $0 === stored }
            } + answeredPain
        )
    }

    private func nextRung(for verdict: ExerciseProgression.Verdict, anchor: Exercise) -> Exercise? {
        let current = ExerciseProgression.currentRung(
            anchor, state: progressStates.first { $0.exerciseID == anchor.id }
        )
        let target = ExerciseProgression.rung(after: verdict, from: current, on: anchor)
        guard anchor.ladder.indices.contains(target) else { return nil }
        return plan.plan.exercisesByID[anchor.ladder[target]]
    }

    /// Write the accepted rung. `since` moves with it, which is what resets the history
    /// window — three sessions that earned this rung must not immediately earn the next.
    private func apply(_ verdict: ExerciseProgression.Verdict, anchor: Exercise) {
        let existing = progressStates.first { $0.exerciseID == anchor.id }
        let current = ExerciseProgression.currentRung(anchor, state: existing)
        let target = ExerciseProgression.rung(after: verdict, from: current, on: anchor)
        if let existing {
            existing.rung = target
            existing.since = date
        } else {
            context.insert(
                ExerciseProgressState(exerciseID: anchor.id, rung: target, since: date)
            )
        }
        try? context.save()
        pendingVerdicts.removeFirst()
    }

    private var timeBox: Int? {
        TimeBoxPreference.active(minutes: timeBoxMinutes, storedDay: timeBoxDay, today: date)
    }

    private var session: AdaptiveEngine.Session {
        SessionResolver.session(
            on: date, plan: plan, logs: sessionLogs, sets: setLogs,
            pain: painLogs, states: progressStates,
            customExercises: customExercises,
            minutes: timeBox
        )
    }

    /// The day's advisory signals, gathered once for every row on this screen rather than
    /// per exercise.
    private var signals: ExerciseAdvisory.DaySignals {
        SessionResolver.daySignals(
            on: date, plan: plan, logs: sessionLogs, sets: setLogs,
            pain: painLogs, states: progressStates,
            customExercises: customExercises
        )
    }

    private func subtitle(_ session: AdaptiveEngine.Session, displayed: [Exercise]) -> String {
        let id = log.id
        let sets = setLogs.filter { $0.sessionID == id }.count
        return "\(displayed.count) movements · \(sets) set\(sets == 1 ? "" : "s") logged"
    }

    private var addExerciseButton: some View {
        Button { addingExercise = true } label: {
            HStack(spacing: Theme.Space.sm) {
                Image(systemName: "plus.circle").font(Theme.text(.callout, weight: .semibold))
                Text("Add exercise").font(Theme.text(.body, weight: .medium))
            }
            .foregroundStyle(Theme.inkMuted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, Theme.Space.sm)
        }
        .buttonStyle(.plain)
    }

    /// The day's fixed routines — the morning mobility block — listed in full.
    ///
    /// Today shows only the tick and the count: seven drill names on one timeline row made
    /// the densest entry on the screen, and the timeline answers *when*. This screen is
    /// where *how* belongs, next to the warm-up it reads like.
    @ViewBuilder
    private var morningRoutines: some View {
        ForEach(plan.plan.dayShape.events.filter { $0.kind == "routine" }) { routine in
            PrepBlock(
                title: routine.title,
                exercises: drills(routine.exercises),
                gymOpen: location.gymOpen(phase: plan.phase(on: date).gymOpen)
            )
        }
    }

    /// Warm-up and cool-down drills, resolved from the catalog. They are never logged as
    /// sets and never reach the adaptive engine — the slot names them, and that's the whole
    /// contract.
    private func drills(_ ids: [String]?) -> [Exercise] {
        let byID = plan.catalog
        return (ids ?? []).compactMap { byID[$0] }
    }

    private func emptyMessage(_ slot: Slot) -> String {
        slot.detail.isEmpty ? "Nothing to log set by set — mark it done above." : slot.detail
    }

    /// Today's stored session row, created the first time this screen opens.
    ///
    /// Kind and muscles come off the session rather than off the slot: an interrupted rest
    /// day is real strength work under a slot that declares neither. See
    /// `AdaptiveEngine.Session.logKind`.
    private var log: SessionLog {
        let session = self.session
        return LogStore.session(
            for: date,
            title: session.slot?.title ?? "Unscheduled session",
            kind: session.logKind,
            muscles: session.logMuscles,
            reason: session.reason,
            wasSwapped: session.isSwap,
            in: context
        )!
    }
}

/// The warm-up or cool-down: a read-only list of drills, deliberately without steppers or
/// tick boxes.
///
/// Nothing here is logged. Warm-up sets aren't training volume, and giving them a set row
/// would put them in the same history the progression targets are read from. Empty for a
/// booked class, which runs its own.
struct PrepBlock: View {
    let title: String
    let exercises: [Exercise]
    let gymOpen: Bool

    var body: some View {
        if !exercises.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                RuledHeader(title: title)
                Panel {
                    VStack(alignment: .leading, spacing: Theme.Space.md) {
                        ForEach(Array(exercises.enumerated()), id: \.element.id) { index, exercise in
                            if index > 0 { RowRule(inset: 0) }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(exercise.name)
                                    .font(Theme.text(.rowTitle, weight: .medium))
                                    .foregroundStyle(Theme.ink)
                                Text(exercise.instructions(gymOpen: gymOpen))
                                    .font(Theme.text(.detail))
                                    .foregroundStyle(Theme.inkMuted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// One movement: instructions, last session's numbers, this session's sets, and the entry
/// steppers.
struct ExerciseBlock: View {
    let index: Int
    let exercise: Exercise
    let log: SessionLog
    let gymOpen: Bool
    @ObservedObject var timer: RestTimer
    let recovery: [String: Double]
    /// Today's authored reasons this movement might be the wrong one, from
    /// `ExerciseAdvisory`. Empty for almost every row. Never gates logging — the steppers and
    /// the LOG button behave exactly the same with one showing.
    var advisories: [String] = []

    @Environment(\.modelContext) private var context
    @Query private var setLogs: [SetLog]
    @Query private var exerciseNotes: [ExerciseNote]
    @State private var weight: Double = 0
    /// Which band is selected, when the exercise is one. Primed from last session like the
    /// weight, so the common case stays "tap LOG".
    @State private var tension: BandTension = .medium
    @State private var reps: Int = 8
    @State private var note = ""
    @State private var showNote = false
    @State private var primed = false
    @State private var editingWeight = false
    @FocusState private var weightFieldFocused: Bool

    /// The logged set currently open for correction — a wrong weight or rep count keyed
    /// in by mistake. Only one at a time; tapping another row's Set N replaces it.
    @State private var editingSet: SetLog?
    @State private var editWeight: Double = 0
    @State private var editReps: Int = 0
    private enum SetField: Hashable { case weight, reps }
    @FocusState private var setFieldFocus: SetField?

    var body: some View {
        let sets = LogStore.sets(setLogs, for: log, exerciseID: exercise.id)
        let previous = LogStore.previousSets(setLogs, exerciseID: exercise.id, before: log.date)
        let loadType = exercise.loadType(gymOpen: gymOpen)
        // The record for the way it's being loaded today. A band set and a weighted set of the
        // same movement are two histories, not one.
        let pr = LogStore.personalRecord(setLogs, exerciseID: exercise.id, loadType: loadType)

        VStack(alignment: .leading, spacing: Theme.Space.md) {
            header

            Text(exercise.instructions(gymOpen: gymOpen))
                .font(Theme.text(.detail))
                .foregroundStyle(Theme.inkFaint)
                .fixedSize(horizontal: false, vertical: true)

            AdvisoryLines(reasons: advisories)

            if !previous.isEmpty {
                HStack(spacing: Theme.Space.sm) {
                    Text("LAST")
                        .font(Theme.figure(10, weight: .bold))
                        .foregroundStyle(Theme.inkFaint)
                    Text(previous.map(Self.format).joined(separator: "   "))
                        .font(Theme.figure(12))
                        .foregroundStyle(Theme.inkMuted)
                }
            }

            if let pr {
                HStack(spacing: Theme.Space.sm) {
                    Text("PR").font(Theme.figure(10, weight: .bold)).foregroundStyle(Theme.inkFaint)
                    Text(Self.format(pr)).font(Theme.figure(12, weight: .semibold)).foregroundStyle(Theme.ink)
                }
            }
            Text(
                loadType == .band
                    ? OverloadSuggestion.suggestBand(pr: pr, muscles: exercise.muscles, recovery: recovery)
                    : OverloadSuggestion.suggest(pr: pr, muscles: exercise.muscles, recovery: recovery)
            )
                .font(Theme.text(.detail))
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)

            if !sets.isEmpty {
                VStack(spacing: 0) {
                    ForEach(sets) { set in
                        if editingSet?.persistentModelID == set.persistentModelID {
                            editRow(set)
                        } else {
                            // A real Button rather than `onTapGesture`: the gesture gave
                            // VoiceOver no button trait, so the one way to correct a
                            // mistyped set was unreachable as a control. The padding also
                            // carries the row to 44pt — at 7 it was 33, and the row is
                            // styled like the inert PR and "previous" readouts above it, so
                            // nothing said it could be tapped. The hint is the affordance;
                            // a chevron is what the clinical direction would reject.
                            Button { beginEditing(set) } label: {
                                HStack {
                                    Text("SET \(set.setIndex)")
                                        .font(Theme.figure(11, weight: .semibold))
                                        .foregroundStyle(Theme.inkFaint)
                                    Spacer()
                                    Text(Self.format(set))
                                        .font(Theme.figure(16, weight: .semibold))
                                        .foregroundStyle(Theme.ink)
                                    if let delta = delta(for: set, previous: previous) {
                                        Text(delta)
                                            .font(Theme.figure(11, weight: .bold))
                                            .foregroundStyle(Theme.done)
                                            .frame(width: 34, alignment: .trailing)
                                    } else {
                                        Color.clear.frame(width: 34)
                                    }
                                }
                                .padding(.vertical, Theme.Space.md)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Set \(set.setIndex), \(Self.format(set))")
                            .accessibilityHint("Edit this set")
                        }
                        if set.setIndex != sets.last?.setIndex { RowRule(inset: 0) }
                    }
                }
                .onChange(of: setFieldFocus) { _, focus in
                    guard focus == nil else { return }
                    commitEditIfNeeded()
                }
            }

            HStack(spacing: Theme.Space.md) {
                switch loadType {
                case .band:
                    // A stepper rather than a segmented control: stepping five named tensions
                    // is the same gesture as stepping pounds, so the thumb doesn't have to
                    // learn a second control for the same job.
                    Stepper2(
                        label: "band",
                        value: Text(tension.short).font(Theme.figure(20, weight: .semibold)),
                        onDown: {
                            tension = BandTension.allCases[max(0, tension.step - 1)]
                        },
                        onUp: {
                            tension = BandTension.allCases[
                                min(BandTension.allCases.count - 1, tension.step + 1)
                            ]
                        }
                    )
                case .bodyweight:
                    // Nothing to dial. Shown rather than hidden so the row still reads as a
                    // set being logged.
                    Stepper2(
                        label: "load",
                        value: Text("BW").font(Theme.figure(20, weight: .semibold))
                            .foregroundStyle(Theme.inkFaint),
                        onDown: {}, onUp: {}
                    )
                case .weight:
                    Stepper2(
                        label: "lb",
                        value: weightValue,
                        onDown: { weight = max(0, weight - 5) },
                        onUp: { weight += 5 }
                    )
                }
                Stepper2(
                    label: "reps",
                    value: Text("\(reps)").font(Theme.figure(20, weight: .semibold)),
                    onDown: { reps = max(1, reps - 1) },
                    onUp: { reps += 1 }
                )
                Button(action: addSet) {
                    Text("LOG")
                        .font(Theme.text(.detail, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(Theme.canvas)
                        // Fixed, not flexible: sharing the row evenly with the two steppers
                        // left each value too narrow for two digits.
                        .frame(width: 64, height: 58)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.done)
                        )
                }
                .buttonStyle(.plain)
            }

            notes
        }
        .padding(Theme.Space.lg)
        .background(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous).fill(Theme.surface)
        )
        .onAppear {
            guard !primed else { return }
            primed = true
            if let last = previous.last {
                weight = last.weight
                reps = last.reps
            }
        }
    }

    /// The stepper's own display, swapped for a focused text field on tap — the ±5 stepper
    /// can't reach a plate that isn't a multiple of 5 (a 32.5, a bumper plate pair).
    @ViewBuilder
    private var weightValue: some View {
        if editingWeight {
            TextField("0", value: $weight, format: .number)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.center)
                .font(Theme.figure(20, weight: .semibold))
                .focused($weightFieldFocused)
                .onChange(of: weightFieldFocused) { _, focused in
                    if !focused { editingWeight = false }
                }
        } else {
            Text(weight > 0 ? Self.formatWeight(weight) : "BW")
                .font(Theme.figure(20, weight: .semibold))
                .contentShape(Rectangle())
                .onTapGesture {
                    editingWeight = true
                    weightFieldFocused = true
                }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.md) {
            Text(String(format: "%02d", index))
                .font(Theme.figure(12, weight: .bold))
                .foregroundStyle(Theme.inkFaint)
            Text(exercise.name)
                .font(Theme.text(.heading, weight: .semibold))
                .foregroundStyle(Theme.ink)
            Spacer()
            Text(exercise.pattern)
                .font(Theme.figure(11))
                .foregroundStyle(Theme.inkFaint)
        }
    }

    @ViewBuilder
    private var notes: some View {
        let saved = LogStore.notes(exerciseNotes, for: log, exerciseID: exercise.id)

        if showNote {
            HStack(spacing: Theme.Space.sm) {
                TextField("Note", text: $note, axis: .vertical)
                    .font(Theme.text(.callout))
                    .padding(Theme.Space.sm)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.canvas))
                Button("Save") {
                    LogStore.addNote(to: log, exerciseID: exercise.id, text: note, in: context)
                    note = ""
                    showNote = false
                }
                .font(Theme.text(.callout, weight: .semibold))
                .foregroundStyle(Theme.done)
                .disabled(note.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } else {
            Button {
                withAnimation(Theme.settle) { showNote = true }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus").font(Theme.text(.tick, weight: .bold))
                    Text("Note").font(Theme.text(.detail, weight: .medium))
                }
                .foregroundStyle(Theme.inkFaint)
            }
            .buttonStyle(.plain)
        }

        ForEach(saved) { entry in
            Text(entry.text)
                .font(Theme.text(.detail))
                .foregroundStyle(Theme.inkMuted)
                .padding(.leading, Theme.Space.md)
                .overlay(alignment: .leading) {
                    Rectangle().fill(Theme.rule).frame(width: 1)
                }
        }
    }

    private func beginEditing(_ set: SetLog) {
        // Tapping straight from one editing row to another never sends focus through nil,
        // so the row being left behind has to be committed here — `onChange(of:
        // setFieldFocus)` only catches focus leaving both fields entirely.
        commitEditIfNeeded()
        editingSet = set
        editWeight = set.weight
        editReps = set.reps
        setFieldFocus = .weight
    }

    private func commitEditIfNeeded() {
        guard let set = editingSet else { return }
        LogStore.updateSet(set, weight: editWeight, reps: editReps, in: context)
        editingSet = nil
    }

    /// Set N's row, swapped for weight/rep fields in place — the same controls used to log
    /// it, not a separate sheet. Commits when focus leaves both fields (tap away, or the
    /// keyboard's own Done), handled by the `onChange(of: setFieldFocus)` above.
    private func editRow(_ set: SetLog) -> some View {
        HStack(spacing: Theme.Space.sm) {
            Text("SET \(set.setIndex)")
                .font(Theme.figure(11, weight: .semibold))
                .foregroundStyle(Theme.inkFaint)
            Spacer()
            TextField("0", value: $editWeight, format: .number)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(Theme.figure(16, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .frame(width: 56)
                .focused($setFieldFocus, equals: .weight)
            Text("×").font(Theme.figure(16)).foregroundStyle(Theme.inkFaint)
            TextField("0", value: $editReps, format: .number)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .font(Theme.figure(16, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .frame(width: 34)
                .focused($setFieldFocus, equals: .reps)
        }
        .padding(.vertical, 7)
    }

    private func addSet() {
        let loadType = exercise.loadType(gymOpen: gymOpen)
        LogStore.addSet(
            to: log, exercise: exercise,
            // A band set stores no weight at all rather than a zero: a zero in a weight column
            // reads as a real measurement of nothing.
            weight: loadType == .weight ? weight : 0,
            reps: reps, in: context,
            loadType: loadType,
            tension: loadType == .band ? tension : nil
        )
        timer.start()
    }

    /// Shown when today's set beats the matching set from last time.
    private func delta(for set: SetLog, previous: [SetLog]) -> String? {
        guard let match = previous.first(where: { $0.setIndex == set.setIndex }) else { return nil }
        if set.weight > match.weight { return "+\(Self.formatWeight(set.weight - match.weight))" }
        if set.weight == match.weight && set.reps > match.reps { return "+\(set.reps - match.reps)r" }
        return nil
    }

    static func format(_ set: SetLog) -> String {
        if LoadType(wire: set.loadType) == .band {
            return "\(BandTension(rawValue: set.bandTension ?? "")?.short ?? "?")×\(set.reps)"
        }
        return set.weight > 0 ? "\(formatWeight(set.weight))×\(set.reps)" : "BW×\(set.reps)"
    }

    /// Whole numbers print bare ("135"); anything a ±5 stepper can't reach keeps its
    /// fraction ("32.5") rather than rounding a manually-entered plate away.
    static func formatWeight(_ value: Double) -> String {
        value.truncatingRemainder(dividingBy: 1) == 0
            ? String(Int(value))
            : String(format: "%.1f", value)
    }
}

/// A two-button stepper sized for a thumb, with the value between the buttons.
struct Stepper2<Value: View>: View {
    let label: String
    let value: Value
    let onDown: () -> Void
    let onUp: () -> Void

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                button("minus", action: onDown)
                // One line, shrinking rather than truncating: at an even three-way split this
                // was ~12pt wide and "21" rendered as "2".
                value
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity)
                button("plus", action: onUp)
            }
            .frame(height: 44)
            Text(label)
                .font(Theme.text(.tick, weight: .semibold))
                .foregroundStyle(Theme.inkFaint)
        }
        .frame(minHeight: 58)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.rule, lineWidth: 1)
        )
    }

    /// The unit (`lb`, `reps`, `band`) is a sibling `Text`, not associated with either
    /// control, so VoiceOver read a bare "minus" with nothing to say what it stepped. The
    /// width goes to 44 for the same reason the height already was; `value` between them is
    /// `maxWidth: .infinity` and absorbs the 20pt.
    private func button(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(Theme.text(.caption, weight: .bold))
                .foregroundStyle(Theme.inkMuted)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(symbol == "plus" ? "Increase \(label)" : "Decrease \(label)")
    }
}
