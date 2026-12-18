// swiftlint:disable line_length
//
// This screen is mostly explanatory copy — what leaves the phone, what a free model costs
// you, what the fallback does. Splitting a sentence across concatenated literals to satisfy
// a column limit makes the copy harder to read and to edit, and invites stray whitespace at
// the seams. The prose wraps where the sentence wants to, not where the linter does.

import SwiftData
import SwiftUI

/// Export, reminder times, and the plan's own reference material.
struct MoreView: View {
    @EnvironmentObject private var plan: PlanStore
    @EnvironmentObject private var ai: AISettings
    @Environment(\.modelContext) private var context

    @State private var exportURL: URL?
    @State private var exportError: String?
    /// Held only until it's written to the Keychain. A secret in view state is a secret in
    /// a snapshot, so this is cleared the moment it's saved.
    @State private var keyDraft = ""
    @AppStorage(HealthPreference.sleepImportKey) private var readsSleepFromHealth = false
    /// The real store on a device, and one that knows nothing anywhere else.
    ///
    /// `static` because SwiftUI re-inits a view struct freely and this would otherwise build
    /// a fresh `HKHealthStore` each time, for one near-static question and a one-shot ask.
    private static let health: HealthReader = HealthKitReader()

    var body: some View {
        NavigationStack {
            // The sub-pages first. Everything under them is settings and explanatory copy for
            // this screen itself; the five rows are other screens, and burying the way *out* of
            // a menu under the menu's own contents is what made Body Comp feel like a third
            // level. Nothing here is nested any more — More is a list, then its own settings.
            Screen(title: "More", subtitle: "Plan generated \(plan.plan.generated)") {
                links
                exportSection
                periodic
                healthSection
                aiSection
                attribution
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .tint(Theme.done)
    }

    // MARK: - Export

    private var exportSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            RuledHeader(title: "Export")
            Text("Everything logged on this phone, as one JSON file. Drop it into the repo's logs/ folder to have the plan revised from it.")
                .font(Theme.text(.detail))
                .foregroundStyle(Theme.inkFaint)
                .fixedSize(horizontal: false, vertical: true)

            if let exportURL {
                ShareLink(item: exportURL) {
                    HStack(spacing: Theme.Space.sm) {
                        Image(systemName: "square.and.arrow.up").font(Theme.text(.callout, weight: .bold))
                        Text("Share \(exportURL.lastPathComponent)")
                            .font(Theme.text(.body, weight: .semibold))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .foregroundStyle(Theme.canvas)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.done))
                }
            } else {
                InstrumentButton(title: "Build export", systemImage: "tray.and.arrow.down", filled: false) {
                    do {
                        exportURL = try LogExport.writeFile(context: context, planGenerated: plan.plan.generated)
                    } catch {
                        exportError = error.localizedDescription
                    }
                }
            }

            if let exportError {
                Text(exportError).font(Theme.text(.detail)).foregroundStyle(Theme.ink)
            }
        }
    }

    // MARK: - Periodic

    /// The periodic layer. Everything here is a real commitment with no date, which is why
    /// it needs a home that isn't the timeline — and the only place a caution can be read.
    private var periodic: some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            RuledHeader(title: "This month")
            VStack(spacing: 0) {
                ForEach(Array(monthEvents.enumerated()), id: \.offset) { index, pair in
                    if index > 0 { RowRule(inset: 0) }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: Theme.Space.md) {
                            Text(pair.modality.name)
                                .font(Theme.text(.callout, weight: .medium))
                                .foregroundStyle(Theme.ink)
                            Spacer(minLength: Theme.Space.sm)
                            Text(pair.label)
                                .font(Theme.figure(11))
                                .foregroundStyle(Theme.inkFaint)
                        }
                        if !pair.modality.caution.isEmpty {
                            Text(pair.modality.caution)
                                .font(Theme.text(.caption))
                                .foregroundStyle(Theme.inkMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, Theme.Space.sm)
                }
            }
        }
    }

    private struct PeriodicRow {
        let modality: Modality
        let label: String
    }

    /// One row per modality across the whole month, counts summed. The month is the unit
    /// the plan states these in, so a per-week breakdown would be more precision than the
    /// data has.
    private var monthEvents: [PeriodicRow] {
        var totals: [String: Int] = [:]
        var order: [String] = []
        for week in plan.plan.monthly.weeks {
            for event in week.events {
                if totals[event.ref] == nil { order.append(event.ref) }
                totals[event.ref, default: 0] += event.count
            }
        }
        return order.compactMap { ref in
            guard let modality = plan.plan.recoveryByID[ref], let count = totals[ref] else {
                return nil
            }
            return PeriodicRow(
                modality: modality,
                label: count == 1 ? "1x this month" : "\(count)x this month"
            )
        }
    }

    // MARK: - AI

    /// The key and the model, and one plain sentence about what leaving the phone means.
    ///
    /// Said once, here, rather than in a dialog on every capture: photos and the day's
    /// context go to OpenRouter, and the bill is the user's. The key is shown masked
    /// because the only question it has to answer is *which* key is installed.
    private var aiSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            RuledHeader(title: "AI", trailing: ai.hasKey ? "ready" : "no key")

            Text("Meal photos and the day's numbers are sent to OpenRouter to be read. They leave the phone; the cost is yours. Nothing works without a key, and everything still works without the AI.")
                .font(Theme.text(.detail))
                .foregroundStyle(Theme.inkFaint)
                .fixedSize(horizontal: false, vertical: true)

            if let masked = ai.maskedKey {
                HStack {
                    Text(masked).font(Theme.figure(13)).foregroundStyle(Theme.inkMuted)
                    Spacer()
                    Button("Clear") { ai.clearKey(); keyDraft = "" }
                        .font(Theme.text(.callout))
                        .foregroundStyle(Theme.inkFaint)
                }
            } else {
                SecureField("sk-or-v1-…", text: $keyDraft)
                    .font(Theme.figure(13))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(Theme.Space.sm)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Theme.rule, lineWidth: 1)
                    )
                InstrumentButton(title: "Save key", systemImage: "key", filled: false) {
                    ai.setKey(keyDraft)
                    keyDraft = ""
                }
            }

            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                Text("Model").labelStyleSmallCaps()
                TextField(AISettings.defaultModel, text: $ai.model)
                    .font(Theme.figure(13))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(Theme.ink)
                    .padding(Theme.Space.sm)
                    .dismissKeyboardToolbar()
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Theme.rule, lineWidth: 1)
                    )
                Text("A free model that reads images and honours a response schema. Free tiers are rate-limited and small models guess portions worse — swap in a paid id here when a number looks wrong.")
                    .font(Theme.text(.caption))
                    .foregroundStyle(Theme.inkFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                Toggle(isOn: $ai.allowPaidFallback) {
                    Text("Pay rather than fail").font(Theme.text(.rowTitle)).foregroundStyle(Theme.ink)
                }
                .tint(Theme.done)

                Text("A free allowance runs out partway through a day. When it does, the app works down a list of other free models first; this decides whether the last resort is \(AISettings.Fallback.paid.id) at your expense, or an error. Any answer that didn't come from the model above says which one it came from.")
                    .font(Theme.text(.caption))
                    .foregroundStyle(Theme.inkFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Health

    /// The permission ask, and the only place it happens.
    ///
    /// HealthKit's own dialog on first launch — before anything has said what the app would
    /// do with a night's sleep — is how somebody refuses a feature they would have wanted.
    /// This switch is the ask; turning it on is what triggers the system one.
    private var healthSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            RuledHeader(title: "Health", trailing: Self.health.isAvailable ? nil : "unavailable")

            Toggle(isOn: $readsSleepFromHealth) {
                Text("Read sleep from Apple Health").font(Theme.text(.rowTitle)).foregroundStyle(Theme.ink)
            }
            .tint(Theme.done)
            .disabled(!Self.health.isAvailable)
            .onChange(of: readsSleepFromHealth) { _, on in
                guard on else { return }
                Task { await grantAndImport() }
            }

            Text("The ring and the scale already write into Apple Health, so this reads Health rather than either of them. Nothing is sent anywhere and nothing is written back — the app only ever reads.")
                .font(Theme.text(.caption))
                .foregroundStyle(Theme.inkFaint)
                .fixedSize(horizontal: false, vertical: true)

            Text("Whatever stamps a morning first stands: a tap, something ticked before 11:00, or this. Nothing here ever changes a stamp you already have, and tapping \"I'm awake\" replaces one at any time. A reading is only taken as a morning between 04:00 and 11:00 — outside that it's a nap or a night waking, not the start of a day.")
                .font(Theme.text(.caption))
                .foregroundStyle(Theme.inkFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Ask, then read straight away.
    ///
    /// Without the second half, turning the switch on mid-morning appears to do nothing:
    /// the import otherwise waits for the next foreground, which the permission sheet
    /// usually but not reliably produces.
    private func grantAndImport() async {
        await Self.health.requestReadAccess()
        let wake = await Self.health.wakeTime(endingOn: .now)
        guard LogStore.fillWake(fromHealth: wake, in: context) else { return }
        // A new anchor moves everything movable, so the queue is rebuilt around it.
        let preferences = LogStore.preferences(in: context)
        let stamped = LogStore.wakeTime(on: .now, in: context)
        let ticks = LogStore.supplementTickDays(in: context)
        let taken = LogStore.supplementTickTimes(on: .now, in: context)
        let done = LogStore.completedRefs(on: .now, in: context)
        let resolve = SessionResolver.slotResolver(plan: plan, context: context)
        await ReminderScheduler.reschedule(
            store: plan, preferences: preferences, wakeToday: stamped,
            tickDays: ticks, takenAt: taken, completed: done, resolveSlots: resolve
        )
    }

    // MARK: - Links

    private var links: some View {
        VStack(alignment: .leading, spacing: 0) {
            RuledHeader(title: "Sections")
                .padding(.bottom, Theme.Space.sm)
            link("Coach", "bubble.left.and.text.bubble.right") { CoachView() }
            RowRule(inset: 0)
            link("Reminder times", "bell") { RemindersView() }
            RowRule(inset: 0)
            link("Nutrition", "fork.knife") { NutritionReferenceView() }
            RowRule(inset: 0)
            link("Supplements", "pills") { SupplementReferenceView() }
            RowRule(inset: 0)
            link("Exercise library", "list.bullet") { ExerciseLibraryView() }
            RowRule(inset: 0)
            link("Body Comp", "figure.arms.open") { BodyCompView() }
        }
    }

    /// The body map's anatomical model is a derivative of a CC BY-SA asset, so this credit is a
    /// licence obligation rather than a courtesy — it has to be visible in the app that ships the
    /// mesh. Wording and terms: `src/fitness_trainer/bodymesh/LICENSE-ASSETS.md`.
    private var attribution: some View {
        Text(
            "Anatomical model from BodyParts3D, © The Database Center for Life Science, "
                + "licensed under CC Attribution-Share Alike 2.1 Japan."
        )
        .font(Theme.text(.detail))
        .foregroundStyle(Theme.inkFaint)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, Theme.Space.sm)
    }

    private func link<Destination: View>(
        _ title: String,
        _ symbol: String,
        @ViewBuilder destination: @escaping () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: Theme.Space.md) {
                Image(systemName: symbol)
                    .font(Theme.text(.detail))
                    .foregroundStyle(Theme.inkFaint)
                    .frame(width: 20)
                Text(title).font(Theme.text(.rowTitle)).foregroundStyle(Theme.ink)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(Theme.text(.caption, weight: .semibold))
                    .foregroundStyle(Theme.inkFaint)
            }
            .padding(.vertical, Theme.Space.md)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Every reminder, with a switch to silence it.
///
/// Most of them no longer own a clock: `DayPlanner` times them from the morning's wake
/// stamp, so the row says so rather than offering a picker that wouldn't be obeyed. The
/// wake nudge is the exception — it's what produces the anchor.
struct RemindersView: View {
    @EnvironmentObject private var plan: PlanStore
    @Environment(\.modelContext) private var context
    @Query(sort: \ReminderPreference.key) private var preferences: [ReminderPreference]

    var body: some View {
        Screen(title: "Reminders", subtitle: "Timed from when you wake, rebuilt on every launch") {
            VStack(spacing: 0) {
                ForEach(Array(preferences.enumerated()), id: \.element.key) { index, preference in
                    if index > 0 { RowRule(inset: 0) }
                    HStack(spacing: Theme.Space.md) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(name(preference.key))
                                .font(Theme.text(.body))
                                .foregroundStyle(preference.enabled ? Theme.ink : Theme.inkFaint)
                            Text(group(preference.key)).labelStyleSmallCaps()
                        }
                        Spacer()
                        if Self.clockKeys.contains(preference.key) {
                            DatePicker(
                                "",
                                selection: Binding(
                                    get: { time(preference) },
                                    set: { newValue in
                                        let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                                        preference.hour = parts.hour ?? preference.hour
                                        preference.minute = parts.minute ?? preference.minute
                                        save()
                                    }
                                ),
                                displayedComponents: .hourAndMinute
                            )
                            .labelsHidden()
                            .disabled(!preference.enabled)
                        } else {
                            Text("from wake")
                                .font(Theme.figure(11))
                                .foregroundStyle(Theme.inkFaint)
                        }

                        Toggle("", isOn: Binding(
                            get: { preference.enabled },
                            set: { preference.enabled = $0; save() }
                        ))
                        .labelsHidden()
                        .tint(Theme.done)
                    }
                    .padding(.vertical, Theme.Space.sm)
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    /// The only reminders still set by a clock rather than by the wake stamp.
    private static let clockKeys: Set<String> = ["prompt.wake"]

    private func time(_ preference: ReminderPreference) -> Date {
        Calendar.current.date(bySettingHour: preference.hour, minute: preference.minute, second: 0, of: .now) ?? .now
    }

    private func save() {
        try? context.save()
        let preferences = LogStore.preferences(in: context)
        let wake = LogStore.wakeTime(on: .now, in: context)
        let ticks = LogStore.supplementTickDays(in: context)
        let takenToday = LogStore.supplementTickTimes(on: .now, in: context)
        let done = LogStore.completedRefs(on: .now, in: context)
        let resolve = SessionResolver.slotResolver(plan: plan, context: context)
        Task {
            await ReminderScheduler.reschedule(
                store: plan, preferences: preferences, wakeToday: wake,
                tickDays: ticks, takenAt: takenToday, completed: done,
                resolveSlots: resolve
            )
        }
    }

    private func name(_ key: String) -> String {
        (key.split(separator: ".").last.map(String.init) ?? key)
            .replacingOccurrences(of: "_", with: " ")
            .capitalized
    }

    private func group(_ key: String) -> String {
        switch key.split(separator: ".").first.map(String.init) {
        case "supp": return "Supplements"
        case "meal": return "Food"
        default: return "Training"
        }
    }
}

struct NutritionReferenceView: View {
    @EnvironmentObject private var plan: PlanStore

    var body: some View {
        let targets = plan.plan.nutrition.targets
        Screen(title: "Nutrition", subtitle: "Daily targets") {
            HStack(spacing: Theme.Space.xl) {
                macro("\(targets.proteinG)", "g protein")
                macro("\(targets.carbsG)", "g carbs")
                macro("\(targets.fatG)", "g fat")
                macro("\(targets.kcal)", "kcal")
            }

            Text(targets.notes)
                .font(Theme.text(.detail))
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(plan.plan.nutrition.swaps.keys.sorted(), id: \.self) { key in
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    RuledHeader(title: key.replacingOccurrences(of: "_", with: " "))
                    ForEach(plan.plan.nutrition.swaps[key] ?? [], id: \.self) { item in
                        Text(item).font(Theme.text(.callout)).foregroundStyle(Theme.inkMuted)
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private func macro(_ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(Theme.figure(22, weight: .semibold)).foregroundStyle(Theme.ink)
            Text(unit).font(Theme.text(.tick)).foregroundStyle(Theme.inkFaint)
        }
    }
}

struct SupplementReferenceView: View {
    @EnvironmentObject private var plan: PlanStore

    var body: some View {
        Screen(title: "Supplements", subtitle: "\(plan.plan.supplements.count) in the catalog") {
            ForEach(["daily", "training_days", "as_needed"], id: \.self) { frequency in
                VStack(alignment: .leading, spacing: 0) {
                    RuledHeader(title: frequency.replacingOccurrences(of: "_", with: " "))
                        .padding(.bottom, Theme.Space.sm)
                    let group = plan.plan.supplements.filter { $0.frequency == frequency }
                    ForEach(Array(group.enumerated()), id: \.element.id) { index, supplement in
                        if index > 0 { RowRule(inset: 0) }
                        NavigationLink {
                            SupplementDetailView(supplement: supplement)
                        } label: {
                            row(supplement)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private func row(_ supplement: Supplement) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(supplement.name).font(Theme.text(.body, weight: .medium))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Text(supplement.dose).font(Theme.figure(13)).foregroundStyle(Theme.inkMuted)
            }
            Text(supplement.timing).font(Theme.text(.caption)).foregroundStyle(Theme.inkFaint)
            HStack(spacing: Theme.Space.sm) {
                EvidenceTag(grade: supplement.evidence)
                if supplement.standby {
                    Text("standby").font(Theme.text(.tick)).foregroundStyle(Theme.inkFaint)
                }
                if !supplement.owned {
                    Text("not bought yet").font(Theme.text(.caption)).foregroundStyle(Theme.accentText)
                }
            }
        }
        .padding(.vertical, Theme.Space.md)
        .contentShape(Rectangle())
    }
}

/// How much a dose rests on evidence, said out loud rather than left to the rationale text.
/// Deliberately graphite: this is information, not a deficit.
struct EvidenceTag: View {
    let grade: String

    var body: some View {
        Text(grade.uppercased())
            .font(Theme.text(.tick, weight: .semibold))
            .tracking(0.6)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(grade == "none" ? Theme.inkFaint : Theme.inkMuted)
            .background(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(Theme.rule, lineWidth: 1)
            )
    }
}

/// Why this supplement is in the plan, and what that claim rests on.
struct SupplementDetailView: View {
    let supplement: Supplement

    var body: some View {
        Screen(title: supplement.name, subtitle: supplement.timing) {
            // The two lines you actually need standing at the cupboard.
            Panel {
                VStack(alignment: .leading, spacing: Theme.Space.md) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Take").labelStyleSmallCaps()
                        Spacer()
                        EvidenceTag(grade: supplement.evidence)
                    }
                    Text(supplement.take.isEmpty ? supplement.dose : supplement.take)
                        .font(Theme.text(.title, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if !supplement.dose.isEmpty {
                        Text(supplement.dose)
                            .font(Theme.figure(13))
                            .foregroundStyle(Theme.inkMuted)
                    }
                    if !supplement.product.isEmpty {
                        Text(supplement.product)
                            .font(Theme.text(.caption))
                            .foregroundStyle(Theme.inkFaint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if !supplement.cautions.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    RuledHeader(title: "Watch")
                    ForEach(supplement.cautions, id: \.self) { caution in
                        HStack(alignment: .top, spacing: Theme.Space.sm) {
                            Text("—").font(Theme.text(.detail)).foregroundStyle(Theme.inkFaint)
                            Text(caution)
                                .font(Theme.text(.detail))
                                .foregroundStyle(Theme.inkMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                RuledHeader(title: "Why")
                Text(supplement.rationale)
                    .font(Theme.text(.detail))
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                RuledHeader(title: "Sources", trailing: "\(supplement.sources.count)")
                ForEach(supplement.sources, id: \.self) { source in
                    Text(source)
                        .font(Theme.text(.caption))
                        .foregroundStyle(Theme.inkFaint)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 2)
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// The live counterpart to the `Caution —` line, and deliberately the same ink.
///
/// **Not the oxide accent**, though it is the obvious choice for something heat-driven: that
/// colour means heat or deficit and nothing else, and an advisory also fires on pain, phase and
/// ladder state. The label and the position carry the distinction instead — this sits above the
/// permanent caution, because "not today" is the more perishable of the two facts.
///
/// Renders nothing at all when nothing fires, which is the common case.
struct AdvisoryLines: View {
    let reasons: [String]

    var body: some View {
        ForEach(reasons, id: \.self) { reason in
            Text("Not today — \(reason)")
                .font(Theme.text(.caption, weight: .medium))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
    }
}

struct ExerciseLibraryView: View {
    @EnvironmentObject private var plan: PlanStore
    @Query private var sessionLogs: [SessionLog]
    @Query private var setLogs: [SetLog]
    @Query private var painLogs: [PainLog]
    @Query private var progressStates: [ExerciseProgressState]

    /// Shares the Workout tab's switch, so the library never shows gym instructions for a
    /// session the workout screen is describing at home.
    @AppStorage(TrainingLocation.storageKey) private var location: TrainingLocation = .auto

    var body: some View {
        let phaseGymOpen = plan.phase().gymOpen
        let gymOpen = location.gymOpen(phase: phaseGymOpen)
        let sections = plan.plan.librarySections
        // Gathered once for the whole library rather than per row.
        let signals = SessionResolver.daySignals(
            on: .now, plan: plan, logs: sessionLogs, sets: setLogs,
            pain: painLogs, states: progressStates
        )

        Screen(title: "Exercises", subtitle: location.caption(phase: phaseGymOpen)) {
            LocationSwitch(selection: $location, phaseGymOpen: phaseGymOpen)
            ForEach(sections, id: \.title) { section in
                VStack(alignment: .leading, spacing: 0) {
                    RuledHeader(title: section.title, trailing: "\(section.exercises.count)")
                        .padding(.bottom, Theme.Space.sm)
                    ForEach(Array(section.exercises.enumerated()), id: \.element.id) { index, exercise in
                        if index > 0 { RowRule(inset: 0) }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(exercise.name).font(Theme.text(.body, weight: .medium))
                                .foregroundStyle(Theme.ink)
                            Text(exercise.instructions(gymOpen: gymOpen))
                                .font(Theme.text(.caption))
                                .foregroundStyle(Theme.inkFaint)
                                .fixedSize(horizontal: false, vertical: true)
                            AdvisoryLines(
                                reasons: ExerciseAdvisory.reasons(for: exercise, signals: signals)
                            )
                            if !exercise.caution.isEmpty {
                                // Full ink rather than the faint instruction grey, and
                                // deliberately NOT the oxide accent: that colour means heat
                                // or deficit, and a second meaning would break what the body
                                // map reads as.
                                Text("Caution — \(exercise.caution)")
                                    .font(Theme.text(.caption, weight: .medium))
                                    .foregroundStyle(Theme.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.top, 2)
                            }
                        }
                        .padding(.vertical, Theme.Space.md)
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

// swiftlint:enable line_length
