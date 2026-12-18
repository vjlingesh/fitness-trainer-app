package com.fitnesstrainer.droid.plan

import kotlinx.serialization.Serializable

/**
 * What a meal is worth, and what a day is worth: one type, used everywhere.
 *
 * These five numbers used to exist in eight shapes on the iOS side — the plan's meals, a logged
 * meal, an AI estimate, the daily targets, a day's running total, and three prompt-building
 * structs — under three naming conventions. Every hop between them was a place to drop a number,
 * and one duly went missing: the coach reported calcium as a macronutrient, because the only
 * thing saying otherwise was a sentence in a prompt.
 *
 * Here it can't. Calories, macros and micros are separate by construction, so anything asking
 * for "the macros" gets protein, carbs and fat and nothing else.
 */
@Serializable
data class Nutrients(
    val kcal: Int = 0,
    val macros: Macros = Macros(),
    val micros: Micros = Micros(),
) {
    /** The three that carry energy, in grams. Nothing else belongs here. */
    @Serializable
    data class Macros(
        val protein: Int = 0,
        val carbs: Int = 0,
        val fat: Int = 0,
    ) {
        operator fun plus(other: Macros) = Macros(
            protein = protein + other.protein,
            carbs = carbs + other.carbs,
            fat = fat + other.fat,
        )
    }

    /**
     * The ones tracked for a medical reason rather than for energy, keyed by nutrient id.
     *
     * Keyed rather than a fixed set of properties because the contributors don't agree on which
     * nutrients exist: food carries calcium, while the supplement stack declares magnesium,
     * vitamin D, K2, B6 and zinc through `provides` — in milligrams, international units and
     * micrograms. The id carries its own unit as a suffix (`vitamin_d_iu`) and matches the
     * catalog exactly, so a dose counts toward a ceiling without anything in between having to
     * know what it is.
     *
     * The cost is losing `micros.calcium` as a compile-checked property. That is the right
     * trade: a nutrient the catalog defines and this type has never heard of is the bug worth
     * preventing, and [Micronutrient] is what supplies the labels.
     */
    @Serializable
    data class Micros(private val amounts: Map<String, Int> = emptyMap()) {
        /** Zeroes are dropped on the way in, so an empty reading and a zero one are one thing. */
        constructor(vararg pairs: Pair<String, Int>) : this(pairs.toMap().filterValues { it != 0 })

        operator fun get(id: String): Int = amounts[id] ?: 0

        val isEmpty: Boolean get() = amounts.isEmpty()

        val ids: Set<String> get() = amounts.keys

        operator fun plus(other: Micros): Micros {
            val merged = amounts.toMutableMap()
            for ((id, amount) in other.amounts) merged[id] = (merged[id] ?: 0) + amount
            return Micros(merged.filterValues { it != 0 })
        }
    }

    operator fun plus(other: Nutrients) = Nutrients(
        kcal = kcal + other.kcal,
        macros = macros + other.macros,
        micros = micros + other.micros,
    )

    /**
     * What is left of [target] after this much has been eaten.
     *
     * **Clamped at zero throughout.** "-350 kcal remaining" reads as a target rather than as an
     * overshoot, and an overshoot is better said in words than in a negative number.
     */
    fun remaining(of: Nutrients): Nutrients = Nutrients(
        kcal = maxOf(0, of.kcal - kcal),
        macros = Macros(
            protein = maxOf(0, of.macros.protein - macros.protein),
            carbs = maxOf(0, of.macros.carbs - macros.carbs),
            fat = maxOf(0, of.macros.fat - macros.fat),
        ),
        micros = Micros(
            of.micros.ids.associateWith { maxOf(0, of.micros[it] - micros[it]) }
                .filterValues { it != 0 }
        ),
    )

    val isEmpty: Boolean get() = this == ZERO

    // MARK: - Saying it out loud

    /** Energy and the three macros. Calcium is deliberately absent — it is not one. */
    val macroSummary: String
        get() = "$kcal kcal, ${macros.protein} g protein, ${macros.carbs} g carbs, " +
            "${macros.fat} g fat"

    /**
     * The micronutrients, said separately so nothing downstream has to guess which is which.
     * Labels and units come from the plan, because the catalog is what knows them.
     */
    fun microSummary(catalog: List<Micronutrient>): String = catalog
        .mapNotNull { nutrient ->
            val amount = micros[nutrient.id]
            if (amount <= 0) null else "$amount ${nutrient.unit} ${nutrient.label.lowercase()}"
        }
        .joinToString(", ")

    /** The calcium figure, which the store keeps as its own column and the AI asks for by name. */
    val calciumMg: Int get() = micros[CALCIUM]

    companion object {
        /**
         * The calcium key, which the app names directly — it is the only micronutrient with a
         * target rather than only a ceiling, and the bone density is why.
         */
        const val CALCIUM = "calcium_mg"

        val ZERO = Nutrients()

        /**
         * Built from the flat fields the wire and the store both use.
         *
         * The stored row keeps five flat columns, and the AI's response schema stays flat
         * because a small free model handles a flat object more reliably than a nested one.
         * Both convert here, so the flatness stops at the edges.
         */
        fun flat(kcal: Int, protein: Int, carbs: Int, fat: Int, calciumMg: Int) = Nutrients(
            kcal = kcal,
            macros = Macros(protein = protein, carbs = carbs, fat = fat),
            micros = Micros(CALCIUM to calciumMg),
        )
    }
}
