package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.NutritionTargets
import com.fitnesstrainer.droid.plan.Rmr
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/**
 * Kotlin twin of ios's `EnergyTargetTests.swift`, case for case, including the three floor
 * tests. Every fixture uses round example numbers (RMR 1600 kcal at 120 lb lean), not anyone's
 * real readings. The final test covers a catalog with an estimated RMR and no scans, the shape a
 * new user's catalog starts in.
 */
class EnergyTargetTest {
    private val fallback = NutritionTargets(kcal = 2050, proteinG = 140, carbsG = 220, fatG = 68, notes = "")

    private fun rmr(nonExerciseFactor: Double = 1.2) = Rmr(
        kcal = 1600,
        date = "2025-01-10",
        method = "indirect_calorimetry",
        weightLbAtTest = 160.0,
        leanLbAtTest = 120.0,
        nonExerciseFactor = nonExerciseFactor,
    )

    private fun assertNear(expected: Double, actual: Int, accuracy: Double) {
        assertTrue("expected $actual within $accuracy of $expected", abs(actual - expected) <= accuracy)
    }

    @Test
    fun `no rmr returns fallback unchanged`() {
        val result = EnergyTarget.targets(
            EnergyTarget.Inputs(
                rmr = null,
                currentLeanLb = null,
                sessionKindsToday = emptyList(),
                deficitKcal = 250,
                bodyweightLb = 160.0,
                fallback = fallback,
            ),
        )
        assertEquals(fallback.kcal, result.kcal)
        assertEquals(fallback.proteinG, result.proteinG)
    }

    @Test
    fun `rmr drives rest day target`() {
        val result = EnergyTarget.targets(
            EnergyTarget.Inputs(
                rmr = rmr(),
                currentLeanLb = 120.0,
                sessionKindsToday = emptyList(),
                deficitKcal = 250,
                bodyweightLb = 158.0,
                fallback = fallback,
            ),
        )
        // 1600 * 1.2 - 250 = 1670. Within both floors (RMR 1600, maintenance-500 = 1420).
        assertNear(1670.0, result.kcal, 5.0)
    }

    @Test
    fun `lean scaling adjusts rmr`() {
        val result = EnergyTarget.targets(
            EnergyTarget.Inputs(
                rmr = rmr(),
                currentLeanLb = 122.0,
                sessionKindsToday = emptyList(),
                deficitKcal = 250,
                bodyweightLb = 158.0,
                fallback = fallback,
            ),
        )
        // scaled RMR = 1600 * 122/120 ~= 1626.7; * 1.2 - 250 = 1702
        assertNear(1702.0, result.kcal, 5.0)
    }

    @Test
    fun `session kind adds cost`() {
        val rest = EnergyTarget.targets(
            EnergyTarget.Inputs(
                rmr = rmr(),
                currentLeanLb = 120.0,
                sessionKindsToday = emptyList(),
                deficitKcal = 250,
                bodyweightLb = 158.0,
                fallback = fallback,
            ),
        )
        val training = EnergyTarget.targets(
            EnergyTarget.Inputs(
                rmr = rmr(),
                currentLeanLb = 120.0,
                sessionKindsToday = listOf("strength"),
                deficitKcal = 250,
                bodyweightLb = 158.0,
                fallback = fallback,
            ),
        )
        assertTrue(training.kcal > rest.kcal)
    }

    @Test
    fun `protein scales with lean mass`() {
        val result = EnergyTarget.targets(
            EnergyTarget.Inputs(
                rmr = rmr(),
                currentLeanLb = 122.0,
                sessionKindsToday = emptyList(),
                deficitKcal = 250,
                bodyweightLb = 158.0,
                fallback = fallback,
            ),
        )
        // 122 lb = 55.34 kg; 2.7 g/kg ~= 149 g
        assertNear(149.0, result.proteinG, 3.0)
    }

    @Test
    fun `macros reconcile with kcal`() {
        val result = EnergyTarget.targets(
            EnergyTarget.Inputs(
                rmr = rmr(),
                currentLeanLb = 122.0,
                sessionKindsToday = listOf("strength"),
                deficitKcal = 250,
                bodyweightLb = 158.0,
                fallback = fallback,
            ),
        )
        val implied = 4 * result.proteinG + 4 * result.carbsG + 9 * result.fatG
        assertNear(implied.toDouble(), result.kcal, 10.0)
    }

    // MARK: - Floors

