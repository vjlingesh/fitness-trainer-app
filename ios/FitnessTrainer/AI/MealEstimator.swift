import Foundation

/// What the model came back with for one meal.
///
/// The breakdown is not decoration. A single kcal number nobody can argue with is a number
/// that stops being trusted the first time it's obviously wrong; the item list is what
/// makes the total checkable, and what tells you which line to correct.
struct MealEstimate: Codable, Equatable {
    var items: [Item]
    /// Everything the meal is worth, as the one type the rest of the app speaks.
    ///
    /// The wire format stays flat — `kcal`, `proteinG`, `carbsG` and so on at the top level
    /// — because a small free model handles a flat object far more reliably than a nested
    /// one, and the schema is a request rather than a guarantee. The flattening lives in
    /// this file's `Codable` conformance so nothing above it has to care.
    var nutrients: Nutrients
    var confidence: Confidence
    /// What the model couldn't see — the reason to type more detail and ask again.
    var uncertainty: String
    /// What was on the plate, in a sentence.
    ///
    /// This is what the photo leaves behind. The image itself is never stored — it exists
    /// for the length of one estimate and is gone — so without this a row three months old
    /// is a column of numbers with nothing to check them against. It's also what a later
    /// re-estimate has to work from once the picture is unavailable, and what makes a past
    /// meal recognisable when it's offered back as an example of this person's portions.
    var described = ""

    /// How many people the photographed dish was split between, this one included.
    ///
    /// 1 means a plate that was one person's, which is every meal until it isn't. The three
    /// fields below never come from the model — nothing in a photograph says how many forks
    /// reached into it — but they live here rather than on `MealLog` because this type is
    /// the growable one: it is stored as JSON in a text column precisely so it can gain a
    /// field without a store migration.
    var sharedWith = 1
    /// This person's part of the dish, 0...1. Defaults to an even split and is meant to be
    /// dragged off it, because portions at a table are never actually equal.
    var share = 1.0
    /// The whole dish as estimated, before it was divided.
    ///
    /// `.zero` means the meal wasn't shared. Kept beside the share rather than instead of
    /// it, because only the share counts against the day and only the total makes the
    /// estimate checkable later — a divided number on its own can't be argued with.
    var dish = Nutrients.zero

    /// Whether this plate was split with anybody.
    var isShared: Bool { sharedWith > 1 }

    /// What was on the table, as opposed to what this person ate off it.
    ///
    /// One definition, because two things need it and they were briefly disagreeing: the
    /// macro fields edit the plate, and a re-estimate has to tell the model what it said
    /// about the plate. Quoting the share back to a model that answered about the whole dish
    /// is how a second estimate comes back a third of the size of the first.
    var plate: Nutrients { isShared ? dish : nutrients }

    struct Item: Codable, Equatable, Identifiable {
        var name: String
        var portion: String
        var kcal: Int
        var proteinG: Int

        var id: String { "\(name)-\(portion)" }
    }

    enum Confidence: String, Codable, Equatable, CaseIterable {
        case low, medium, high

        /// Said plainly, because "medium" on its own invites more faith than it deserves.
        var caption: String {
            switch self {
            case .low: return "Rough guess — check it"
            case .medium: return "Reasonable estimate"
            case .high: return "Confident"
            }
        }
    }

    static let empty = MealEstimate(
        items: [], kcal: 0, proteinG: 0, carbsG: 0, fatG: 0, calciumMg: 0,
        confidence: .low, uncertainty: ""
    )

    /// Decode whatever arrived, filling in whatever didn't.
    ///
    /// Two reasons this isn't the synthesised version. Free models drop fields — a schema is
    /// a request, not a guarantee, and losing an entire estimate because `calciumMg` is
    /// missing helps nobody when the kcal figure is right there. And rows written before
    /// `described` existed have to keep decoding: the estimate is stored as JSON in a text
    /// column precisely so it can grow without a store migration, which only works if a
    /// missing key is survivable.
    init(
        items: [Item] = [], nutrients: Nutrients = .zero, confidence: Confidence = .low,
        uncertainty: String = "", described: String = "",
        sharedWith: Int = 1, share: Double = 1, dish: Nutrients = .zero
    ) {
        self.items = items
        self.nutrients = nutrients
        self.confidence = confidence
        self.uncertainty = uncertainty
        self.described = described
        self.sharedWith = sharedWith
        self.share = share
        self.dish = dish
    }

    init(
        items: [Item] = [], kcal: Int = 0, proteinG: Int = 0, carbsG: Int = 0, fatG: Int = 0,
        calciumMg: Int = 0, confidence: Confidence = .low, uncertainty: String = "",
        described: String = ""
    ) {
        self.init(
            items: items,
            nutrients: Nutrients(
                kcal: kcal, protein: proteinG, carbs: carbsG, fat: fatG, calciumMg: calciumMg
            ),
            confidence: confidence,
            uncertainty: uncertainty,
            described: described
        )
    }

    private enum CodingKeys: String, CodingKey {
        case items, kcal, proteinG, carbsG, fatG, calciumMg, confidence, uncertainty, described
        case sharedWith, share, dish
    }

