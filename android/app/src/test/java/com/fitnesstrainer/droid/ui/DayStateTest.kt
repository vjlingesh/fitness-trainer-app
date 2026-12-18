package com.fitnesstrainer.droid.ui

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate

/**
 * The two rules around stamping a time that are decisions rather than storage.
 */
class DayStateTest {
    private val today: LocalDate = LocalDate.of(2026, 8, 29)

    private fun at(hour: Int, minute: Int = 0) = today.atTime(hour, minute)

    // MARK: - Implied wake

    @Test
    fun `an early wake-anchored tick implies the morning stamp`() {
        // You were up before you took the vitamin. Systematically late, and accepted as such.
        assertTrue(impliesWake(at(7, 30), wakeAnchored = true, existingWake = null))
    }

    @Test
    fun `a tick after the cutoff implies nothing`() {
        // The cutoff protects the sleep figure, which would otherwise report a 21-hour night
        // from an evening tick.
        assertFalse(impliesWake(at(11, 0), wakeAnchored = true, existingWake = null))
        assertFalse(impliesWake(at(21, 0), wakeAnchored = true, existingWake = null))
    }

    @Test
    fun `a bed-anchored tick never implies a morning`() {
        // Taking magnesium at 10pm says nothing about when you got up.
        assertFalse(impliesWake(at(7, 30), wakeAnchored = false, existingWake = null))
    }

    @Test
    fun `an existing stamp is never overwritten`() {
        // There is no field distinguishing an explicit tap from an implied one, and the rule is
        // that only the first of the morning counts either way.
        assertFalse(impliesWake(at(7, 30), wakeAnchored = true, existingWake = at(6, 40)))
    }

    @Test
    fun `the cutoff is the hour breakfast's own cap implies`() {
        assertTrue(impliesWake(at(10, 59), wakeAnchored = true, existingWake = null))
        assertFalse(impliesWake(at(11, 1), wakeAnchored = true, existingWake = null))
    }

    // MARK: - Correcting a recorded time

    @Test
    fun `a correction cannot be in the future`() {
        // A ticked box is a claim of fact, and the sleep figure and the coach both read these
        // times as one.
        val now = at(14, 0)
        assertTrue(isCorrectable(at(13, 0), original = at(12, 0), now = now))
        assertFalse(isCorrectable(at(15, 0), original = at(12, 0), now = now))
    }

    @Test
    fun `a correction cannot leave its own day`() {
        // The day key decides which screen a row appears on, so a cross-midnight correction
        // would make the row vanish from the day being looked at.
        val now = at(23, 30)
        assertTrue(isCorrectable(at(22, 0), original = at(21, 0), now = now))
        assertFalse(
            isCorrectable(
                today.minusDays(1).atTime(23, 0),
                original = at(21, 0),
                now = now,
            ),
        )
    }

    @Test
    fun `now itself is a legitimate correction`() {
        val now = at(14, 0)
        assertTrue(isCorrectable(now, original = at(12, 0), now = now))
    }
}
