package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.Calibration
import com.fitnesstrainer.droid.plan.Scan
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate

/**
 * Kotlin twin of ios's `BodyCompositionTests.swift`, case for case.
 *
 * The scans and constants here are round example numbers, not anyone's real readings: two scans
 * 400 days apart with 2.0 lb of lean gained between them, so the fitted drift is exactly
 * 0.005 lb/day. A catalog with no scans and no calibration is what the no-estimate cases below
 * stand in for.
 */
class BodyCompositionTest {
    private val firstScan = Scan(
        date = "2025-01-10",
        method = "dexa",
        weightLb = 160.0,
        fatLb = 40.0,
        leanBmcLb = 120.0,
        fatPct = 25.0,
        vatG = 400,
        bmdTotal = 1.1,
        bmdTScore = 0.0,
    )
    private val secondScan = Scan(
        date = "2026-02-14",
        method = "dexa",
        weightLb = 160.0,
        fatLb = 38.0,
        leanBmcLb = 122.0,
        fatPct = 23.75,
        vatG = 350,
        bmdTotal = 1.1,
        bmdTScore = 0.0,
    )
    private val calibration = Calibration(weightBiasLb = 1.5, leanDriftLbPerDay = 0.005)

    // MARK: no estimate rather than a wrong one

    @Test
    fun `no calibration means no estimate`() {
        assertNull(BodyComposition.projectedLean(listOf(secondScan), null, LocalDate.of(2026, 2, 16)))
        assertNull(
            BodyComposition.estimate(listOf(secondScan), null, 162.0, LocalDate.of(2026, 2, 16)),
        )
    }

    @Test
    fun `no scan means no estimate`() {
        assertNull(BodyComposition.projectedLean(emptyList(), calibration, LocalDate.of(2026, 2, 16)))
        assertNull(BodyComposition.estimate(emptyList(), calibration, 162.0, LocalDate.of(2026, 2, 16)))
    }

    /**
     * A morning with nothing weighed still has a lean figure, and that asymmetry is why
     * `projectedLean` is a separate entry point: `EnergyTarget`'s lean scaling must not start
     * depending on whether someone stood on the scale.
     */
    @Test
    fun `a missing scale weight costs the estimate but not the projection`() {
        assertNotNull(
            BodyComposition.projectedLean(listOf(secondScan), calibration, LocalDate.of(2026, 2, 16)),
        )
        assertNull(
            BodyComposition.estimate(listOf(secondScan), calibration, null, LocalDate.of(2026, 2, 16)),
        )
    }

    @Test
    fun `an unparseable scan date yields no estimate`() {
        val broken = secondScan.copy(date = "February 14, 2026")
        assertNull(BodyComposition.projectedLean(listOf(broken), calibration, LocalDate.of(2026, 2, 16)))
    }

    // MARK: the arithmetic

    /**
     * Two days past the second scan at a 162.0 lb scale weight: the bias comes off the weight,
     * two days of drift go onto the lean, and fat is the remainder.
     */
    @Test
    fun `composition two days after the second scan`() {
        val estimate = BodyComposition.estimate(
            listOf(firstScan, secondScan),
            calibration,
            162.0,
            LocalDate.of(2026, 2, 16),
        )!!
        assertEquals(2L, estimate.daysSinceScan)
        assertEquals(160.5, estimate.trueWeightLb, 0.0001)
        assertEquals(122.01, estimate.trueLeanLb, 0.0001)
        assertEquals(38.49, estimate.trueFatLb, 0.0001)
        assertEquals(23.9813, estimate.trueFatPct, 0.001)
        assertFalse(estimate.stale)
        assertFalse(estimate.clamped)
    }

    @Test
    fun `lean drift accumulates and fat absorbs it`() {
        val near = BodyComposition.estimate(
            listOf(secondScan),
            calibration,
            162.0,
            LocalDate.of(2026, 2, 14),
        )!!
        val later = BodyComposition.estimate(
            listOf(secondScan),
            calibration,
            162.0,
            LocalDate.of(2026, 5, 25),
        )!!
        assertEquals(100L, later.daysSinceScan)
        assertEquals(0.5, later.trueLeanLb - near.trueLeanLb, 0.0001)
        assertEquals(0.5, near.trueFatLb - later.trueFatLb, 0.0001)
        // Weight is untouched by the drift — it comes from the scale, minus a constant.
        assertEquals(near.trueWeightLb, later.trueWeightLb, 0.0001)
    }

    @Test
    fun `the newest scan anchors regardless of list order`() {
        val forward = BodyComposition.projectedLean(
            listOf(firstScan, secondScan),
            calibration,
            LocalDate.of(2026, 2, 14),
        )!!
        val reversed = BodyComposition.projectedLean(
            listOf(secondScan, firstScan),
            calibration,
            LocalDate.of(2026, 2, 14),
        )!!
        assertEquals(122.0, forward.leanLb, 0.0001)
        assertEquals(forward.leanLb, reversed.leanLb, 0.0001)
        assertEquals(0L, forward.daysSinceScan)
    }

    /**
     * The 400-day span the drift was fitted over, re-run: projecting the first scan forward must
     * land on the second scan's measured lean. This is the model's own definition and it is what
     * makes the constant checkable rather than a magic number.
     */
    @Test
    fun `projecting the first scan forward reaches the second`() {
        val projection = BodyComposition.projectedLean(
            listOf(firstScan),
            calibration,
            LocalDate.of(2026, 2, 14),
        )!!
        assertEquals(400L, projection.daysSinceScan)
        assertEquals(secondScan.leanBmcLb, projection.leanLb, 0.01)
    }

    // MARK: guards

    /** Both sides of 180 days, because a boundary asserted from one side passes an inverted one. */
    @Test
    fun `staleness fires past one hundred and eighty days`() {
        val fresh = BodyComposition.projectedLean(
            listOf(secondScan),
            calibration,
            LocalDate.of(2026, 8, 13),
        )!!
        assertEquals(180L, fresh.daysSinceScan)
        assertFalse(fresh.stale)

        val stale = BodyComposition.projectedLean(
            listOf(secondScan),
            calibration,
            LocalDate.of(2026, 8, 14),
        )!!
        assertEquals(181L, stale.daysSinceScan)
        assertTrue(stale.stale)
    }

    /**
     * Lean above total weight is not a body. Clamp and flag rather than emit a negative fat mass
     * — which is what an unguarded model does after enough years of drift, or on a morning
     * weighed several pounds light.
     */
    @Test
    fun `lean is clamped to weight and fat never goes negative`() {
        val estimate = BodyComposition.estimate(
            listOf(secondScan),
            calibration,
            112.0,
            LocalDate.of(2026, 2, 14),
        )!!
        assertTrue(estimate.clamped)
        assertEquals(estimate.trueWeightLb, estimate.trueLeanLb, 0.0001)
        assertEquals(0.0, estimate.trueFatLb, 0.0001)
        assertEquals(0.0, estimate.trueFatPct, 0.0001)
    }

    @Test
    fun `a non-positive true weight yields no estimate`() {
        assertNull(
            BodyComposition.estimate(listOf(secondScan), calibration, 1.5, LocalDate.of(2026, 2, 14)),
        )
    }
}
