package com.fitnesstrainer.droid.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate

/**
 * Kotlin twin of ios's `TrendCorrectionTests.swift`, case for case.
 */
class TrendCorrectionTest {
    private fun date(daysAgo: Long): LocalDate = LocalDate.now().minusDays(daysAgo)

    @Test
    fun `fewer than ten readings returns null`() {
        val readings = (0 until 5).map { date(it * 2L) to 40.0 }
        val result = TrendCorrection.suggest(readings = readings, targetLbPerWeek = -0.5)
        assertNull(result)
    }

    @Test
    fun `on pace returns null`() {
        // 21 days, losing exactly 0.5 lb fat mass/week -> 1.5 lb over the window
        val readings = (0 until 21).map { day -> date((20 - day).toLong()) to 40.0 - day * (1.5 / 20) }
        val result = TrendCorrection.suggest(readings = readings, targetLbPerWeek = -0.5)
        assertNull(result)
    }

    @Test
    fun `off pace suggests deficit increase`() {
        // Flat weight over 21 days against a -0.5 lb/week target -> behind pace
        val readings = (0 until 21).map { day -> date((20 - day).toLong()) to 40.0 }
        val result = TrendCorrection.suggest(readings = readings, targetLbPerWeek = -0.5)
        assertNotNull(result)
        assertTrue(result!!.deltaKcal < 0)
    }

    @Test
    fun `ahead of pace suggests easing up`() {
        // Losing 2x the target rate -> ease off, positive delta
        val readings = (0 until 21).map { day -> date((20 - day).toLong()) to 40.0 - day * (3.0 / 20) }
        val result = TrendCorrection.suggest(readings = readings, targetLbPerWeek = -0.5)
        assertNotNull(result)
        assertTrue(result!!.deltaKcal > 0)
    }

    @Test
    fun `all readings on one calendar day returns null`() {
        // LocalDate already truncates to whole days, so this is the Kotlin side of the parity
        // fix pinned on ios: ten same-day readings must not read as a real span.
        val today = LocalDate.now()
        val readings = (0 until 10).map { i -> today to 40.0 + i * 0.1 }
        val result = TrendCorrection.suggest(readings = readings, targetLbPerWeek = -0.5)
        assertNull(result)
    }

    @Test
    fun `exact tie rounds away from zero`() {
        // Flat readings -> actualLbPerWeek is exactly 0, so gapLbPerWeek is exactly the
        // literal target below and deltaKcal lands on the exact tie -250.5, which must round
        // to -251 (away from zero), not -250 (roundToInt()'s default, toward positive infinity).
        val readings = (0 until 10).map { i -> date((9 - i).toLong()) to 40.0 }
        val result = TrendCorrection.suggest(readings = readings, targetLbPerWeek = -0.501)
        assertEquals(-251, result?.deltaKcal)
    }
}
