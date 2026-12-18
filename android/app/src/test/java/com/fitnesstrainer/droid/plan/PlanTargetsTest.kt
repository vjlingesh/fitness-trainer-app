package com.fitnesstrainer.droid.plan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate
import java.time.ZoneId

/**
 * Kotlin twin of ios's `PlanStoreTests.testAnUncalibratedReadingDoesNotMoveTheTarget`.
 *
 * A reading the calibration cannot correct must not move the energy target. It used to:
 * `Uncalibrated` fell through to the *raw* scale body fat, so for a catalog whose
 * `metrics.yaml` ships `scans: []` — the correction therefore uncalibrated forever — the
 * rest-day target jumped by a few hundred kcal the first morning a reading was logged, with
 * nothing on screen explaining why.
 */
class PlanTargetsTest {
    /** An example `metrics.yaml` block: an estimated RMR, no DEXA. */
    private val exampleRmr = Rmr(
        kcal = 1400,
        date = "2026-01-15",
        method = "lab_estimate",
        weightLbAtTest = 160.0,
        leanLbAtTest = 100.0,
        nonExerciseFactor = 1.2,
    )

    private val plan = Plan(
        metrics = Plan.Metrics(scans = emptyList(), rmr = exampleRmr),
        nutrition = Nutrition(targets = NutritionTargets(kcal = 1500, proteinG = 0, carbsG = 0, fatG = 0)),
    )

    private val phase = Phase(id = "m1", startsOn = "2026-01-01", deficitKcal = 200)

    private val today: LocalDate = LocalDate.of(2026, 2, 14)

    private fun reading(weightLb: Double, bodyFatPct: Double) = ScaleReading(
        date = LocalDate.of(2026, 2, 14).atStartOfDay(ZoneId.systemDefault()).toInstant(),
        weightLb = weightLb,
        bodyFatPct = bodyFatPct,
    )

    @Test
    fun `an uncalibrated reading does not move the target`() {
        val without = plan.targets(
            readings = emptyList(),
            sessionKinds = emptyList(),
            phase = phase,
            today = today,
        )
        val withReading = plan.targets(
            readings = listOf(reading(weightLb = 160.0, bodyFatPct = 40.0)),
            sessionKinds = emptyList(),
            phase = phase,
            today = today,
        )
        assertEquals(without.kcal, withReading.kcal)
        assertEquals(without.proteinG, withReading.proteinG)
        assertEquals(1480, withReading.kcal)
    }

    @Test
    fun `bodyweight still comes from the reading when there is one`() {
        // The scale's *weight* is trusted — it is off by ~2 lb, not 15 — and it is the fat
        // floor's input. Only the body-fat figure is quarantined.
        val heavier = plan.targets(
            readings = listOf(reading(weightLb = 200.0, bodyFatPct = 40.0)),
            sessionKinds = emptyList(),
            phase = phase,
            today = today,
        )
        val atTestWeight = plan.targets(
            readings = listOf(reading(weightLb = exampleRmr.weightLbAtTest, bodyFatPct = 40.0)),
            sessionKinds = emptyList(),
            phase = phase,
            today = today,
        )
        assertEquals(70, heavier.fatG)
        assertEquals(56, atTestWeight.fatG)
    }

    /**
     * The lean figure now comes from `BodyComposition`, so the drift has to actually reach the
     * calorie target — and it has to reach it from the *scan*, never from the reading. A year
     * past the scan is 1.8 lb of lean at the example drift, and the target must move by it
     * while a wildly wrong body-fat column beside it does nothing.
     */
    @Test
    fun `the lean drift moves the target and the body fat column still does not`() {
        val scannedPlan = plan.copy(
            metrics = Plan.Metrics(
                scans = listOf(
                    Scan(
                        date = "2026-02-14",
                        method = "dexa",
                        weightLb = 160.0,
                        fatLb = 38.0,
                        leanBmcLb = 122.0,
                        fatPct = 23.75,
                    ),
                ),
                rmr = exampleRmr,
                calibration = Calibration(weightBiasLb = 1.5, leanDriftLbPerDay = 0.005),
            ),
        )
        val readings = listOf(reading(weightLb = 162.0, bodyFatPct = 18.0))
        val atScan = scannedPlan.targets(readings, emptyList(), phase, LocalDate.of(2026, 2, 14))
        val aYearOn = scannedPlan.targets(readings, emptyList(), phase, LocalDate.of(2027, 2, 14))
        assertTrue(aYearOn.kcal > atScan.kcal)

        // Same day, same weight, a body-fat reading 22 points higher: nothing may move.
        val absurdFat = scannedPlan.targets(
            readings = listOf(reading(weightLb = 162.0, bodyFatPct = 40.0)),
            sessionKinds = emptyList(),
            phase = phase,
            today = LocalDate.of(2026, 2, 14),
        )
        assertEquals(atScan.kcal, absurdFat.kcal)
        assertEquals(atScan.proteinG, absurdFat.proteinG)
    }

    @Test
    fun `no rmr falls back to the catalog target unchanged`() {
        val noRmr = plan.copy(metrics = Plan.Metrics())
        val result = noRmr.targets(
            readings = listOf(reading(weightLb = 160.0, bodyFatPct = 40.0)),
            sessionKinds = emptyList(),
            phase = phase,
            today = today,
        )
        assertEquals(1500, result.kcal)
    }
}
