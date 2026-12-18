import PhotosUI
import SwiftData
import SwiftUI

/// Photograph a meal, say what a photo can't show, and get macros back.
///
/// The estimate is a first draft and the screen is built to say so: the item breakdown is
/// always visible, every number is a field rather than a label, and adding detail and
/// asking again is a first-class action rather than a retry. A number nobody can argue with
/// is a number that stops being trusted.
///
/// The AI half is optional throughout. With no key, no signal, or a model that refuses, the
/// same screen is a manual entry form — which is the only reason it's safe to depend on.
struct MealLogView: View {
    /// The row being edited, or nil when this is a new meal.
    var existing: MealLog?
    var slot: String
    var plannedMeal: Meal?

    @EnvironmentObject private var plan: PlanStore
    @EnvironmentObject private var ai: AISettings
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @Query private var allMeals: [MealLog]
    @Query private var allTicks: [MealTick]
    @Query private var sessionLogs: [SessionLog]
    @Query private var setLogs: [SetLog]
    @Query private var customExercises: [CustomExercise]
    @Query private var scaleReadings: [ScaleReading]

    @State private var image: UIImage?
    @State private var note = ""
    @State private var addedDetail = ""
    @State private var estimate = MealEstimate.empty
    /// The model's untouched answer, kept beside the editable one. The pair is the record.
    @State private var original: MealEstimate?
    @State private var edited = false
    /// Set only when the chain fell through to a model other than the one asked for.
    @State private var answeredBy = ""
    @State private var status = Status.idle
    @State private var pickerItem: PhotosPickerItem?
    @State private var showingCamera = false
    @State private var confirmingDelete = false
    /// The past meal this one was copied from, when it was copied rather than estimated.
    ///
    /// Held rather than derived because the copy is what the row's provenance is: the
    /// numbers are a model's, but not from a call made today, and `source` has to say so.
    @State private var repeatedFrom: MealLog?
    /// Where this row's numbers came from — `MealLog.source`, held across the edit.
    ///
    /// Loaded from the row rather than re-derived at save time, because "a model produced
    /// these" and "a model was asked for these today" stop being the same statement once a
    /// meal can be copied, and only the row itself remembers which it was.
    @State private var provenance = ""
    /// The past meals a repeat could be drawn from, rebuilt only when the rows change.
    ///
    /// Building one of these decodes a row's stored estimate, and the list is re-ranked on
    /// every keystroke in the note field — the ranking is cheap to repeat and this is not.
    @State private var repeatCandidates: [MealSimilarity.Candidate] = []

    private enum Status: Equatable {
        case idle, working
        case failed(String)
    }

