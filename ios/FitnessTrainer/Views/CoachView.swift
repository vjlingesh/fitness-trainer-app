import SwiftData
import SwiftUI

/// Free-form questions about the plan, answered with the plan in hand.
///
/// One thread, persisted, trimmed by token budget when it's sent — not a chat app with
/// folders. What makes it worth a tab over any general assistant is the context bundle:
/// today's session and whether it's done, the week's exposures against quota, recent sleep,
/// the phase, and the injury history all ride in front of every question.
///
/// It answers; you act. It cannot tick anything off or change the plan, and the system
/// prompt says so — a coach that could complete your session would be a way to lie to
/// yourself with extra steps.
struct CoachView: View {
    @EnvironmentObject private var plan: PlanStore
    @EnvironmentObject private var ai: AISettings
    @Environment(\.modelContext) private var context

    @Query(sort: \ChatMessage.date) private var thread: [ChatMessage]
    @Query private var sessionLogs: [SessionLog]
    @Query private var sleepLogs: [SleepLog]
    @Query private var mealLogs: [MealLog]
    /// Queried alongside the logs because a ticked planned meal is eaten food too. Reading
    /// only `mealLogs` here is what made the coach report an empty day over a real breakfast.
    @Query private var mealTicks: [MealTick]
    /// Pills carry most of the day's vitamin D and magnesium, so a micronutrient total
    /// counting only food would be wrong in the direction that matters — under a ceiling.
    @Query private var supplementTicks: [SupplementTick]
    /// The three the dynamic macro targets need: today's resolved session costs energy, and
    /// the readings carry the bodyweight the fat floor is taken from.
    @Query private var setLogs: [SetLog]
    @Query private var customExercises: [CustomExercise]
    @Query private var scaleReadings: [ScaleReading]

    @State private var draft = ""
    @State private var confirmingClear = false
    @State private var working = false
    @State private var failure: String?
    /// The model that answered, when it wasn't the one asked for — the free allowance ran
    /// out and the chain fell through. Worth saying: the answer may be weaker, or may have
    /// cost something.
    @State private var fellBackTo: String?

