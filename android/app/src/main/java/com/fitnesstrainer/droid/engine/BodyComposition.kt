package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.Calibration
import com.fitnesstrainer.droid.plan.Scan
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException
import java.time.temporal.ChronoUnit
import kotlin.math.abs

/**
 * Today's body composition from a morning scale weight, the newest DEXA scan and the per-person
 * constants in `metrics.calibration`. Pure: values in, a value out. Kotlin twin of ios's
 * BodyComposition.swift.
 *
 * **The scale's body-fat reading is no part of this.** Paired same-morning DEXA/scale readings
 * taken over a year apart showed why. Scale weight tracked the DEXA weight closely at a
 * near-constant bias (e.g. a scale that reads ~1.5 lb high), so scale *weight* is excellent.
 * Composition did not agree: the scale's body-fat reading can move in the opposite direction
 * to the DEXA's, and it registered only a small fraction of a real lean gain. Over a long span
 * that reading is not merely biased, it is directionally uninformative, so no amount of
 * offsetting rescues it.
 *
 * What replaces it is the one signal the scans do carry: lean mass moves slowly and roughly
 * linearly. Project the newest scan's lean forward at the measured rate, subtract it from a
 * de-biased weight, and fat is the remainder.
 *
 *     trueWeight = scaleWeight - weightBiasLb
 *     trueLean   = latestScan.leanBmcLb + leanDriftLbPerDay * daysSince(latestScan)
 *     trueFat    = trueWeight - trueLean
 *
 * Scoring both models by predicting the second DEXA from the first, the additive-offset model
 * [BodyCalibration] implements erred by about 2 lb of fat and this one by a small fraction of a
 * pound. The second figure is partly circular — the drift rate is fitted from those two scans —
 * so the structure is the claim, not the number.
 *
 * A regression on the scale's body fat was considered and must not be built: two scale readings
 * a few tenths of a point apart leave noise owning the slope, and such a fit predicts absurd
 * body fat at ordinary readings.
 *
 * No scan or no calibration -> no estimate. Null, never zeros and never another person's
 * numbers: a catalog whose `metrics.yaml` ships `scans: []` and authors no `calibration:` stays
 * in that state until its owner has a DEXA.
 */
object BodyComposition {
    /**
     * Lean mass alone, projected forward from the anchoring scan. Separate from [estimate]
     * because this is the figure that scales RMR and it needs no scale reading at all — a
     * morning with nothing weighed still has a lean estimate, and [EnergyTarget] still gets one.
     */
    data class Projection(
        val leanLb: Double,
        val daysSinceScan: Long,
        /**
         * The drift is an extrapolation and gets less trustworthy with distance. Past
         * [STALE_AFTER_DAYS] the screen says so rather than the number quietly aging.
         */
        val stale: Boolean,
    )

    data class Estimate(
        val trueWeightLb: Double,
        val trueLeanLb: Double,
        val trueFatLb: Double,
        val trueFatPct: Double,
        val daysSinceScan: Long,
        val stale: Boolean,
        /**
         * The projection put lean at or above total weight, which is not a body. Lean was
         * clamped to the weight and fat floored at zero — flagged rather than silently emitted,
         * because the honest reading of it is "the drift has run past reality".
         */
        val clamped: Boolean,
    )

    /**
     * Same threshold [BodyCalibration] uses for a stale anchor, and the same reason: past half a
     * year the thing being carried forward is a guess about a body that has moved.
     */
    const val STALE_AFTER_DAYS = 180L

    private val FORMATTER: DateTimeFormatter = DateTimeFormatter.ofPattern("yyyy-MM-dd")

    /**
     * Newest scan by ISO date. Sorted here rather than at each call site so the two callers
     * (macros and the body-comp screen) cannot disagree about which scan anchors the model.
     */
    fun latestScan(scans: List<Scan>): Scan? = scans.maxByOrNull { it.date }

    fun projectedLean(scans: List<Scan>, calibration: Calibration?, today: LocalDate): Projection? {
        if (calibration == null) return null
        val scan = latestScan(scans) ?: return null
        val scanDay = try {
            LocalDate.parse(scan.date, FORMATTER)
        } catch (e: DateTimeParseException) {
            // An unparseable date must not silently become day zero: it becomes no estimate,
            // the same answer as no scan. Same guard `BodyCalibration.anchors` carries.
            return null
        }
        val days = ChronoUnit.DAYS.between(scanDay, today)
        return Projection(
            leanLb = scan.leanBmcLb + calibration.leanDriftLbPerDay * days,
            daysSinceScan = days,
            stale = abs(days) > STALE_AFTER_DAYS,
        )
    }

    /** The whole picture, which additionally needs today's raw scale weight. */
    fun estimate(
        scans: List<Scan>,
        calibration: Calibration?,
        scaleWeightLb: Double?,
        today: LocalDate,
    ): Estimate? {
        if (calibration == null || scaleWeightLb == null) return null
        val projection = projectedLean(scans, calibration, today) ?: return null

        val weight = scaleWeightLb - calibration.weightBiasLb
        if (weight <= 0) return null

        val clamped = projection.leanLb > weight
        val lean = if (clamped) weight else projection.leanLb
        val fat = weight - lean
        return Estimate(
            trueWeightLb = weight,
            trueLeanLb = lean,
            trueFatLb = fat,
            trueFatPct = fat / weight * 100,
            daysSinceScan = projection.daysSinceScan,
            stale = projection.stale,
            clamped = clamped,
        )
    }
}
