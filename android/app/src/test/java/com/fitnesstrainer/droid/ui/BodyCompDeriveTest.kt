package com.fitnesstrainer.droid.ui

import com.fitnesstrainer.droid.data.ScaleLog
import com.fitnesstrainer.droid.plan.Calibration
import com.fitnesstrainer.droid.plan.PlanDates
import com.fitnesstrainer.droid.plan.Scan
import com.fitnesstrainer.droid.ui.screens.derive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate

/**
 * Kotlin twin of ios's `BodyCompViewTests.swift`.
 *
 * `TrendCorrection` takes the first and last of whatever list it is handed, so the "21-day
 * trailing" window only exists if the caller applies it. It didn't: `derive` passed every reading
 * ever logged, which made `MINIMUM_READINGS` a lifetime count and turned the trend into
 * January-versus-this-morning after a year.
 */
class BodyCompDeriveTest {
    private val today: LocalDate = LocalDate.of(2026, 2, 14)

    private fun reading(daysAgo: Long, weightLb: Double = 162.0, fatPct: Double = 18.0) = ScaleLog(
        dayKey = PlanDates.key(today.minusDays(daysAgo)),
        stampedAt = 0L,
        weightLb = weightLb,
        bodyFatPct = fatPct,
        source = "manual",
    )

    @Test
    fun `readings older than the window are excluded`() {
        // Twelve readings, five days apart: twelve in the log, five inside 21 days. The minimum
        // of ten must be measured against the window, so no suggestion fires.
        val readings = (0 until 12).map { reading(it * 5L) }
        val derived = derive(readings, scans = emptyList(), calibration = null, today = today)
        assertNull(derived.trendSuggestion)
        // Every reading still charts — the window is the trend's, not the chart's.
        assertEquals(12, derived.corrected.size)
    }

    @Test
    fun `twelve readings inside the window still fire`() {
        // The control for the case above: same count, same flat fat mass against a -0.5 lb/week
        // target, all inside the window. Without this, a null from a broken window and a null
        // from a broken engine look the same.
        val readings = (0 until 12).map { reading(it.toLong()) }
        val derived = derive(readings, scans = emptyList(), calibration = null, today = today)
        assertNotNull(derived.trendSuggestion)
    }

    private val scan = Scan(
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

    /**
     * The trend is over *weight* now, so a body-fat column that moves the wrong way must not
     * reach it. Twelve readings inside the window, weight falling steadily, body fat rising: the
     * old corrected-fat-mass series would have read this as gaining and suggested the opposite
     * correction.
     */
    @Test
    fun `the trend reads weight and not the body fat column`() {
        val readings = (0 until 12).map { i ->
            reading(11L - i, weightLb = 160.0 - i * 0.5, fatPct = 17.0 + i * 0.3)
        }
        val derived = derive(readings, listOf(scan), calibration, today)
        // Losing ~2.1 lb/week against a -0.5 lb/week target: ahead of pace, so ease up.
        assertNotNull(derived.trendSuggestion)
        assertTrue(derived.trendSuggestion!!.deltaKcal > 0)
    }

    /**
     * A constant weight bias cancels out of a slope, so the suggestion must be identical with and
     * without a calibration. That is what makes the trend robust to the calibration being a
     * little wrong, and it is the property a fat-mass series never had.
     */
    @Test
    fun `the weight bias does not change the suggestion`() {
        val readings = (0 until 12).map { i -> reading(11L - i, weightLb = 160.0 - i * 0.5) }
        val withCalibration = derive(readings, listOf(scan), calibration, today)
        val without = derive(readings, listOf(scan), calibration = null, today = today)
        assertEquals(
            withCalibration.trendSuggestion?.deltaKcal,
            without.trendSuggestion?.deltaKcal,
        )
    }

    /**
     * A catalog with no calibration and no scans. No estimate at all — not a zeroed one, and not
     * another catalog's numbers. The raw reading is still carried so the screen can show what
     * was logged.
     */
    @Test
    fun `no calibration means no estimate`() {
        val derived = derive(listOf(reading(0L)), scans = emptyList(), calibration = null, today = today)
        assertNull(derived.estimate)
        assertEquals(18.0, derived.latestReading!!.bodyFatPct, 0.0001)
    }

    /** The control: with both halves present the headline exists and is not the scale's 18.0%. */
    @Test
    fun `with a scan and calibration the headline is modelled`() {
        val derived = derive(listOf(reading(0L)), listOf(scan), calibration, today)
        assertNotNull(derived.estimate)
        assertTrue(derived.estimate!!.trueFatPct > 20.0)
    }
}
