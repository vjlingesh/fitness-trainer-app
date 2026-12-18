import Foundation

/// What a meal is worth, and what a day is worth: one type, used everywhere.
///
/// These five numbers used to exist in eight shapes — the plan's meals, a logged meal, an
/// AI estimate, the daily targets, a day's running total, and three prompt-building structs
/// — under three different naming conventions. Every hop between them was a place to drop a
/// number, and one duly went missing: the coach reported calcium as a macronutrient,
/// because the only thing saying otherwise was a sentence in a prompt.
///
/// Here it can't. Calories, macros and micros are separate by construction, so anything
/// asking for "the macros" gets protein, carbs and fat and nothing else.
struct Nutrients: Equatable, Hashable, Codable {
    var kcal: Int
    var macros: Macros
    var micros: Micros

    init(kcal: Int = 0, macros: Macros = .init(), micros: Micros = .init()) {
        self.kcal = kcal
        self.macros = macros
        self.micros = micros
    }

    /// The three that carry energy, in grams. Nothing else belongs here.
    struct Macros: Equatable, Hashable, Codable {
        var protein = 0
        var carbs = 0
        var fat = 0

        static func + (lhs: Macros, rhs: Macros) -> Macros {
            Macros(
                protein: lhs.protein + rhs.protein,
                carbs: lhs.carbs + rhs.carbs,
                fat: lhs.fat + rhs.fat
            )
        }
    }

    /// The ones tracked for a medical reason rather than for energy, keyed by nutrient id.
    ///
    /// Keyed rather than a fixed set of properties because the contributors don't agree on
    /// which nutrients exist: food carries calcium, while the supplement stack declares
    /// magnesium, vitamin D, K2, B6 and zinc through `provides` — in milligrams,
    /// international units and micrograms. The id carries its own unit as a suffix
    /// (`vitamin_d_iu`) and matches the catalog exactly, so a dose counts toward a ceiling
    /// without anything in between having to know what it is.
    ///
    /// The cost is losing `micros.calcium` as a compile-checked property. That's the right
    /// trade: a nutrient the catalog defines and this type has never heard of is the bug
    /// worth preventing, and `Micronutrient` in the plan is what supplies the labels.
    struct Micros: Equatable, Hashable, Codable {
        var amounts: [String: Int]

        init(_ amounts: [String: Int] = [:]) {
            self.amounts = amounts.filter { $0.value != 0 }
        }

        subscript(id: String) -> Int { amounts[id] ?? 0 }

        var isEmpty: Bool { amounts.isEmpty }

        static func + (lhs: Micros, rhs: Micros) -> Micros {
            Micros(lhs.amounts.merging(rhs.amounts, uniquingKeysWith: +))
        }

        init(from decoder: Decoder) throws {
            // Filtered like the initialiser, so a stored zero can't come back as a value
            // that differs from an absent one.
            self.init((try? [String: Int](from: decoder)) ?? [:])
        }

        func encode(to encoder: Encoder) throws { try amounts.encode(to: encoder) }
    }

    /// The calcium key, which is the one the app names directly — it's the only
    /// micronutrient with a target rather than only a ceiling, and the bone density is why.
    static let calcium = "calcium_mg"

    static let zero = Nutrients()

    static func + (lhs: Nutrients, rhs: Nutrients) -> Nutrients {
        Nutrients(
            kcal: lhs.kcal + rhs.kcal,
            macros: lhs.macros + rhs.macros,
            micros: lhs.micros + rhs.micros
        )
    }

    static func += (lhs: inout Nutrients, rhs: Nutrients) { lhs = lhs + rhs }

    /// What's left of `target` after this much has been eaten.
    ///
    /// Clamped at zero throughout: "-350 kcal remaining" reads as a target rather than as
    /// an overshoot, and the overshoot is better said in words than in a negative number.
    func remaining(of target: Nutrients) -> Nutrients {
        Nutrients(
            kcal: max(0, target.kcal - kcal),
            macros: .init(
                protein: max(0, target.macros.protein - macros.protein),
                carbs: max(0, target.macros.carbs - macros.carbs),
                fat: max(0, target.macros.fat - macros.fat)
            ),
            micros: Micros(target.micros.amounts.reduce(into: [:]) { out, entry in
                out[entry.key] = max(0, entry.value - self.micros[entry.key])
            })
        )
    }

    var isEmpty: Bool { self == .zero }

    // MARK: - Saying it out loud

    /// Energy and the three macros. Calcium is deliberately absent — it is not one.
    var macroSummary: String {
        "\(kcal) kcal, \(macros.protein) g protein, \(macros.carbs) g carbs, \(macros.fat) g fat"
    }

    /// The micronutrients, said separately so nothing downstream has to guess which is
    /// which. Labels and units come from the plan, because the catalog is what knows them.
    func microSummary(_ catalog: [Micronutrient]) -> String {
        let parts = catalog.compactMap { nutrient -> String? in
            let amount = micros[nutrient.id]
            guard amount > 0 else { return nil }
            return "\(amount) \(nutrient.unit) \(nutrient.label.lowercased())"
        }
        return parts.joined(separator: ", ")
    }

    // MARK: - Flat form

    /// Built from the flat fields the wire and the store both use.
    ///
    /// `MealLog` keeps five flat columns because changing a shipped `@Model`'s properties
    /// needs a migration this schema can't express, and the AI's response schema stays flat
    /// because a small free model handles a flat object more reliably than a nested one.
    /// Both convert here, so the flatness stops at the edges.
    init(kcal: Int, protein: Int, carbs: Int, fat: Int, calciumMg: Int) {
        self.init(
            kcal: kcal,
            macros: .init(protein: protein, carbs: carbs, fat: fat),
            micros: .init([Nutrients.calcium: calciumMg])
        )
    }

    /// The calcium figure, which the store keeps as its own column and the AI schema asks
    /// for by name.
    ///
    /// Settable, so it can be reached by key path alongside the four that are stored
    /// properties — every screen that edits a meal edits this one too, and a get-only
    /// version forces each of them to spell out the dictionary write instead.
    var calciumMg: Int {
        get { micros[Nutrients.calcium] }
        // Through `Micros.init`, not into `amounts` directly. The initialiser drops zeros so
        // that "calcium 0" and "no calcium" are one value, and writing past it leaves a
        // `Nutrients` that is all zeros and still not `.zero` — which `isEmpty`, `==` and
        // anything deciding "is there a dish here" all read the wrong way round.
        set { micros = Micros(micros.amounts.merging([Nutrients.calcium: newValue]) { _, new in new }) }
    }
}
