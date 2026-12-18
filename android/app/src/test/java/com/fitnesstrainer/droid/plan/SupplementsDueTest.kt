package com.fitnesstrainer.droid.plan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate

/**
 * What is actually due today, as opposed to the whole stack.
 *
 * The catalog states four preconditions and until FT-026 the Android app honoured none of them:
 * `standby` items were listed every morning, the pre- and post-workout doses were listed on rest
 * days with nothing to hang off, and a `per_week` item was listed all seven days. The Kotlin twin
 * of `PlanStore.supplements(on:tickDays:training:)`.
 */
class SupplementsDueTest {
    /** Monday 2026-07-27 through Sunday 2026-08-02, the week `WeeklyQuotaTest` walks. */
    private fun day(offset: Int): LocalDate = LocalDate.of(2026, 7, 27).plusDays(offset.toLong())

    private val plan = Plan(
        phases = listOf(
            Phase(
                id = "a",
                startsOn = "2026-01-01",
                week = listOf(
                    DayTemplate(
                        day = "Mon",
                        slots = listOf(Slot(kind = "strength", title = "Lower", countsAsTraining = true)),
                    ),
                    DayTemplate(day = "Tue", slots = listOf(Slot(kind = "rest", title = "Rest"))),
                ),
            ),
        ),
        supplements = listOf(
            Supplement(id = "d3", name = "D3", frequency = "daily", daySlot = "morning"),
            Supplement(id = "ashwagandha", name = "Ashwagandha", frequency = "as_needed", standby = true),
            Supplement(id = "collagen", name = "Collagen", frequency = "training_days", daySlot = "pre_workout"),
            Supplement(id = "whey", name = "Whey", frequency = "as_needed", daySlot = "post_workout"),
            Supplement(id = "iron", name = "Iron", frequency = "daily", perWeek = 3, daySlot = "waking"),
        ),
    )

    private fun dueIds(offset: Int, tickDays: Map<String, Set<String>> = emptyMap(), training: Boolean? = null) =
        plan.supplementsDue(day(offset), tickDays, training).map { it.id }

    @Test
    fun `a standby item is never due`() {
        // Owned or offered, deliberately not scheduled — on a training day or any other.
        assertFalse("ashwagandha" in dueIds(0, training = true))
        assertFalse("ashwagandha" in dueIds(1, training = false))
    }

    @Test
    fun `a training-day supplement is dropped on a rest day`() {
        assertTrue("collagen" in dueIds(0, training = true))
        assertFalse("collagen" in dueIds(1, training = false))
    }

    @Test
    fun `a workout-slot supplement is dropped on a rest day whatever its frequency`() {
        // `whey` is `as_needed`, not `training_days` — the `day_slot` rule is what drops it. A
        // rest day has no post-workout for it to follow, so it would be listed and never placed.
        assertTrue("whey" in dueIds(0, training = true))
        assertFalse("whey" in dueIds(1, training = false))
    }

    @Test
    fun `a null training flag reads the weekday template`() {
        // What a caller with no log rows can do. Monday plans a strength slot, Tuesday does not.
        assertTrue("collagen" in dueIds(0))
        assertFalse("collagen" in dueIds(1))
    }

    @Test
    fun `an empty tick map ignores quotas`() {
        // The plan's shape rather than today's obligations — the caller has no history to spread
        // against, so every quota item is offered.
        for (offset in 0..6) assertTrue("day $offset dropped iron", "iron" in dueIds(offset))
    }

    @Test
    fun `a quota supplement is only due on its spread days`() {
        // Three a week with nothing taken: Monday and Thursday from the even spread, then the
        // weekend turns mandatory as the days run out. Tuesday and Wednesday are off.
        val ticks = mapOf("iron" to emptySet<String>())
        assertEquals(
            listOf(0, 3, 4, 5, 6),
            (0..6).filter { "iron" in dueIds(it, ticks) },
        )
    }

    @Test
    fun `a daily supplement is untouched by any of it`() {
        assertTrue("d3" in dueIds(1, mapOf("iron" to emptySet()), training = false))
    }
}
