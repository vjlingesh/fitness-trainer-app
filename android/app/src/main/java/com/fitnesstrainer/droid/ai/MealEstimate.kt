package com.fitnesstrainer.droid.ai

import com.fitnesstrainer.droid.plan.Nutrients
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * What the model came back with for one meal.
 *
 * The breakdown is not decoration. A single kcal number nobody can argue with is a number that
 * stops being trusted the first time it is obviously wrong; the item list is what makes the
 * total checkable, and what tells you which line to correct.
 *
 * **The wire shape is flat** — `kcal`, `proteinG`, `carbsG` at the top level — because a small
 * free model handles a flat object far more reliably than a nested one, and the schema is a
 * request rather than a guarantee. [nutrients] is what everything above this speaks.
 *
 * **Every field has a default, and that is load-bearing.** Free models drop fields; losing an
 * entire estimate because `calciumMg` is missing helps nobody when the kcal figure is right
 * there. The estimate is also stored as JSON in a text column precisely so it can grow without
 * a schema migration, which only works if a missing key is survivable.
 */
@Serializable
data class MealEstimate(
    val items: List<Item> = emptyList(),
    val kcal: Int = 0,
    val proteinG: Int = 0,
    val carbsG: Int = 0,
    val fatG: Int = 0,
    val calciumMg: Int = 0,
    val confidence: Confidence = Confidence.LOW,
    /** What the model couldn't see — the reason to type more detail and ask again. */
    val uncertainty: String = "",
    /**
     * What was on the plate, in a sentence.
     *
     * This is what the photo leaves behind. The image itself is never stored — it exists for the
     * length of one estimate and is gone — so without this a row three months old is a column of
     * numbers with nothing to check them against. It is also what a re-estimate has to work from
     * once the picture is unavailable.
     */
    val described: String = "",
) {
    @Serializable
    data class Item(
        val name: String = "",
        val portion: String = "",
        val kcal: Int = 0,
        val proteinG: Int = 0,
    )

    @Serializable
    enum class Confidence {
        @SerialName("low")
        LOW,

        @SerialName("medium")
        MEDIUM,

        @SerialName("high")
        HIGH;

        /** Said plainly, because "medium" on its own invites more faith than it deserves. */
        val caption: String
            get() = when (this) {
                LOW -> "Rough guess — check it"
                MEDIUM -> "Reasonable estimate"
                HIGH -> "Confident"
            }
    }

    /** The flat columns as the one type the rest of the app speaks. */
    val nutrients: Nutrients
        get() = Nutrients.flat(kcal, proteinG, carbsG, fatG, calciumMg)

    companion object {
        val EMPTY = MealEstimate()

        fun from(nutrients: Nutrients): MealEstimate = MealEstimate(
            kcal = nutrients.kcal,
            proteinG = nutrients.macros.protein,
            carbsG = nutrients.macros.carbs,
            fatG = nutrients.macros.fat,
            calciumMg = nutrients.calciumMg,
        )
    }
}
