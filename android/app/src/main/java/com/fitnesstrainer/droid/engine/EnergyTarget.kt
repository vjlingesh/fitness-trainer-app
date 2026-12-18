package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.NutritionTargets
import com.fitnesstrainer.droid.plan.Rmr
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Daily energy and macro targets from measured RMR, today's session, and the phase's
 * deficit. Pure: values in, [NutritionTargets] out. Kotlin twin of ios's `EnergyTarget.swift`.
 *
 * [TrainingRecord.intensity] is never read here — that scales recovery debt only, a distinct
 * thing from what a session costs in energy (see this repo's CLAUDE.md, "the four
 * distinctions"). This file owns its own kcal-by-kind table.
 */
object EnergyTarget {
    data class Inputs(
        val rmr: Rmr?,
        /**
         * Latest known lean mass in lb — from a calibrated scan or a corrected reading. Nil
         * falls back to the RMR's own test-day lean mass (no scaling).
         */
        val currentLeanLb: Double?,
        /** The kinds of credits-exposure slots resolved for today (SessionResolver's output). */
        val sessionKindsToday: List<String>,
        val deficitKcal: Int,
        val bodyweightLb: Double,
        val fallback: NutritionTargets,
    )

    /**
     * Flat kcal added per session of this kind, present today. A rough estimate — corrected
     * over time by TrendCorrection rather than claimed precise here.
     */
    private val sessionKcalByKind = mapOf(
        "strength" to 350,
        "class" to 400,
        "cardio" to 300,
        "mobility" to 80,
    )

    private const val PROTEIN_G_PER_KG_LEAN = 2.7
    private const val FAT_G_PER_LB = 0.35

    /**
     * Floor 2: never more than this many kcal below computed maintenance. Not a guess —
     * `nutrition.yaml`'s own notes cite Murphy & Koehler finding lean-mass gain falls to zero
     * around a 500 kcal/day deficit, so a bigger real deficit than this defeats the plan's
     * purpose even before it puts the target under RMR.
     */
    private const val MAX_DEFICIT_BELOW_MAINTENANCE_KCAL = 500

    fun targets(inputs: Inputs): NutritionTargets {
        val rmr = inputs.rmr ?: return inputs.fallback

        val leanLb = inputs.currentLeanLb ?: rmr.leanLbAtTest
        val scaledRmr = rmr.kcal * (leanLb / rmr.leanLbAtTest)
        val maintenance = scaledRmr * rmr.nonExerciseFactor
        val sessionCost = inputs.sessionKindsToday.sumOf { sessionKcalByKind[it] ?: 0 }
        val rawKcal = maintenance + sessionCost - inputs.deficitKcal

        // Floor 1: never below measured (lean-scaled) RMR. Eating under RMR is the
        // physiological red line, and unlike the maintenance estimate below, this is measured
        // (indirect calorimetry) rather than looked up from an activity-level dropdown — no
        // named constant, `scaledRmr` above already *is* the measured value. Whichever floor
        // is higher wins.
        val maintenanceFloor = maintenance - MAX_DEFICIT_BELOW_MAINTENANCE_KCAL
        val flooredKcal = maxOf(rawKcal, scaledRmr, maintenanceFloor)
        val kcal = flooredKcal.roundToInt()

        val leanKg = leanLb * 0.453592
        val proteinG = (PROTEIN_G_PER_KG_LEAN * leanKg).roundToInt()
        val fatG = (FAT_G_PER_LB * inputs.bodyweightLb).roundToInt()
        val remainingKcal = kcal - (4 * proteinG) - (9 * fatG)
        // Clamping here can break the 4/4/9 kcal reconstruction the Python side tests for its
        // own static targets — if protein and fat alone already exceed kcal, carbs floors at 0
        // and the sum no longer equals `kcal`. Accepted: unreachable with this catalog's real
        // values, and if it is ever reached, protein and fat are the floors worth protecting.
        val carbsG = max(0, (remainingKcal / 4.0).roundToInt())

        return NutritionTargets(
            kcal = kcal,
            proteinG = proteinG,
            carbsG = carbsG,
            fatG = fatG,
            notes = inputs.fallback.notes,
        )
    }
}