    @Test
    fun `deficit cannot drop below measured rmr`() {
        // maintenance = 1600 * 1.2 = 1920. A 1000 kcal deficit would put the raw
        // arithmetic (920) far under both RMR (1600) and maintenance-500 (1420); RMR is
        // the higher floor here, so it should win.
        val result = EnergyTarget.targets(
            EnergyTarget.Inputs(
                rmr = rmr(),
                currentLeanLb = 120.0,
                sessionKindsToday = emptyList(),
                deficitKcal = 1000,
                bodyweightLb = 158.0,
                fallback = fallback,
            ),
        )
        assertNear(1600.0, result.kcal, 1.0)
    }

    @Test
    fun `deficit cannot exceed five hundred below maintenance`() {
        // A high non-exercise factor relative to RMR keeps maintenance well above RMR, so RMR
        // (1600) sits below maintenance-500 (1900) and can't be the binding floor — isolating
        // the 500 kcal-below-maintenance floor.
        // maintenance = 1600 * 1.5 = 2400. A 700 kcal deficit puts raw arithmetic at 1700,
        // above RMR (1600, not binding — 1700 > 1600) but under maintenance-500 (1900). The
        // maintenance floor (1900) is higher than the raw value and should win.
        val result = EnergyTarget.targets(
            EnergyTarget.Inputs(
                rmr = rmr(nonExerciseFactor = 1.5),
                currentLeanLb = 120.0,
                sessionKindsToday = emptyList(),
                deficitKcal = 700,
                bodyweightLb = 158.0,
                fallback = fallback,
            ),
        )
        assertNear(1900.0, result.kcal, 1.0)
    }

    @Test
    fun `normal deficit is unaffected by floors`() {
        // Same as `rmr drives rest day target`: a normal 250 kcal deficit stays well clear of
        // both floors (RMR 1600, maintenance-500 = 1420), so the floors must not touch it.
        val result = EnergyTarget.targets(
            EnergyTarget.Inputs(
                rmr = rmr(),
                currentLeanLb = 120.0,
                sessionKindsToday = emptyList(),
                deficitKcal = 250,
                bodyweightLb = 158.0,
                fallback = fallback,
            ),
        )
        assertNear(1670.0, result.kcal, 5.0)
    }

    // MARK: - An uncalibrated catalog

    /**
     * Every case above passes a lean figure or a high factor; this one is the shape a new catalog
     * starts in: an estimated RMR, no scans, `currentLeanLb = null`, and a 200 kcal deficit.
     * Nothing else in this suite would catch such a catalog producing a pathological target (a
     * floor firing on an ordinary day, or a target under a sane threshold).
     */
    @Test
    fun `an uncalibrated catalog stays clear of both floors`() {
        val exampleRmr = Rmr(
            kcal = 1400,
            date = "2026-01-15",
            method = "lab_estimate",
            weightLbAtTest = 160.0,
            leanLbAtTest = 100.0,
            nonExerciseFactor = 1.2,
        )
        val exampleFallback = NutritionTargets(kcal = 1500, proteinG = 0, carbsG = 0, fatG = 0, notes = "")
        // maintenance = 1400 * 1.2 = 1680. RMR floor is 1400; maintenance-500 floor is
        // 1180. A normal 200 kcal deficit (1480 raw on a rest day, 1830 on a strength
        // day) stays well clear of both — asserted explicitly below, not just implied by the
        // pinned kcal figures.
        val maintenance = exampleRmr.kcal * exampleRmr.nonExerciseFactor
        val maintenanceFloor = maintenance - 500

        val rest = EnergyTarget.targets(
            EnergyTarget.Inputs(
                rmr = exampleRmr,
                currentLeanLb = null,
                sessionKindsToday = emptyList(),
                deficitKcal = 200,
                bodyweightLb = exampleRmr.weightLbAtTest,
                fallback = exampleFallback,
            ),
        )
        assertEquals(1480, rest.kcal)
        assertEquals(122, rest.proteinG)
        assertEquals(122, rest.carbsG)
        assertEquals(56, rest.fatG)
        assertTrue("rest day should clear the RMR floor", rest.kcal > exampleRmr.kcal)
        assertTrue("rest day should clear the maintenance-500 floor", rest.kcal > maintenanceFloor)

        val training = EnergyTarget.targets(
            EnergyTarget.Inputs(
                rmr = exampleRmr,
                currentLeanLb = null,
                sessionKindsToday = listOf("strength"),
                deficitKcal = 200,
                bodyweightLb = exampleRmr.weightLbAtTest,
                fallback = exampleFallback,
            ),
        )
        assertEquals(1830, training.kcal)
        assertEquals(122, training.proteinG)
        assertEquals(210, training.carbsG)
        assertEquals(56, training.fatG)
        assertTrue("training day should clear the RMR floor", training.kcal > exampleRmr.kcal)
        assertTrue(
            "training day should clear the maintenance-500 floor",
            training.kcal > maintenanceFloor,
        )
    }
}
