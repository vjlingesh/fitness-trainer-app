package com.fitnesstrainer.droid.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * A night lives on one row because it is keyed by the morning it ends on. [SleepLog.hours] is
 * the only thing that reads both ends, so it is where that keying either works or doesn't.
 */
class SleepLogTest {
    private fun night(slept: Long?, woke: Long?) =
        SleepLog(dayKey = "2026-08-29", sleptAt = slept, wakeAt = woke)

    private val h = 3_600_000L

    @Test
    fun `a full night reports its length`() {
        assertEquals(8.0, night(0, 8 * h).hours!!, 0.001)
    }

    @Test
    fun `half a night reports nothing rather than guessing the other end`() {
        // The normal overnight state: bedtime stamped, morning not yet. Reporting a number here
        // would mean inventing a wake time that hasn't happened.
        assertNull(night(0, null).hours)
        assertNull(night(null, 8 * h).hours)
    }

    @Test
    fun `a wake before the bedtime is refused rather than reported negative`() {
        // Two stamps that can't both be right — a bedtime written onto the wrong day's row is
        // exactly how this happens. Better to show nothing than "-14.0 h".
        assertNull(night(8 * h, 0).hours)
    }

    @Test
    fun `a night of no length at all is not reported`() {
        assertNull(night(5 * h, 5 * h).hours)
    }
}
