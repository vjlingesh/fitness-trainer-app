package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.PlanDates
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate

/**
 * "Four days a week" only means something if a missed day moves rather than vanishes.
 *
 * The Kotlin twin of `ios/FitnessTrainerTests/WeeklyQuotaTests.swift`, case for case.
 */
class WeeklyQuotaTest {
    /** Monday 2026-07-27 through Sunday 2026-08-02. */
    private fun day(offset: Int): LocalDate = LocalDate.of(2026, 7, 27).plusDays(offset.toLong())

    private fun key(offset: Int): String = PlanDates.key(day(offset))

    private fun status(offset: Int, taken: List<Int>, target: Int = 4): WeeklyQuota.Status =
        WeeklyQuota.status(target = target, on = day(offset), takenDays = taken.map(::key).toSet())

    @Test
    fun `no target means every day`() {
        assertTrue(WeeklyQuota.status(target = 0, on = day(0), takenDays = emptySet()).due)
    }

    /**
     * Walk the week the way it is actually lived: take the dose on the days it is asked for, and
     * see which days those are. Asking a static question of an empty week instead just measures
     * the catch-up rule.
     */
    private fun daysAsked(target: Int, skipping: Set<Int> = emptySet()): List<Int> {
        val taken = mutableSetOf<Int>()
        val asked = mutableListOf<Int>()
        for (offset in 0..6) {
            if (!status(offset, taken.toList(), target).due) continue
            asked += offset
            if (offset !in skipping) taken += offset
        }
        return asked
    }

    @Test
    fun `four a week spreads rather than bunching`() {
        assertEquals("Mon, Wed, Fri, Sun", listOf(0, 2, 4, 6), daysAsked(target = 4))
    }

    @Test
    fun `a taken day is not asked for again`() {
        assertFalse("already ticked today", status(0, listOf(0)).due)
    }

    @Test
    fun `hitting the target ends the week`() {
        // Four taken by Thursday: Friday and the weekend are clear.
        for (offset in 4..6) {
            assertFalse("day $offset still asked", status(offset, listOf(0, 1, 2, 3)).due)
        }
    }

    @Test
    fun `missed doses catch up at the end of the week`() {
        // Nothing taken by Thursday: four doses owed, four days left, so every remaining day
        // becomes mandatory instead of the week quietly ending at two.
        for (offset in 3..6) {
            val state = status(offset, emptyList())
            assertTrue("day $offset should be due", state.due)
            assertTrue("day $offset should be flagged as catch-up", state.mustCatchUp)
        }
    }

    @Test
    fun `a missed dose is recovered later in the week`() {
        // Skip the Monday it asks for. The week still delivers four asks, and picks up the extra
        // day rather than quietly ending at three.
        val asked = daysAsked(target = 4, skipping = setOf(0))
        assertEquals("one extra ask to replace the skipped dose", 5, asked.size)
        assertTrue(
            "the miss lands on a day that was otherwise off",
            5 in asked || 3 in asked,
        )
    }

    @Test
    fun `the last day is flagged when the week is about to be missed`() {
        // Two taken, Sunday left, two still owed: the week is no longer recoverable after today,
        // and the row should say so.
        val sunday = status(6, listOf(0, 2))
        assertTrue(sunday.due)
        assertTrue("Sunday is the last chance to reach four", sunday.mustCatchUp)
    }

    @Test
    fun `the week is counted rather than the rolling seven days`() {
        // Doses from the previous week do not pay for this one.
        val lastWeek = (-7..-1).map(::key).toSet()
        assertTrue(WeeklyQuota.status(target = 4, on = day(0), takenDays = lastWeek).due)
    }

    @Test
    fun `the summary reads as progress`() {
        assertEquals("2 of 4 this week", status(4, listOf(0, 2)).summary)
    }

    @Test
    fun `a three a week target is also spread`() {
        assertEquals("Mon, Thu, Sun", listOf(0, 3, 6), daysAsked(target = 3))
    }

    @Test
    fun `a week of nothing becomes mandatory once the days run out`() {
        // Never ticking anything: the early days follow the spread, then every remaining day
        // turns mandatory as the arithmetic tightens.
        val asked = (0..6).filter { status(it, emptyList()).due }
        assertEquals(listOf(0, 2, 3, 4, 5, 6), asked)
        assertTrue("four owed, four days left", status(3, emptyList()).mustCatchUp)
        assertFalse("still slack on Wednesday", status(2, emptyList()).mustCatchUp)
    }

    /**
     * Not in the Swift file, and here because the two languages disagree about a tie.
     *
     * Five a week is the first target whose even spread lands on a half — 1.5 and 4.5 — and
     * Swift's `round` takes ties away from zero while `kotlin.math.round` takes them to the
     * nearest even integer. `roundToInt` is what matches, and this is what says so.
     */
    @Test
    fun `a five a week target rounds its ties the way Swift does`() {
        assertEquals(setOf(0, 2, 3, 5, 6), WeeklyQuota.preferredDays(5))
    }

    @Test
    fun `seven or more a week is every day`() {
        assertEquals((0..6).toSet(), WeeklyQuota.preferredDays(7))
    }
}
