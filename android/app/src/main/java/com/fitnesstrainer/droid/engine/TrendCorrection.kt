package com.fitnesstrainer.droid.engine

import java.time.LocalDate
import java.time.temporal.ChronoUnit
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor

/**
 * A proposed kcal adjustment from the trailing trend, never applied automatically. Pure.
 * Kotlin twin of ios's TrendCorrection.swift.
 *
 * Trends weight, not fat mass. It used to take a corrected-fat-mass series, which was
 * derived from the scale's body-fat reading — the one signal two paired DEXA/scale mornings
 * showed to be directionally uninformative over a long span (the scale's reading can move the
 * opposite way to the DEXA's). Weight is the half of the scale that is excellent: the same
 * pairs agreed to within a fraction of a pound across more than a year. A constant weight bias
 * also cancels out of a slope, so this is robust to the calibration being a little wrong in a
 * way a fat-mass series never was.
 * nutrition.yaml's own notes already say what settles it is the 3-week weight trend.
 */
object TrendCorrection {
    data class Suggestion(val deltaKcal: Int, val reason: String)

    private const val MINIMUM_READINGS = 10

    /**
     * ~3500 kcal per lb, the standard estimate used to translate a pace gap into a daily kcal
     * delta. Stated for fat, and applied here to a weight trend: over three weeks on a modest
     * deficit most of a weight change is fat, and the alternative — a fat-mass series off the
     * scale's body-fat reading — is not an approximation but a wrong sign.
     */
    private const val KCAL_PER_LB = 3500.0

    /**
     * [readings]: (date, true weight in lb — scale weight minus the calibration's bias), any
     * order. [targetLbPerWeek]: weight change per week, negative to lose, positive to gain, 0
     * to hold.
     */
    fun suggest(readings: List<Pair<LocalDate, Double>>, targetLbPerWeek: Double): Suggestion? {
        if (readings.size < MINIMUM_READINGS) return null
        val sorted = readings.sortedBy { it.first }
        val first = sorted.first()
        val last = sorted.last()
        val days = ChronoUnit.DAYS.between(first.first, last.first)
        if (days <= 0) return null

        val actualLbPerWeek = (last.second - first.second) / days * 7
        val gapLbPerWeek = targetLbPerWeek - actualLbPerWeek

        if (abs(gapLbPerWeek) < 0.1) return null

        // Round half away from zero, matching Swift's `.rounded(.toNearestOrAwayFromZero)` --
        // roundToInt()'s default (half rounds toward positive infinity) would disagree with
        // Swift on an exact tie.
        val raw = gapLbPerWeek * KCAL_PER_LB / 7
        val deltaKcal = (if (raw >= 0) floor(raw + 0.5) else ceil(raw - 0.5)).toInt()
        val direction = if (deltaKcal < 0) "behind pace — reduce" else "ahead of pace — ease up"
        return Suggestion(
            deltaKcal = deltaKcal,
            reason = "Weight trend is $direction by ${"%.1f".format(abs(gapLbPerWeek))} lb/week",
        )
    }
}
