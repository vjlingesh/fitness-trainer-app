package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.Meal
import com.fitnesstrainer.droid.plan.Nutrients
import kotlin.math.abs

/**
 * Choosing something other than the planned meal.
 *
 * Pure: meals in, ordered meals out. No clock, no storage.
 */
object MealChoice {
    /** One option, with what taking it would cost against the meal it replaces. */
    data class Option(
        val meal: Meal,
        /** Positive means this one is bigger than the planned meal. */
        val kcalDelta: Int,
        val proteinDelta: Int,
    ) {
        /**
         * The delta as a line, or null when it is close enough not to be worth saying.
         *
         * A swap within about 40 kcal is noise against numbers that are estimates anyway, and
         * printing "+12 kcal" on every row would train the eye to skip the one that says +180.
         */
        val caption: String?
            get() {
                if (abs(kcalDelta) < 40 && abs(proteinDelta) < 5) return null
                val kcal = if (kcalDelta >= 0) "+$kcalDelta" else "$kcalDelta"
                val protein = if (proteinDelta >= 0) "+$proteinDelta" else "$proteinDelta"
                return "$kcal kcal · $protein g protein"
            }
    }

    /**
     * The alternates for a slot, best first.
     *
     * Ordered by how close each lands to what is *left* in the day rather than alphabetically
     * or by how close it is to the planned meal. Those differ once some of the day has been
     * eaten, and the second is the question actually being asked: not "what resembles the
     * plan" but "what fits what is left".
     *
     * Protein is weighted four times energy in the distance. Both are estimates, but the
     * protein target is the one that is hard to hit and easy to miss by choosing on appetite,
     * so a swap that costs 15 g of protein should sort below one that costs 60 kcal.
     */
    fun forSlot(
        alternates: List<Meal>,
        slot: String,
        planned: Meal?,
        remaining: Nutrients,
    ): List<Option> = alternates
        .filter { it.slot == slot }
        .map {
            Option(
                meal = it,
                kcalDelta = it.kcal - (planned?.kcal ?: 0),
                proteinDelta = it.nutrients.macros.protein - (planned?.nutrients?.macros?.protein ?: 0),
            )
        }
        .sortedBy {
            abs(it.meal.kcal - remaining.kcal) +
                4 * abs(it.meal.nutrients.macros.protein - remaining.macros.protein)
        }
}
