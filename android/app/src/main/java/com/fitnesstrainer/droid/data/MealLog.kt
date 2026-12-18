package com.fitnesstrainer.droid.data

import androidx.room.Entity
import androidx.room.Index
import androidx.room.PrimaryKey
import com.fitnesstrainer.droid.plan.Nutrients

/**
 * What was actually eaten, as opposed to [MealTick], which says the planned thing was.
 *
 * **Both stand, and any screen reading one alone is wrong.** The tick is still the common case
 * and costs one tap; the log is for when the meal was not the planned one. A day's totals count
 * a logged slot *over* its own tick so a meal that was ticked and then photographed is not
 * counted twice — that combination lives in exactly one place, [dayNutrients].
 *
 * **No photo is stored.** One is downscaled, sent, answered and dropped. What survives is
 * [described] — the model's one-sentence account of the plate — plus the numbers. A photo of
 * every meal is a far more sensitive record than the numbers it produced, and keeping it buys
 * nothing the description does not.
 *
 * Five flat columns rather than an embedded [Nutrients] because a column is cheap to migrate and
 * a shape is not; [nutrients] converts at the edge.
 */
@Entity(
    tableName = "meal_log",
    indices = [Index(value = ["dayKey", "slot"])],
)
data class MealLog(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val dayKey: String,
    /**
     * The planned slot this stands in for, or [ADHOC] when it stands in for nothing.
     *
     * An ad-hoc row never suppresses a tick — it is extra food, not a replacement — so it always
     * adds. Anything else replaces its slot's tick.
     */
    val slot: String,
    val name: String,
    val kcal: Int = 0,
    val proteinG: Int = 0,
    val carbsG: Int = 0,
    val fatG: Int = 0,
    val calciumMg: Int = 0,
    /** The model's one-sentence account of the plate, when a photo was read. */
    val described: String? = null,
    /**
     * The model's original answer, kept beside the user's numbers.
     *
     * Every figure stays editable, so what is stored is a pair: what was suggested and what was
     * accepted. Growing this means adding to the serialised shape, not to the table.
     */
    val estimateJson: String? = null,
    val stampedAt: Long,
) {
    val nutrients: Nutrients
        get() = Nutrients.flat(kcal, proteinG, carbsG, fatG, calciumMg)

    val isAdhoc: Boolean get() = slot == ADHOC

    companion object {
        /** Food eaten on top of the plan rather than instead of part of it. */
        const val ADHOC = "adhoc"
    }
}