    /// No `NavigationStack` of its own. It had one while it was a tab root; it is pushed from
    /// More now, so the stack it needs is the one it is pushed onto — nesting a second would
    /// give the screen two back gestures, one of which goes nowhere.
    var body: some View {
        ZStack {
            Theme.canvas.ignoresSafeArea()
            VStack(spacing: 0) {
                transcript
                composer
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .tint(Theme.done)
        .confirmationDialog(
            "Clear this conversation?", isPresented: $confirmingClear, titleVisibility: .visible
        ) {
            Button("Clear", role: .destructive) { LogStore.clearChat(in: context) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The whole thread goes. Nothing else is affected.")
        }
    }

    // MARK: - Transcript

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.lg) {
                    header

                    if thread.isEmpty { empty }

                    ForEach(thread) { message in
                        turn(message).id(message.id)
                    }

                    if working {
                        HStack(spacing: Theme.Space.sm) {
                            ProgressView().tint(Theme.inkMuted)
                            Text("Thinking…").font(Theme.text(.detail)).foregroundStyle(Theme.inkFaint)
                        }
                    }

                    if let failure {
                        Panel {
                            Text(failure)
                                .font(Theme.text(.detail))
                                .foregroundStyle(Theme.inkMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.horizontal, Theme.Space.xl)
                .padding(.bottom, Theme.Space.lg)
            }
            .onChange(of: thread.count) { _, _ in
                guard let last = thread.last else { return }
                withAnimation(Theme.settle) { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text("Coach")
                    .font(Theme.text(.display, weight: .bold))
                    .foregroundStyle(Theme.ink)
                Spacer()
                if !thread.isEmpty {
                    // Asks first. A thread is not a training record — nothing downstream
                    // reads it — but it is still an unrecoverable delete driven from a
                    // small, unemphasised control.
                    Button("Clear") { confirmingClear = true }
                        .font(Theme.text(.callout))
                        .foregroundStyle(Theme.inkFaint)
                }
            }
            Text(ai.hasKey ? "Knows this week's plan" : "No key — More → AI")
                .font(Theme.text(.callout))
                .foregroundStyle(Theme.inkFaint)
        }
        .padding(.top, Theme.Space.sm)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            Text("Ask about the plan — a swap, a sore shoulder, whether tonight's dinner leaves enough protein.")
                .font(Theme.text(.body))
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            Text("Anything about pain or medication ends at a physio. That's deliberate.")
                .font(Theme.text(.caption))
                .foregroundStyle(Theme.inkFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Asymmetric rather than bubbled: the question is a quiet label, the answer is the
    /// content. Bubbles would put both at the same weight and this screen has a subject.
    private func turn(_ message: ChatMessage) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            if message.fromUser {
                Text(message.text)
                    .font(Theme.text(.body, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .padding(.vertical, Theme.Space.sm)
                    .padding(.horizontal, Theme.Space.md)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surface)
                    )
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                Text(message.text)
                    .font(Theme.text(.body))
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                // Only under the newest answer, and only when the chain fell through. A
                // quiet line, but not a hidden one: it's the difference between a weaker
                // free model and one that costs money.
                if let fellBackTo, message.id == thread.last?.id {
                    Text("answered by \(fellBackTo)")
                        .font(Theme.text(.tick))
                        .foregroundStyle(Theme.inkFaint)
                }
            }
        }
    }

    // MARK: - Composer

    private var composer: some View {
        VStack(spacing: 0) {
            RowRule(inset: 0)
            HStack(spacing: Theme.Space.md) {
                TextField("Ask something", text: $draft, axis: .vertical)
                    .font(Theme.text(.body))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1...4)
                    .padding(.vertical, Theme.Space.sm)
                    .dismissKeyboardToolbar()

                Button {
                    Task { await ask() }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(Theme.text(.display))
                        .foregroundStyle(canSend ? Theme.done : Theme.inert)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Send")
                .disabled(!canSend)
            }
            .padding(.horizontal, Theme.Space.xl)
            .padding(.vertical, Theme.Space.sm)
        }
        .background(Theme.canvas)
    }

    private var canSend: Bool {
        ai.hasKey && !working && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Work

    private func ask() async {
        let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, let client = ai.client(vision: false) else { return }

        draft = ""
        failure = nil
        working = true
        context.insert(ChatMessage(fromUser: true, text: question))
        try? context.save()

        // Built from the rows the view already holds, so the bundle is current at the
        // moment of asking rather than at the moment the screen appeared.
        let turns = CoachChat.trimmed(
            LogStore.chatThread(in: context).map { CoachChat.Turn(fromUser: $0.fromUser, text: $0.text) }
        )
        do {
            let reply = try await client.complete(
                messages: CoachChat.messages(context: chatContext, thread: turns),
                maxTokens: 700,
                temperature: 0.4
            )
            context.insert(ChatMessage(
                fromUser: false,
                text: reply.value.trimmingCharacters(in: .whitespacesAndNewlines)
            ))
            try? context.save()
            // Only when it isn't the model that was asked for. Not persisted — see the note
            // in Logs.swift — so it says so for the session and goes when the app does.
            fellBackTo = reply.fellBack ? reply.model : nil
        } catch {
            failure = error.localizedDescription
        }
        working = false
    }

    private var chatContext: CoachChat.Context {
        let today = Date()
        let nutrition = plan.plan.nutrition
        let meals = plan.meals(on: today)
        let intake = LogStore.dayNutrients(
            logs: mealLogs,
            ticks: mealTicks,
            planned: meals,
            supplements: plan.plan.supplements,
            supplementTicks: supplementTicks,
            on: today
        )
        let slots = plan.slots(on: today)
        // The day as it actually stands, with any session the rotation rolled in — the same
        // seam `TodayView` reads, so a rolled session's kind counts toward the energy
        // estimate here too. The coach must reason about the number Today is showing.
        let effectiveSlots = SessionResolver.effectiveSlots(
            on: today, plan: plan, logs: sessionLogs, sets: setLogs, customExercises: customExercises
        )
        let targets = plan.targets(
            readings: scaleReadings,
            sessionKinds: effectiveSlots.filter(\.creditsExposure).map(\.kind),
            on: today
        )
        let dayLogs = sessionLogs.filter { Calendar.current.isDate($0.date, inSameDayAs: today) }
        let sessionDone = Self.sessionDone(slots: slots, dayLogs: dayLogs)

        // What's left on the plan today, so "what can I have for lunch" is answered against
        // the actual meal rather than against the daily total alone.
        let todayKey = PlanDates.isoDay.string(from: today)
        let eatenSlots = Set(mealLogs.filter { $0.dayKey == todayKey }.map(\.slot))
        let tickedIDs = Set(mealTicks.filter { $0.dayKey == todayKey }.map(\.mealID))
        let ahead = meals
            .filter { !tickedIDs.contains($0.id) && !eatenSlots.contains($0.slot) }
            .map { "\($0.slot) — \($0.name), about \($0.kcal) kcal and \($0.proteinG) g protein" }

        return CoachChat.Context(
            phase: plan.phase().id.replacingOccurrences(of: "_", with: " "),
            today: today.formatted(.dateTime.weekday(.wide).day().month(.wide)),
            session: slots.first?.title ?? "Rest",
            sessionDone: sessionDone,
            exposures: exposures(now: today),
            sleepHours: sleepLogs
                .sorted { $0.dayKey > $1.dayKey }
                .prefix(5)
                .compactMap(\.hours),
            targets: targets.nutrients,
            eatenSoFar: intake.total,
            micronutrients: nutrition.micronutrients,
            fromSupplements: intake.fromSupplements,
            mealsAhead: ahead,
            adhocCount: intake.adhocCount
        )
    }

    /// Whether today's session is done, from *today's* logs only.
    ///
    /// A swap's replacement or a bonus session carries a title that, by definition, isn't
    /// in today's template, so a title lookup alone can't see either — the same class of
    /// bug `WeekView.isDayDone` exists to avoid. `dayLogs` must already be filtered to today;
    /// passing the whole `sessionLogs` query here is the bug this guards against — a class
    /// with the same title marked done on *any* day would satisfy today's lookup.
    static func sessionDone(slots: [Slot], dayLogs: [SessionLog]) -> Bool {
        let doneTitles = Set(dayLogs.filter { $0.done }.map(\.slotTitle))
        return WeekView.isDayDone(logs: dayLogs)
            || (slots.first.map { doneTitles.contains($0.title) } ?? false)
    }

    /// This week's exposures against the phase's targets.
    ///
    /// Counted in slot exposures, like everywhere else in the app — the set and rep schemes
    /// in the YAML are prose and are never parsed. Built the same way `WeekView` builds its
    /// status line, so the coach can't quote a different number than the screen next door.
    private func exposures(now: Date) -> [(group: String, done: Int, target: Int)] {
        let phase = plan.phase(on: now)
        let start = PlanDates.weekStart(now)
        let history = SessionResolver.history(from: sessionLogs, since: start)
            .filter { $0.date < start.addingTimeInterval(7 * 86_400) }

        var done: [String: Int] = [:]
        for record in history where record.date < now {
            for muscle in Set(record.muscles) { done[muscle, default: 0] += 1 }
        }
        return phase.muscleTargets
            .sorted { $0.key < $1.key }
            .map { (group: $0.key, done: done[$0.key] ?? 0, target: $0.value) }
    }
}
