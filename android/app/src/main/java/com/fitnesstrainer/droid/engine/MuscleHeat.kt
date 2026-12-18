package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.Body
import java.time.Duration
import java.time.LocalDateTime
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min

/**
 * How much recovery each body-map group still owes, as a 0..1 value.
 *
 * Heat is recovery debt, not exposure count: a group is full on the hour it was loaded and
 * falls to nothing once its own recovery window has passed. The window is per group —
 * `recoveryHours` in `body.yaml` — because abs turn over in about a day and glutes take three,
 * and one flat window made a group trained twice a week sit at full red permanently.
 *
 * Cold still means "train this": under a flat window because the group was neglected, under
 * this one because it has recovered.
 */
object MuscleHeat {
    /** The longest window any group declares, so a caller knows how far back to read. */
    fun lookbackHours(body: Body): Long =
        (body.groups.maxOfOrNull { it.recoveryHours } ?: 72).toLong()

    fun heat(records: List<TrainingRecord>, body: Body, now: LocalDateTime): Map<String, Double> {
        val groupForMuscle = body.groupForMuscle
        val recoveryHours = body.recoveryHoursByGroup
        val out = mutableMapOf<String, Double>()

        for (record in records) {
            val elapsed = Duration.between(record.at, now).toMinutes() / 60.0
            if (elapsed < 0) continue // a future stamp owes nothing yet
            val groups = record.muscles.mapNotNull { groupForMuscle[it] }.toSet()
            for (group in groups) {
                val window = recoveryHours[group] ?: continue
                if (window <= 0) continue
                val remaining = 1 - (elapsed / window)
                if (remaining <= 0) continue
                out[group] = (out[group] ?: 0.0) + remaining * record.intensity
            }
        }

        // Debt accumulates across sessions and is returned RAW: a group hit twice inside its
        // window owes about twice what one hit owes, and the number says so.
        //
        // This used to end in `min(1.0, it.value)`, which cost the map its top half. Two hits
        // and three hits were the same colour, and a group above 1 sat at full red — visibly
        // unchanged — until it fell back under 1, so cooling that was happening could not be
        // seen happening.
        //
        // The two consumers now say which meaning they want: [shown] grades it for the body
        // map, [debtByMuscle] clamps it for the engine. Neither inherits the other's by
        // accident, which is what the shared clamp used to arrange.
        return out
    }

    /**
     * Raw debt compressed into the 0..1 the colour ramp wants.
     *
     * Strictly increasing and asymptotic to 1, so there is no flat top: any decay in the raw
     * number moves the colour the same hour it happens.
     *
     * One full-intensity hit reads 0.55 rather than 1. That is the trade the gradient buys and
     * it is the point — maximum now means genuinely hammered rather than "trained once", which
     * is what leaves room for a second and a third hit to say anything at all.
     */
    fun shown(debt: Double): Double = 1 - exp(-0.8 * max(0.0, debt))

    /**
     * Recovery debt per *muscle name* rather than per group, which is the form the rotation
     * wants: it scores sessions, and a session names muscles.
     */
    fun debtByMuscle(
        records: List<TrainingRecord>,
        body: Body,
        now: LocalDateTime,
    ): Map<String, Double> {
        val byGroup = heat(records, body, now)
        val out = mutableMapOf<String, Double>()
        for (group in body.groups) {
            val debt = byGroup[group.id] ?: continue
            // The engine's contract is 0..1: [AdaptiveEngine.score] discounts by this and the
            // resting threshold compares against it. Clamping here is exactly what [heat] used
            // to do internally, so every engine decision is unchanged by the gradient.
            val clamped = min(1.0, debt)
            for (member in group.members) out[member] = clamped
        }
        return out
    }
}