    // The flat names, forwarding to `nutrients`. These are the vocabulary of the wire format
    // and of the store's columns, so they earn their place at the edges — but `nutrients` is
    // what to reach for anywhere that adds, compares or displays a whole meal.
    var kcal: Int {
        get { nutrients.kcal }
        set { nutrients.kcal = newValue }
    }

    var proteinG: Int {
        get { nutrients.macros.protein }
        set { nutrients.macros.protein = newValue }
    }

    var carbsG: Int {
        get { nutrients.macros.carbs }
        set { nutrients.macros.carbs = newValue }
    }

    var fatG: Int {
        get { nutrients.macros.fat }
        set { nutrients.macros.fat = newValue }
    }

    var calciumMg: Int {
        get { nutrients.micros[Nutrients.calcium] }
        set { nutrients.micros.amounts[Nutrients.calcium] = newValue }
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // An unreadable item list shouldn't cost the totals, which is the half that matters.
        items = (try? values.decode([Item].self, forKey: .items)) ?? []
        nutrients = Nutrients(
            kcal: try values.decodeIfPresent(Int.self, forKey: .kcal) ?? 0,
            protein: try values.decodeIfPresent(Int.self, forKey: .proteinG) ?? 0,
            carbs: try values.decodeIfPresent(Int.self, forKey: .carbsG) ?? 0,
            fat: try values.decodeIfPresent(Int.self, forKey: .fatG) ?? 0,
            calciumMg: try values.decodeIfPresent(Int.self, forKey: .calciumMg) ?? 0
        )
        confidence = try values.decodeIfPresent(Confidence.self, forKey: .confidence) ?? .low
        uncertainty = try values.decodeIfPresent(String.self, forKey: .uncertainty) ?? ""
        described = try values.decodeIfPresent(String.self, forKey: .described) ?? ""
        // Absent on every row written before shared meals existed, and on every reply — the
        // model is never asked for these and would be guessing if it were.
        sharedWith = try values.decodeIfPresent(Int.self, forKey: .sharedWith) ?? 1
        share = try values.decodeIfPresent(Double.self, forKey: .share) ?? 1
        dish = try values.decodeIfPresent(Nutrients.self, forKey: .dish) ?? .zero
    }

    /// Encoded flat, matching what the model is asked for and what older rows already hold.
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(items, forKey: .items)
        try values.encode(nutrients.kcal, forKey: .kcal)
        try values.encode(nutrients.macros.protein, forKey: .proteinG)
        try values.encode(nutrients.macros.carbs, forKey: .carbsG)
        try values.encode(nutrients.macros.fat, forKey: .fatG)
        try values.encode(nutrients.calciumMg, forKey: .calciumMg)
        try values.encode(confidence, forKey: .confidence)
        try values.encode(uncertainty, forKey: .uncertainty)
        try values.encode(described, forKey: .described)
        // Written only when they say something. A `sharedWith: 1` on every meal ever logged
        // is three keys of noise in the record and in the log export.
        if isShared {
            try values.encode(sharedWith, forKey: .sharedWith)
            try values.encode(share, forKey: .share)
            try values.encode(dish, forKey: .dish)
        }
    }
}

/// Turns a photo, a note and the day's context into a `MealEstimate`.
///
/// Pure: the caller hands it everything, including the prior estimate when this is a
/// second pass. Nothing here reaches for SwiftData or the clock.
enum MealEstimator {

    /// Everything about the day that changes the answer.
    struct Context: Equatable {
        var targets: Nutrients
        /// breakfast | lunch | dinner | snack — portion norms differ sharply by slot.
        var slot: String
        /// The planned meal this is standing in for, when there is one.
        var plannedMeal: String
        var eatenSoFar: Nutrients
        /// This person's own prior estimates for similar meals, already corrected. Cheap
        /// context, and worth more than a better prompt for anything eaten twice.
        var priorMeals: [String] = []
        /// How many people the dish in the photo is being split between, this one included.
        /// 1 for an ordinary plate. Changes what the model is being asked to measure.
        var sharedWith = 1
    }

    /// A second pass over a meal already estimated.
    ///
    /// The pair — what the model said, and what the user changed it to — is the whole
    /// correction mechanism. Sending the original alongside the correction is what stops
    /// the model repeating a mistake that was already pointed out.
    struct Revision: Equatable {
        var previous: MealEstimate
        /// Any numbers the user has already fixed by hand, so the model works around them
        /// rather than overwriting them.
        var corrected: MealEstimate?
        var addedDetail: String
    }

