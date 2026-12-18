import SwiftData
import SwiftUI

/// Log something the plan didn't ask for — picked from the catalog, or typed by hand.
///
/// Logging the first set happens right here, on selection: there is no "chosen but not yet
/// logged" intermediate state that a backgrounded app could lose. A custom name requires at
/// least one muscle group so it still reaches the heatmap — an untagged custom exercise
/// would train something the map can never show.
struct AddExerciseSheet: View {
    let session: SessionLog
    let slotTitle: String
    let catalog: [Exercise]
    let bodyGroups: [MuscleGroup]
    /// Library sections in authored order, same source `MoreView`'s library reads. Grouping
    /// is dropped only for a plan exported before schemaVersion 8 (empty `groups`) — same
    /// fallback `Plan.librarySections` uses.
    let groups: [ExerciseGroup]
    /// The day's signals, passed in rather than gathered here: this sheet has no `@Query` of
    /// its own and the screen presenting it already holds the rows.
    var signals = ExerciseAdvisory.DaySignals()

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var showCustom = false
    @State private var customName = ""
    @State private var selectedGroups: Set<String> = []
    @State private var picked: Exercise?
    @State private var weight: Double = 0
    @State private var reps: Int = 8
    @State private var pin = false

    /// Warm-up/cool-down/mobility drills aren't working exercises and don't belong in this
    /// picker — they carry no muscles by design (see `exercises.yaml`'s morning-mobility
    /// note) and would show as a dead entry with nothing to log against.
    ///
    /// Grouped the same way `MoreView`'s library is — authored `groups` order, never
    /// alphabetical — so this picker doesn't dump the whole catalog as one flat list.
    private var resultSections: [Plan.LibrarySection] {
        let pool = catalog.filter { !["mobility", "warmup", "cooldown"].contains($0.pattern) }
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let filtered = trimmed.isEmpty ? pool : pool.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
        guard !groups.isEmpty else {
            return filtered.isEmpty ? [] : [Plan.LibrarySection(title: "Exercises", exercises: filtered)]
        }
        let byGroup = Dictionary(grouping: filtered, by: \.group)
        return groups.compactMap { group in
            guard let members = byGroup[group.id], !members.isEmpty else { return nil }
            return Plan.LibrarySection(title: group.label, exercises: members)
        }
    }

    var body: some View {
        NavigationStack {
            Screen(title: "Add exercise", subtitle: slotTitle) {
                if let picked {
                    loggingForm(for: picked)
                } else if showCustom {
                    customForm
                } else {
                    searchList
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .dismissKeyboardToolbar()
        }
    }

    private var searchList: some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            TextField("Search exercises", text: $query)
                .font(Theme.text(.body))
                .padding(Theme.Space.md)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surface))

            if resultSections.isEmpty {
                Text("No match in the catalog.")
                    .font(Theme.text(.callout))
                    .foregroundStyle(Theme.inkFaint)
            } else {
                ForEach(resultSections, id: \.title) { section in
                    VStack(alignment: .leading, spacing: 0) {
                        RuledHeader(title: section.title)
                            .padding(.bottom, Theme.Space.sm)
                        ForEach(Array(section.exercises.enumerated()), id: \.element.id) { index, exercise in
                            if index > 0 { RowRule(inset: 0) }
                            Button { picked = exercise } label: {
                                Text(exercise.name)
                                    .font(Theme.text(.callout, weight: .medium))
                                    .foregroundStyle(Theme.ink)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, Theme.Space.sm)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            Button("Can't find it — add a custom exercise") { showCustom = true }
                .font(Theme.text(.callout, weight: .semibold))
                .foregroundStyle(Theme.inkMuted)
        }
    }

    private var customForm: some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            TextField("Exercise name", text: $customName)
                .font(Theme.text(.body))
                .padding(Theme.Space.md)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surface))

            RuledHeader(title: "Muscle groups")
            VStack(spacing: 0) {
                ForEach(Array(bodyGroups.enumerated()), id: \.element.id) { index, group in
                    if index > 0 { RowRule(inset: 0) }
                    Button { toggle(group.id) } label: {
                        HStack {
                            Text(group.name).font(Theme.text(.callout)).foregroundStyle(Theme.ink)
                            Spacer()
                            if selectedGroups.contains(group.id) {
                                Image(systemName: "checkmark")
                                    .font(Theme.text(.callout, weight: .bold))
                                    .foregroundStyle(Theme.done)
                            }
                        }
                        .padding(.vertical, Theme.Space.sm)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            InstrumentButton(title: "Next") {
                let name = customName.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty, !selectedGroups.isEmpty else { return }
                let muscles = bodyGroups.filter { selectedGroups.contains($0.id) }.compactMap(\.members.first)
                let created = LogStore.addCustomExercise(name: name, muscles: muscles, in: context)
                picked = created.asExercise
            }
            .disabled(customName.trimmingCharacters(in: .whitespaces).isEmpty || selectedGroups.isEmpty)
        }
    }

    private func loggingForm(for exercise: Exercise) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            Text(exercise.name)
                .font(Theme.text(.heading, weight: .semibold))
                .foregroundStyle(Theme.ink)
            if !exercise.muscles.isEmpty {
                Text(exercise.muscles.joined(separator: ", "))
                    .font(Theme.text(.detail))
                    .foregroundStyle(Theme.inkFaint)
            }

            // A picker that offers a movement without today's reason against it is worse than
            // one that omits it. It still logs exactly the same — this never gates the form.
            AdvisoryLines(reasons: ExerciseAdvisory.reasons(for: exercise, signals: signals))

            HStack(spacing: Theme.Space.md) {
                Stepper2(
                    label: "lb",
                    value: Text(weight > 0 ? ExerciseBlock.formatWeight(weight) : "BW")
                        .font(Theme.figure(20, weight: .semibold)),
                    onDown: { weight = max(0, weight - 5) },
                    onUp: { weight += 5 }
                )
                Stepper2(
                    label: "reps",
                    value: Text("\(reps)").font(Theme.figure(20, weight: .semibold)),
                    onDown: { reps = max(1, reps - 1) },
                    onUp: { reps += 1 }
                )
            }

            Toggle("Pin to \(slotTitle)", isOn: $pin)
                .font(Theme.text(.callout, weight: .medium))
                .tint(Theme.done)

            InstrumentButton(title: "Log", systemImage: "checkmark") {
                LogStore.addSet(to: session, exercise: exercise, weight: weight, reps: reps, in: context)
                if pin {
                    LogStore.pin(exerciseID: exercise.id, exerciseName: exercise.name, toSlot: slotTitle, in: context)
                }
                dismiss()
            }
        }
    }

    private func toggle(_ id: String) {
        if selectedGroups.contains(id) { selectedGroups.remove(id) } else { selectedGroups.insert(id) }
    }
}