    var body: some View {
        // A keyboard's own toolbar (the Done button in dismissKeyboardToolbar) only attaches
        // when a NavigationStack is present — without one, iOS silently drops it.
        NavigationStack {
            Screen(title: existing == nil ? "Log meal" : "Meal", subtitle: subtitle) {
                photoSection
                noteSection
                repeatSection
                if !estimate.items.isEmpty || estimate.nutrients.kcal > 0 { breakdown }
                sharingSection
                macros
                if hasEstimate { refineSection }
                actions
            }
            .toolbar(.hidden, for: .navigationBar)
            .dismissKeyboardToolbar()
        }
        .onAppear(perform: load)
        .onChange(of: allMeals, initial: true) { _, rows in
            repeatCandidates = LogStore.repeatCandidates(from: rows, before: existing?.date ?? .now)
        }
        .sheet(isPresented: $showingCamera) {
            CameraPicker { picked in
                image = picked
                // A fresh photo invalidates the old numbers rather than adding to them.
                if hasEstimate { status = .idle }
            }
            .ignoresSafeArea()
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let loaded = UIImage(data: data) {
                    image = loaded
                }
            }
        }
        .confirmationDialog(
            "Delete this meal log?", isPresented: $confirmingDelete, titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let existing {
                    context.delete(existing)
                    try? context.save()
                }
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The macros and the original estimate both go. The day's totals are recalculated without them.")
        }
    }

    private var subtitle: String {
        if let plannedMeal { return "\(slot) · planned: \(plannedMeal.name)" }
        return slot
    }

    private var hasEstimate: Bool { !estimate.items.isEmpty || estimate.nutrients.kcal > 0 }

    // MARK: - Photo

    private var photoSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            RuledHeader(title: "Photo")

            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity)
                    .frame(height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))

                Text("Sent to be read, then discarded. Nothing is stored on the phone.")
                    .font(Theme.text(.caption))
                    .foregroundStyle(Theme.inkFaint)
            } else if !estimate.described.isEmpty {
                // What the photo left behind. Not an error state and not a placeholder for
                // a missing image — it's the record, and it's the thing a second estimate
                // will actually be working from.
                Panel {
                    VStack(alignment: .leading, spacing: Theme.Space.sm) {
                        Text("What was seen").labelStyleSmallCaps()
                        Text(estimate.described)
                            .font(Theme.text(.body))
                            .foregroundStyle(Theme.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            HStack(spacing: Theme.Space.md) {
                InstrumentButton(title: image == nil ? "Camera" : "Retake", systemImage: "camera", filled: false) {
                    showingCamera = true
                }
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    HStack(spacing: Theme.Space.sm) {
                        Image(systemName: "photo.on.rectangle")
                            .font(Theme.text(.callout, weight: .bold))
                        Text("Library").font(Theme.text(.body, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .foregroundStyle(Theme.done)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Theme.done.opacity(0.5), lineWidth: 1.5)
                    )
                }
            }
        }
    }

    // MARK: - Note

    private var noteSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            RuledHeader(title: "What's in it")
            Text("Oil, portion, anything hidden — this is what a photo can't show.")
                .font(Theme.text(.caption))
                .foregroundStyle(Theme.inkFaint)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $note)
                .font(Theme.text(.body))
                .foregroundStyle(Theme.ink)
                .scrollContentBackground(.hidden)
                .frame(height: 80)
                .padding(Theme.Space.sm)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Theme.rule, lineWidth: 1)
                )
        }
    }

    // MARK: - Eaten before

    /// Everything written down about this meal so far — what a past one is matched against.
    private var writtenSoFar: String {
        [note, addedDetail].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Past meals worth offering as a repeat. Ranked in memory from the rows the screen
    /// already holds, never fetched — this is read on every render.
    private var repeats: [MealLog] {
        // The row being edited can't be here: `repeatCandidates` is built strictly before
        // its own date, so it excludes itself.
        let byID = Dictionary(allMeals.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return MealSimilarity
            .rank(query: writtenSoFar, slot: slot, in: repeatCandidates)
            .compactMap { byID[$0.id] }
    }

    /// The one that earns its keep: most days are repeats, and a plate eaten before has
    /// already been estimated, corrected and paid for.
    ///
    /// It appears only once something is typed and only while there are no numbers yet —
    /// suggesting a copy over an estimate that already exists is noise, and an empty note
    /// would match everything equally.
    @ViewBuilder
    private var repeatSection: some View {
        if let repeatedFrom {
            Panel {
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    Text("Copied").labelStyleSmallCaps()
                    Text(copiedCaption(repeatedFrom))
                        .font(Theme.text(.detail))
                        .foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    InstrumentButton(title: "Not this one", systemImage: "xmark", filled: false) {
                        clearCopy()
                    }
                }
            }
        } else if !repeats.isEmpty, !hasEstimate {
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                RuledHeader(title: "Eaten before")
                Text("Same plate, already worked out. Tap one to log it again — no photo, no call.")
                    .font(Theme.text(.caption))
                    .foregroundStyle(Theme.inkFaint)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(Array(repeats.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { RowRule(inset: 0) }
                    Button {
                        apply(row)
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.md) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(label(for: row))
                                    .font(Theme.text(.body, weight: .medium))
                                    .foregroundStyle(Theme.ink)
                                    .multilineTextAlignment(.leading)
                                Text(caption(for: row))
                                    .font(Theme.text(.caption))
                                    .foregroundStyle(Theme.inkFaint)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.uturn.backward")
                                .font(Theme.text(.callout, weight: .bold))
                                .foregroundStyle(Theme.done)
                        }
                        .padding(.vertical, Theme.Space.sm)
                        .frame(minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func copiedCaption(_ row: MealLog) -> String {
        "From \(PlanDates.relativeDayLabel(row.date))'s \(row.slot). Nothing was sent — the "
            + "numbers are the ones already agreed that day. Change anything that was different."
    }

    private func caption(for row: MealLog) -> String {
        "\(PlanDates.relativeDayLabel(row.date)) · \(row.slot) · \(row.nutrients.macroSummary)"
    }

    /// What to call a past meal: what the model saw, else what was typed, else the slot.
    private func label(for row: MealLog) -> String {
        [row.storedEstimate?.described ?? "", row.note, row.slot].first { !$0.isEmpty } ?? row.slot
    }

    /// Take a past meal's numbers wholesale. No API call — that is the whole point.
    private func apply(_ row: MealLog) {
        estimate = MealEstimate(
            items: row.loggedItems,
            nutrients: row.nutrients,
            confidence: MealEstimate.Confidence(rawValue: row.confidence) ?? .low,
            described: row.storedEstimate?.described ?? "",
            sharedWith: row.storedEstimate?.sharedWith ?? 1,
            share: row.storedEstimate?.share ?? 1,
            dish: row.storedEstimate?.dish ?? .zero
        )
        // The copied row's own original travels with it, so the pair — what a model once
        // said, and what this person corrected it to — survives the copy.
        original = row.storedEstimate
        // Not a correction on *this* row, whatever the source row was — see
        // `MealProvenance.copyIsACorrection` for what copying the flag would do.
        edited = MealProvenance.copyIsACorrection
        if note.isEmpty { note = row.note }
        addedDetail = ""
        answeredBy = ""
        status = .idle
        repeatedFrom = row
        provenance = MealProvenance.forCopy(of: row.source)
    }

    /// Undo a copy. Without it the only way out of the wrong repeat is an API call or
    /// closing the sheet, and the list it came from is gone as soon as it's tapped.
    private func clearCopy() {
        // The sharing survives. It was a statement about tonight's table, not about the row
        // that got copied, and undoing the copy is not undoing the table.
        let sharedWith = estimate.sharedWith
        let share = estimate.share
        estimate = .empty
        estimate.sharedWith = sharedWith
        estimate.share = share
        original = nil
        edited = false
        repeatedFrom = nil
        provenance = existing?.source ?? ""
        status = .idle
    }

    // MARK: - Breakdown

    private var breakdown: some View {
        VStack(alignment: .leading, spacing: 0) {
            RuledHeader(title: "Breakdown", trailing: estimate.confidence.rawValue)
                .padding(.bottom, Theme.Space.sm)

            Text(estimate.confidence.caption)
                .font(Theme.text(.caption))
                .foregroundStyle(Theme.inkFaint)
                .padding(.bottom, Theme.Space.sm)

            ForEach(Array(estimate.items.enumerated()), id: \.offset) { index, item in
                if index > 0 { RowRule(inset: 0) }
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(Theme.text(.body, weight: .medium))
                            .foregroundStyle(Theme.ink)
                        Text(item.portion)
                            .font(Theme.text(.caption))
                            .foregroundStyle(Theme.inkFaint)
                    }
                    Spacer()
                    Text("\(item.kcal) kcal · \(item.proteinG) g")
                        .font(Theme.figure(12))
                        .foregroundStyle(Theme.inkMuted)
                }
                .padding(.vertical, Theme.Space.md)
            }

            if !estimate.uncertainty.isEmpty {
                Text(estimate.uncertainty)
                    .font(Theme.text(.detail))
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Theme.Space.md)
            }

            if !answeredBy.isEmpty {
                Text("answered by \(answeredBy)")
                    .font(Theme.text(.tick))
                    .foregroundStyle(Theme.inkFaint)
                    .padding(.top, Theme.Space.sm)
            }
        }
    }

    // MARK: - Sharing

    /// "A plate photographed at a table isn't one person's food."
    ///
    /// The stepper changes what the model is asked to measure, so it belongs above the
    /// numbers rather than beside them: at more than one person it is estimating the whole
    /// dish, and the divide happens here where it is a figure that can be dragged.
    private var sharingSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            RuledHeader(
                title: "Sharing",
                trailing: estimate.isShared ? "\(estimate.sharedWith) people" : nil
            )
            Text(
                estimate.isShared
                    ? "The numbers below are the whole dish. Only your share counts against the day."
                    : "Splitting a dish? The estimate becomes the whole plate, and you take a part of it."
            )
            .font(Theme.text(.caption))
            .foregroundStyle(Theme.inkFaint)
            .fixedSize(horizontal: false, vertical: true)

            Stepper(value: sharedWithBinding, in: 1...MealShare.maxPeople) {
                Text(estimate.sharedWith == 1 ? "Just me" : "Split \(estimate.sharedWith) ways")
                    .font(Theme.text(.rowTitle))
                    .foregroundStyle(Theme.ink)
            }
            .frame(minHeight: 44)

            if estimate.isShared {
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    HStack {
                        Text("Your share").font(Theme.text(.rowTitle)).foregroundStyle(Theme.ink)
                        Spacer()
                        Text("\(Int((estimate.share * 100).rounded()))%")
                            .font(Theme.figure(17, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                    }
                    // Even is the default and almost never quite right, which is the whole
                    // reason this is a slider and not a division.
                    Slider(value: shareBinding, in: MealShare.minimumShare...1)
                        .tint(Theme.done)
                        .frame(minHeight: 44)
                }

                Panel {
                    VStack(alignment: .leading, spacing: Theme.Space.sm) {
                        Text("Counts against today").labelStyleSmallCaps()
                        Text(estimate.nutrients.macroSummary)
                            .font(Theme.text(.body))
                            .foregroundStyle(Theme.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Whole dish: \(estimate.dish.macroSummary)")
                            .font(Theme.text(.caption))
                            .foregroundStyle(Theme.inkFaint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// Changing the number of people re-divides, and moving off 1 promotes whatever is on
    /// screen to being the whole dish — the figure the person was looking at was the plate.
    private var sharedWithBinding: Binding<Int> {
        Binding(
            get: { estimate.sharedWith },
            set: { people in
                guard people != estimate.sharedWith else { return }
                if people > 1 {
                    if !estimate.isShared { estimate.dish = estimate.nutrients }
                    estimate.sharedWith = people
                    estimate.share = MealShare.even(among: people)
                } else {
                    // Back to one plate: the dish is the meal again, undivided.
                    estimate.nutrients = estimate.dish.isEmpty ? estimate.nutrients : estimate.dish
                    estimate.sharedWith = 1
                    estimate.share = 1
                    estimate.dish = .zero
                }
                redivide()
            }
        )
    }

    private var shareBinding: Binding<Double> {
        Binding(
            get: { estimate.share },
            set: { fraction in
                estimate.share = MealShare.fraction(fraction)
                redivide()
                // Deliberately not `edited`. That flag means a *number the model produced*
                // was corrected, and both `priorMeals` and `MealSimilarity.editedBonus` read
                // it as evidence — a share states a fact about the table the model was never
                // asked about. The stepper above changes the day's contribution just as much
                // and doesn't set it either.
            }
        )
    }

    /// Recompute what actually counts against the day. The dish is the truth while a meal is
    /// shared; `nutrients` is always the part of it this person ate.
    private func redivide() {
        guard estimate.isShared else { return }
        estimate.nutrients = MealShare.portion(of: estimate.dish, share: estimate.share)
    }

    // MARK: - Macros

    private var macros: some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            RuledHeader(
                title: estimate.isShared ? "Whole dish" : "Macros",
                trailing: edited ? "edited" : nil
            )
            Text("Every one of these is editable. The estimate is a first draft.")
                .font(Theme.text(.caption))
                .foregroundStyle(Theme.inkFaint)

            VStack(spacing: 0) {
                field("Calories", "kcal", value: plate(\.kcal))
                RowRule(inset: 0)
                field("Protein", "g", value: plate(\.macros.protein))
                RowRule(inset: 0)
                field("Carbs", "g", value: plate(\.macros.carbs))
                RowRule(inset: 0)
                field("Fat", "g", value: plate(\.macros.fat))
                RowRule(inset: 0)
                // Calcium sits under the same heading but is not one of the three above:
                // the plan tracks it for the bone density, not as part of the energy budget.
                field("Calcium", "mg", value: plate(\.calciumMg))
            }
        }
    }

    /// One editable figure of whatever is being typed about — the meal when it was one
    /// person's, the whole dish when it wasn't.
    ///
    /// A shared meal's fields have to edit the dish rather than the share: the share is a
    /// division of the dish, so typing into it would be overwritten by the next drag of the
    /// slider, and the two would disagree about what the plate held.
    private func plate(_ key: WritableKeyPath<Nutrients, Int>) -> Binding<Int> {
        Binding(
            get: { estimate.plate[keyPath: key] },
            set: { value in
                if estimate.isShared {
                    estimate.dish[keyPath: key] = value
                    redivide()
                } else {
                    estimate.nutrients[keyPath: key] = value
                }
            }
        )
    }

    /// One editable number. Marks the row hand-corrected the moment it changes, because
    /// that flag is what makes this meal worth showing the model as an example next time.
    private func field(_ title: String, _ unit: String, value: Binding<Int>) -> some View {
        HStack {
            Text(title).font(Theme.text(.rowTitle)).foregroundStyle(Theme.ink)
            Spacer()
            TextField("0", value: Binding(
                get: { value.wrappedValue },
                set: { newValue in
                    guard newValue != value.wrappedValue else { return }
                    value.wrappedValue = max(0, newValue)
                    edited = true
                }
            ), format: .number)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .font(Theme.figure(17, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .frame(width: 80)
            Text(unit)
                .font(Theme.text(.micro))
                .foregroundStyle(Theme.inkFaint)
                .frame(width: 28, alignment: .leading)
        }
        .padding(.vertical, Theme.Space.md)
    }

    // MARK: - Refine

    /// Adding detail and asking again, with the correction carried along.
    ///
    /// This is the loop the whole screen exists for: the first answer names what it
    /// couldn't see, you tell it, and the numbers move. Corrections already made by hand
    /// travel with the request so the model works around them instead of overwriting them.
    private var refineSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            RuledHeader(title: "Add detail")
            Text("Something it got wrong or couldn't see. It keeps your corrections.")
                .font(Theme.text(.caption))
                .foregroundStyle(Theme.inkFaint)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Two rotis, not three. Cooked in ghee.", text: $addedDetail, axis: .vertical)
                .font(Theme.text(.body))
                .foregroundStyle(Theme.ink)
                .lineLimit(2...4)
                .padding(Theme.Space.sm)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Theme.rule, lineWidth: 1)
                )

            if ai.hasKey {
                InstrumentButton(title: "Re-estimate", systemImage: "arrow.clockwise", filled: false) {
                    Task { await estimateNow() }
                }
                .disabled(status == .working)
            }
        }
    }

    // MARK: - Actions

    private var actions: some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            if status == .working {
                HStack(spacing: Theme.Space.sm) {
                    ProgressView().tint(Theme.inkMuted)
                    Text("Asking \(ai.model)…")
                        .font(Theme.text(.detail))
                        .foregroundStyle(Theme.inkFaint)
                }
            }

            if case .failed(let message) = status {
                // Failure is a normal state, not something to hide: the numbers are still
                // typeable and the meal is still loggable.
                Panel {
                    VStack(alignment: .leading, spacing: Theme.Space.sm) {
                        Text("Estimate failed").font(Theme.text(.body, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                        Text(message)
                            .font(Theme.text(.detail))
                            .foregroundStyle(Theme.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Type the numbers in and save — nothing is lost.")
                            .font(Theme.text(.caption))
                            .foregroundStyle(Theme.inkFaint)
                    }
                }
            }

            if ai.hasKey && !hasEstimate {
                InstrumentButton(title: "Estimate macros", systemImage: "sparkles") {
                    Task { await estimateNow() }
                }
                .disabled(status == .working)
            } else if !ai.hasKey {
                Text("No OpenRouter key — More → AI. Typing the numbers works the same.")
                    .font(Theme.text(.caption))
                    .foregroundStyle(Theme.inkFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }

            InstrumentButton(title: existing == nil ? "Save meal" : "Save changes", systemImage: "checkmark") {
                save()
            }

            // Deleting asks first. This row is the user's own corrected macros sitting
            // beside the model's original answer — "the pair is the record" — and the logs
            // are the only copy of it. The button is also the same full-width shape as
            // "Save changes" directly above, so the two differ by their label alone.
            if existing != nil {
                InstrumentButton(title: "Delete", systemImage: "trash", filled: false) {
                    confirmingDelete = true
                }
            }
        }
    }

    // MARK: - Work

    private func load() {
        guard let existing, !hasEstimate else { return }
        note = existing.note
        edited = existing.edited
        provenance = existing.source
        estimate = MealEstimate(
            items: decodeItems(existing.itemsJSON),
            nutrients: existing.nutrients,
            confidence: MealEstimate.Confidence(rawValue: existing.confidence) ?? .low
        )
        original = existing.storedEstimate
        // The description comes back with the original estimate; the photo doesn't come
        // back at all, which is the point.
        estimate.described = original?.described ?? ""
        // So does how the plate was shared, which the model never produced and which the
        // row's five columns can't hold — they hold the share, which is the half that counts.
        // A record claiming a split with no dish behind it has nothing to divide, so it is
        // ignored rather than shown as a share of zero.
        if let stored = original, stored.isShared, !stored.dish.isEmpty {
            estimate.sharedWith = stored.sharedWith
            estimate.share = stored.share
            estimate.dish = stored.dish
        }
    }

    private func estimateNow() async {
        guard let client = ai.client(vision: true) else {
            status = .failed(OpenRouterError.missingKey.localizedDescription)
            return
        }
        status = .working

        let images = image.flatMap { MealPhoto.prepareForUpload($0) }.map { [$0] } ?? []
        let revision = MealProvenance.revises(provenance: provenance, hasEstimate: hasEstimate)
            ? MealEstimator.Revision(
                previous: original ?? estimate,
                corrected: edited ? estimate : nil,
                addedDetail: addedDetail
            )
            : nil
        // The added detail is folded into the note so the next pass — and the export —
        // carry everything that was said about this meal, not just the last sentence.
        let fullNote = [note, addedDetail].filter { !$0.isEmpty }.joined(separator: " ")

        do {
            let reply = try await client.complete(
                messages: MealEstimator.messages(
                    note: fullNote, images: images, context: estimatorContext, revision: revision
                ),
                schema: MealEstimator.schema,
                as: MealEstimate.self
            )
            let answered = MealShare.applying(
                reply.value, sharedWith: estimate.sharedWith, share: estimate.share
            )
            estimate = answered
            original = answered
            answeredBy = reply.fellBack ? reply.model : ""
            note = fullNote
            addedDetail = ""
            // A fresh answer supersedes the corrections it was given, so the row is the
            // model's again until the next hand edit.
            edited = false
            // And it is no longer a copy of an older meal: this row's numbers came from a
            // call made now, which is what `source` has to say.
            repeatedFrom = nil
            provenance = "ai"
            status = .idle
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    /// The day as it actually stands, with any session the rotation rolled in — same seam
    /// `TodayView` reads, so a rolled session's kind counts toward the energy estimate here
    /// too rather than only on the timeline.
    private var effectiveSlots: [Slot] {
        SessionResolver.effectiveSlots(
            on: .now, plan: plan, logs: sessionLogs, sets: setLogs, customExercises: customExercises
        )
    }

    private var estimatorContext: MealEstimator.Context {
        let targets = plan.targets(
            readings: scaleReadings,
            sessionKinds: effectiveSlots.filter(\.creditsExposure).map(\.kind)
        )
        // Ticks count here too: what's already been eaten shapes a portion estimate, and a
        // day that reads as empty because breakfast was ticked rather than logged skews it.
        let today = LogStore.dayNutrients(
            logs: allMeals, ticks: allTicks, planned: plan.meals(on: .now), on: .now
        )
        return MealEstimator.Context(
            targets: targets.nutrients,
            slot: slot,
            plannedMeal: plannedMeal.map { "\($0.name) — \($0.items.joined(separator: ", "))" } ?? "",
            eatenSoFar: today.total,
            priorMeals: priorMealLines,
            sharedWith: estimate.sharedWith
        )
    }

    /// The examples of this person's own portions that go into the prompt.
    ///
    /// Two questions, asked in that order. What looks like *this* plate comes first —
    /// nothing beats the same dish estimated before — and what was eaten in this slot fills
    /// in behind it, because a slot's portions are still evidence when the dish is new.
    /// Deduplicated, since a repeated dinner answers both.
    private var priorMealLines: [String] {
        let before = existing?.date ?? .now
        let bySlot = LogStore.priorMeals(slot: slot, before: before, in: context)
        var seen = Set([existing?.id].compactMap { $0 })
        var lines: [String] = []
        for row in repeats + bySlot where !seen.contains(row.id) {
            seen.insert(row.id)
            // The model's own description of a past meal beats the note, and both beat the
            // slot name — "a bowl of dal with two rotis" is a portion reference, "dinner"
            // isn't. This is the only place the description earns its keep beyond the audit
            // trail, and it's the reason it's worth asking for.
            lines.append("\(label(for: row)): \(row.nutrients.macroSummary)")
            if lines.count == 4 { break }
        }
        return lines
    }

    private func save() {
        let row = existing ?? MealLog(dayKey: PlanDates.isoDay.string(from: .now), slot: slot)
        if existing == nil { context.insert(row) }

        row.mealID = plannedMeal?.id ?? row.mealID
        row.note = [note, addedDetail].filter { !$0.isEmpty }.joined(separator: " ")
        row.nutrients = estimate.nutrients
        row.confidence = estimate.confidence.rawValue
        row.edited = edited
        row.itemsJSON = encode(estimate.items)
        // The stored record is the model's untouched answer *plus* the facts about the
        // plate no model produces — how many ways it was split, and what the whole dish
        // came to. Without them a reopened shared meal is a divided number with nothing to
        // divide, and the total that made it checkable is gone.
        let record = MealShare.record(for: estimate, original: original)
        // The last clause is the un-share: a row that *was* shared has to be rewritten even
        // when it is hand-edited, or the stripped record never reaches the store.
        if let record,
           row.estimateJSON.isEmpty || !edited || estimate.isShared || original?.isShared == true {
            row.estimateJSON = encode(record)
        }
        // Three provenances, not two, and the held one wins wherever there is one. A copied
        // meal's numbers came from a model but not from a call made for this row, and
        // "is there a stored estimate" can no longer tell the three apart at all — a shared
        // meal typed in by hand stores one so the dish survives, and nothing asked a model.
        row.source = provenance.isEmpty ? (original == nil ? "manual" : "ai") : provenance
        switch row.source {
        case MealLog.repeatSource:
            // Only on a fresh copy: an edit to an already-saved one must not blank the
            // model already named on it.
            if let repeatedFrom { row.modelID = repeatedFrom.modelID }
        case "ai":
            // The model that actually answered, not the one that was asked — the audit
            // trail is worthless if it names a model that refused.
            row.modelID = answeredBy.isEmpty ? ai.model : answeredBy
        default:
            row.modelID = ""
        }

        // The photo is deliberately not saved. It was downscaled, sent, answered and is now
        // finished with; `described` in the estimate is what the row keeps.
        try? context.save()
        dismiss()
    }

    // MARK: - JSON helpers

    private func encode<T: Encodable>(_ value: T) -> String {
        guard let data = try? JSONEncoder().encode(value) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private func decodeItems(_ json: String) -> [MealEstimate.Item] {
        guard !json.isEmpty, let data = json.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([MealEstimate.Item].self, from: data)) ?? []
    }
}