    static func messages(
        note: String,
        images: [Data],
        context: Context,
        revision: Revision? = nil
    ) -> [OpenRouterClient.Message] {
        var prompt = """
        Estimate the nutrition of this meal.

        Meal slot: \(context.slot)
        """
        if !context.plannedMeal.isEmpty {
            // swiftlint:disable:next line_length - prompt text; the model reads it as one line and splitting it risks stray whitespace
            prompt += "\nThe plan for this slot was: \(context.plannedMeal). What was actually eaten may differ — go by the photo and the note."
        }
        prompt += """


        The person eating it:
        - Daily targets: \(context.targets.macroSummary).
        - Calcium target \(context.targets.calciumMg) mg — a micronutrient, not a macro.
        - Already eaten today: \(context.eatenSoFar.macroSummary).
        - Goal is a body-recomposition, so protein and calcium matter more than precision on fat.
        """
        if !context.priorMeals.isEmpty {
            prompt += """


            Their own earlier meals, already corrected by them — these are the best guide to \
            their portion sizes:
            \(context.priorMeals.map { "- \($0)" }.joined(separator: "\n"))
            """
        }
        if context.sharedWith > 1 {
            prompt += """


            This dish is being shared between \(context.sharedWith) people. Estimate the \
            **whole dish as photographed**, not one person's portion, and describe the whole \
            dish in `described`. How much of it this person ate is not something a photo can \
            show — they set that themselves and the app does the dividing.
            """
        }
        if !note.isEmpty {
            prompt += "\n\nTheir note on this meal: \(note)"
        }
        if images.isEmpty {
            prompt += "\n\nThere is no photo — work from the note alone, and say so in `uncertainty`."
        }
        if let revision {
            prompt += """


            This is a re-estimate. You previously answered:
            \(summarise(revision.previous))
            """
            if let corrected = revision.corrected, corrected != revision.previous {
                prompt += """


                They corrected it to:
                \(summarise(corrected))
                Treat their corrections as fact and keep them unless the new detail below \
                contradicts them.
                """
            }
            if !revision.addedDetail.isEmpty {
                prompt += "\n\nNew detail they've added: \(revision.addedDetail)"
            }
        }

        return [.system(systemPrompt), .user(prompt, images: images)]
    }

    private static let systemPrompt = """
    You estimate the macronutrients of a meal from a photo and a written note, for one \
    person who is tracking a body-recomposition diet.

    Rules:
    - Estimate what is on the plate, not a textbook serving. Judge portion from the photo \
    against the plate, cutlery or hands visible in it.
    - The note overrides the photo where they disagree: it carries what a photo can't show \
    — cooking oil, ghee, hidden sugar, whether the rice under the curry is a full cup.
    - South Asian home cooking is common here. Assume ghee or oil in dals and sabzis unless \
    told otherwise, and don't under-count it.
    - Say what you couldn't see in `uncertainty`, in one sentence. That sentence is what \
    tells them what detail to add and ask again.
    - Fill `described` with what is on the plate, in one plain sentence, as if describing it \
    to someone who can't see the photo. The photo is deleted as soon as you have answered \
    and this sentence is all that survives it — it is what the estimate will be checked \
    against months later, and what a second estimate will have to work from.
    - Set `confidence` honestly. `low` is the right answer for a dish whose portion or oil \
    you are guessing at.
    - Numbers are whole numbers. Item kcal should roughly sum to the total.
    """

    /// The shape the answer must take.
    static let schema = OpenRouterClient.ResponseSchema(
        name: "meal_estimate",
        schema: .object(properties: [
            "items": .array(
                of: .object(properties: [
                    "name": .type("string", description: "The dish or component, as eaten"),
                    "portion": .type("string", description: "Estimated portion, e.g. '2 rotis' or '150 g'"),
                    "kcal": .type("integer"),
                    "proteinG": .type("integer"),
                ]),
                description: "Each component of the meal, separately"
            ),
            "kcal": .type("integer"),
            "proteinG": .type("integer"),
            "carbsG": .type("integer"),
            "fatG": .type("integer"),
            "calciumMg": .type("integer"),
            "confidence": .object(["type": .string("string"), "enum": .array([
                .string("low"), .string("medium"), .string("high"),
            ])]),
            "uncertainty": .type("string", description: "One sentence on what you couldn't tell"),
            "described": .type(
                "string",
                description: "One sentence describing what is actually on the plate, as if to "
                    + "someone who can't see the photo. This is kept after the image is deleted."
            ),
        ])
    )

    /// One line per item plus the totals — how a prior estimate is fed back in, and how a
    /// past meal is described to the model when it's used as an example.
    static func summarise(_ estimate: MealEstimate) -> String {
        let items = estimate.items
            .map { "  - \($0.name), \($0.portion): \($0.kcal) kcal, \($0.proteinG) g protein" }
            .joined(separator: "\n")
        let totals = estimate.plate.macroSummary
            + " (\(estimate.plate.calciumMg) mg calcium)"
        // The description leads: on a re-estimate the photo is long gone, and this sentence
        // is the only account of what was on the plate.
        let lines = [
            estimate.described.isEmpty ? nil : "  Seen: \(estimate.described)",
            items.isEmpty ? nil : items,
            "  Totals: \(totals)",
            // Said out loud, because the numbers above are the dish and the number the day
            // is counting is a fraction of them.
            estimate.isShared
                ? "  (the whole dish, split \(estimate.sharedWith) ways)"
                : nil,
        ].compactMap { $0 }
        return lines.joined(separator: "\n")
    }
}
