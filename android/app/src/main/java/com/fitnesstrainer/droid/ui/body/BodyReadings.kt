package com.fitnesstrainer.droid.ui.body

import com.fitnesstrainer.droid.plan.MuscleGroup
import kotlin.math.max
import kotlin.math.min

/** One row of the readiness list: a group, its outstanding debt, and how long since it was hit. */
data class Readiness(
    val group: MuscleGroup,
    val heat: Double,
    /** Null means never hit, which sorts as the largest possible gap. */
    val days: Int?,
)

/**
 * Groups ordered by how ready they are to be trained: most recovered first, and among equally
 * recovered groups the one left alone longest.
 *
 * **Heat alone cannot order this list.** A group that recovered yesterday and a group never
 * trained at all are both at zero, and only the second is actually neglected — which is why the
 * rows carry days-since and why never-trained sorts as the largest gap on purpose.
 *
 * The name breaks a total tie so the order is stable rather than dependent on however the
 * catalog happened to be written.
 */
fun readiness(
    groups: List<MuscleGroup>,
    heat: Map<String, Double>,
    lastTrained: Map<String, Int>,
): List<Readiness> {
    // Roll children up into their parent before sorting. The plate draws every structure —
    // splitting the cuff into four is the whole point, because they are trained and missed
    // separately — but four cuff rows in this list are four rows saying nearly the same thing,
    // and they would crowd out every other region.
    //
    // The parent takes the *warmest* of itself and its children, and the *most recent* training
    // among them. Both directions are deliberate and neither is an average: a list of what is
    // ready to train must not call a region cold because three of its four muscles are, nor
    // call it neglected because one head was missed.
    val rolledHeat = mutableMapOf<String, Double>()
    val rolledDays = mutableMapOf<String, Int>()
    for (group in groups) {
        val top = group.parent.ifEmpty { group.id }
        rolledHeat[top] = maxOf(rolledHeat[top] ?: 0.0, heat[group.id] ?: 0.0)
        // `lastTrained` omits a group never trained rather than reporting zero — zero means
        // "trained today" — so a missing child must contribute nothing at all.
        lastTrained[group.id]?.let { rolledDays[top] = minOf(rolledDays[top] ?: Int.MAX_VALUE, it) }
    }

    return groups
        .filter { it.parent.isEmpty() }
        .map { Readiness(it, rolledHeat[it.id] ?: 0.0, rolledDays[it.id]) }
        .sortedWith(
            compareBy<Readiness> { it.heat }
                .thenByDescending { it.days ?: Int.MAX_VALUE }
                .thenBy { it.group.name },
        )
}

/**
 * Entry-sweep delay per region, head to foot.
 *
 * Ordered by where the muscle sits on the figure rather than by its place in the layout array,
 * so the fill runs down the body as one pass and the two plates stay in step with each other.
 */
fun sweepDelays(regions: List<BodyRegion>, step: Double = 0.045): Map<String, Double> =
    regions
        .sortedWith(compareBy<BodyRegion> { it.bounds.center.y }.thenBy { it.id })
        .withIndex()
        .associate { (index, region) -> region.id to 0.18 + index * step }

/**
 * How much a group breathes: nothing at all until it genuinely owes recovery, then rising with
 * the debt. A recovered muscle is perfectly still, which is itself the reading — the motion says
 * the same thing the colour does rather than decorating it.
 */
fun breath(value: Double): Double = max(0.0, min(value, 1.0) - 0.45) * 0.30
