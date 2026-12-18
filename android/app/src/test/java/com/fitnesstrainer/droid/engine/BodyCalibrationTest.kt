package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.Scan
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Duration
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.ZoneOffset

/**
 * Kotlin twin of ios's `BodyCalibrationTests.swift`, case for case.
 */
class BodyCalibrationTest {
    private fun date(y: Int, m: Int, d: Int, h: Int = 8): Instant =
        LocalDateTime.of(y, m, d, h, 0).atZone(ZoneId.systemDefault()).toInstant()

    /**
     * Builds a fixture `Instant` from explicit UTC components, independent of the machine's
     * local timezone — for pinning `anchors(timeZone:)` itself, [date] above (which reads
     * the system default zone) would be circular.
     */
    private fun utcDate(y: Int, m: Int, d: Int, h: Int, min: Int = 0): Instant =
        LocalDateTime.of(y, m, d, h, min).toInstant(ZoneOffset.UTC)

    private fun scan(y: Int, m: Int, d: Int, fatPct: Double) = Scan(
        date = "%04d-%02d-%02d".format(y, m, d),
        method = "dexa",
        weightLb = 160.0,
        fatLb = 40.0,
        leanBmcLb = 120.0,
        fatPct = fatPct,
        vatG = 400,
        bmdTotal = 1.1,
        bmdTScore = 0.0,
    )

    private fun reading(at: Instant, fatPct: Double) = BodyCalibration.Reading(date = at, bodyFatPct = fatPct)

    @Test
    fun `no scans means uncalibrated`() {
        val correction = BodyCalibration.correctedFatPct(reading(date(2026, 2, 14), 16.0), emptyList())
        val uncal = correction as BodyCalibration.Correction.Uncalibrated
        assertEquals(16.0, uncal.raw, 0.001)
    }

    @Test
    fun `scan with no same-day reading contributes no anchor`() {
        val anchors = BodyCalibration.anchors(
            listOf(scan(2025, 1, 10, 25.0)),
            listOf(reading(date(2026, 2, 14), 16.0)), // 13 months later
        )
        assertTrue(anchors.isEmpty())
    }

    @Test
    fun `scan with same-day reading yields offset`() {
        val anchors = BodyCalibration.anchors(
            listOf(scan(2026, 2, 14, 24.0)),
            listOf(reading(date(2026, 2, 14), 16.0)),
        )
        assertEquals(1, anchors.size)
        assertEquals(8.0, anchors[0].offsetPct, 0.01)
    }

    @Test
    fun `single anchor applies flat everywhere`() {
        val anchors = BodyCalibration.anchors(
            listOf(scan(2026, 2, 14, 24.0)),
            listOf(reading(date(2026, 2, 14), 16.0)),
        )
        val correction = BodyCalibration.correctedFatPct(reading(date(2026, 2, 21), 18.0), anchors)
        val corrected = correction as BodyCalibration.Correction.Corrected
        assertEquals(18.0, corrected.raw, 0.001)
        assertEquals(26.0, corrected.value, 0.01)
        assertFalse(corrected.stale)
    }

    @Test
    fun `two anchors interpolate`() {
        val anchors = BodyCalibration.anchors(
            listOf(scan(2025, 1, 10, 25.0), scan(2026, 2, 14, 24.0)),
            listOf(reading(date(2025, 1, 10), 20.0), reading(date(2026, 2, 14), 16.0)),
        )
        // Offset at first anchor: +5.0. Offset at second: +8.0. Midpoint date -> midpoint offset.
        // The gap between the two anchor dates is 400 real days; derive the midpoint from the
        // anchors themselves rather than hardcoding a day count that would silently go stale.
        val firstAnchor = date(2025, 1, 10)
        val secondAnchor = date(2026, 2, 14)
        val totalDays = Duration.between(firstAnchor, secondAnchor).toDays()
        val midpoint = firstAnchor.plus(Duration.ofDays(totalDays / 2))
        val correction = BodyCalibration.correctedFatPct(reading(midpoint, 20.0), anchors)
        val corrected = correction as BodyCalibration.Correction.Corrected
        assertEquals(20.0 + 6.5, corrected.value, 0.2)
    }

    @Test
    fun `the day after the scan does not pair`() {
        // The pairing rule is same calendar day, not a +/-24h span. Midnight on the 4th is 16h
        // from an 08:00 scan-day reading and would have paired under the old span rule — from
        // one side here and from both sides on ios, because droid stores a reading at
        // start-of-day and ios at capture time.
        val anchors = BodyCalibration.anchors(
            listOf(scan(2026, 2, 14, 24.0)),
            listOf(reading(date(2026, 2, 15, 0), 16.0)),
        )
        assertTrue(anchors.isEmpty())
    }

    @Test
    fun `any time on the scan day pairs`() {
        // The other end of the same rule: a late-evening reading is still the scan's day.
        val anchors = BodyCalibration.anchors(
            listOf(scan(2026, 2, 14, 24.0)),
            listOf(reading(date(2026, 2, 14, 23), 16.0)),
        )
        assertEquals(1, anchors.size)
    }

    @Test
    fun `the earliest reading of the scan day is the one that pairs`() {
        // Two readings on the scan's day: the rule picks the earliest rather than leaving it to
        // list order, which is what made the tie here a coin toss.
        val anchors = BodyCalibration.anchors(
            listOf(scan(2026, 2, 14, 24.0)),
            listOf(reading(date(2026, 2, 14, 21), 19.0), reading(date(2026, 2, 14, 7), 16.0)),
        )
        assertEquals(1, anchors.size)
        assertEquals(8.0, anchors[0].offsetPct, 0.01)
    }

    @Test
    fun `timezone parameter controls scan date parsing`() {
        // Pins that `timeZone` is actually injected into date-string parsing rather than read
        // from the system default internally. Same scan date string, same reading instant, two
        // far-apart fixed zones -- the outcome must differ, and it must differ the way the
        // arithmetic says, not just "differently somehow".
        val kiritimati = ZoneId.of("Pacific/Kiritimati") // UTC+14
        val farWest = ZoneId.of("Etc/GMT+12") // UTC-12
        val readingInstant = utcDate(2026, 2, 14, 11, 0) // 2026-02-14T11:00:00Z

        // Under UTC+14 the reading instant is 2026-02-15T01:00 local -- the scan's own day.
        val pairedUnderKiritimati = BodyCalibration.anchors(
            listOf(scan(2026, 2, 15, 24.0)),
            listOf(reading(readingInstant, 16.0)),
            kiritimati,
        )
        assertEquals(1, pairedUnderKiritimati.size)

        // Under UTC-12 the same instant is 2026-02-13T23:00 local -- two days off the scan.
        val unpairedUnderFarWest = BodyCalibration.anchors(
            listOf(scan(2026, 2, 15, 24.0)),
            listOf(reading(readingInstant, 16.0)),
            farWest,
        )
        assertTrue(unpairedUnderFarWest.isEmpty())
    }

    @Test
    fun `anchor older than 180 days is flagged stale`() {
        val anchors = BodyCalibration.anchors(
            listOf(scan(2026, 2, 14, 24.0)),
            listOf(reading(date(2026, 2, 14), 16.0)),
        )
        val farLater = date(2026, 2, 14).plus(Duration.ofDays(200))
        val correction = BodyCalibration.correctedFatPct(reading(farLater, 18.0), anchors)
        val corrected = correction as BodyCalibration.Correction.Corrected
        assertTrue(corrected.stale)
    }
}
