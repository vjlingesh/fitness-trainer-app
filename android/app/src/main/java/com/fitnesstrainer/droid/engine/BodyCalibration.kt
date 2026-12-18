package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.Scan
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException

/**
 * Turns a DEXA scan plus a same-day scale reading into a correction applied to every other
 * scale reading. Pure: values in, a value out. Kotlin twin of ios's BodyCalibration.swift.
 *
 * Corrects body fat percentage only, never weight — a single anchor confounds a weight
 * offset with clothing and hydration, and weight is only ever compared as a trend, where a
 * constant bias cancels out anyway.
 */
object BodyCalibration {
    /** A scale reading, reduced to what calibration needs from it. */
    data class Reading(val date: Instant, val bodyFatPct: Double)

    /** One DEXA-vs-scale pair: the offset to add to a raw scale reading to approximate DEXA. */
    data class Anchor(val date: Instant, val offsetPct: Double)

    sealed class Correction {
        data class Uncalibrated(val raw: Double) : Correction()

        data class Corrected(val raw: Double, val value: Double, val stale: Boolean) : Correction()
    }

    private val FORMATTER: DateTimeFormatter = DateTimeFormatter.ofPattern("yyyy-MM-dd")

    /**
     * A scan contributes an anchor only when a scale reading falls on the *same calendar day*
     * as it, read in [timeZone]. A 14-month-old scan paired with today's reading would bake 14
     * months of real recomposition into "the offset" — see the design spec's worked example.
     *
     * A calendar day rather than a +/-24h span because the two apps store a reading's time
     * differently — ios keeps the capture instant, droid start-of-day — so the same span meant
     * "the day before but not the day after" there and "day -1, day and day +1, tie broken by
     * row order" here. "Same-day reading" is also what the design spec's prose says, and it is
     * representable identically in both languages.
     */
    fun anchors(
        scans: List<Scan>,
        readings: List<Reading>,
        timeZone: ZoneId = ZoneId.systemDefault(),
    ): List<Anchor> = scans.mapNotNull { scan ->
        val scanDay = try {
            LocalDate.parse(scan.date, FORMATTER)
        } catch (e: DateTimeParseException) {
            return@mapNotNull null
        }
        // Earliest reading of that day when there is more than one: deterministic, and a
        // morning reading is the one a scan appointment is paired with anyway.
        val paired = readings
            .filter { it.date.atZone(timeZone).toLocalDate() == scanDay }
            .minByOrNull { it.date } ?: return@mapNotNull null
        Anchor(date = scanDay.atStartOfDay(timeZone).toInstant(), offsetPct = scan.fatPct - paired.bodyFatPct)
    }

    private const val STALE_AFTER_DAYS = 180.0

    /**
     * Zero anchors -> uncalibrated. One -> that flat offset everywhere. Two or more ->
     * linear interpolation between the anchors bracketing `reading.date`, held flat outside
     * the range.
     */
    fun correctedFatPct(reading: Reading, anchors: List<Anchor>): Correction {
        if (anchors.isEmpty()) return Correction.Uncalibrated(raw = reading.bodyFatPct)
        val sorted = anchors.sortedBy { it.date }

        val offset: Double = if (sorted.size == 1) {
            sorted[0].offsetPct
        } else if (!reading.date.isAfter(sorted.first().date)) {
            sorted.first().offsetPct
        } else if (!reading.date.isBefore(sorted.last().date)) {
            sorted.last().offsetPct
        } else {
            val after = sorted.first { !it.date.isBefore(reading.date) }
            val before = sorted.last { !it.date.isAfter(reading.date) }
            if (after.date == before.date) {
                after.offsetPct
            } else {
                val span = Duration.between(before.date, after.date).toMillis().toDouble()
                val elapsed = Duration.between(before.date, reading.date).toMillis().toDouble()
                val t = elapsed / span
                before.offsetPct + t * (after.offsetPct - before.offsetPct)
            }
        }

        val nearestAnchorDays = sorted.minOf {
            Duration.between(it.date, reading.date).abs().toMillis() / 86_400_000.0
        }
        val stale = nearestAnchorDays > STALE_AFTER_DAYS

        return Correction.Corrected(raw = reading.bodyFatPct, value = reading.bodyFatPct + offset, stale = stale)
    }
}
