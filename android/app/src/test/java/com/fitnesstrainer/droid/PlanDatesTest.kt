package com.fitnesstrainer.droid

import com.fitnesstrainer.droid.plan.PlanDates
import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.LocalDate

class PlanDatesTest {
    @Test
    fun `day name matches the catalog spelling`() {
        assertEquals("monday", PlanDates.dayName(LocalDate.of(2026, 8, 10)))
    }

    @Test
    fun `week starts on monday`() {
        val week = PlanDates.week(LocalDate.of(2026, 8, 13))
        assertEquals(LocalDate.of(2026, 8, 10), week.first())
        assertEquals(7, week.size)
    }

    @Test
    fun `keys round-trip`() {
        val d = LocalDate.of(2026, 1, 2)
        assertEquals(d, PlanDates.date(PlanDates.key(d)))
    }

    /**
     * `monthly.yaml` states its events per week of the month, and week 3 / Sun is the one
     * day-pinned event the bundled catalog carries. September 2026 opens on a Tuesday, so the first
     * Monday-to-Sunday block is a short one and still counts as week 1.
     */
    @Test
    fun `week of month counts Monday blocks from the first`() {
        assertEquals(1, PlanDates.weekOfMonth(LocalDate.of(2026, 9, 1)))
        assertEquals(1, PlanDates.weekOfMonth(LocalDate.of(2026, 9, 6)))
        assertEquals(2, PlanDates.weekOfMonth(LocalDate.of(2026, 9, 7)))
        assertEquals(3, PlanDates.weekOfMonth(LocalDate.of(2026, 9, 20)))
    }

    @Test
    fun `a month can run to a fifth week, which monthly yaml simply does not place`() {
        assertEquals(5, PlanDates.weekOfMonth(LocalDate.of(2026, 9, 28)))
        assertEquals(5, PlanDates.weekOfMonth(LocalDate.of(2026, 9, 30)))
    }

    @Test
    fun `a month opening on a Sunday gives that day a week of its own`() {
        // 1 February 2026 is a Sunday, so week 1 is one day long and the 2nd starts week 2.
        // Monday-first throughout, like `startOfWeek` — a locale-dependent answer here would
        // disagree with the rest of this file on a Sunday-first device.
        assertEquals(1, PlanDates.weekOfMonth(LocalDate.of(2026, 2, 1)))
        assertEquals(2, PlanDates.weekOfMonth(LocalDate.of(2026, 2, 2)))
    }
}
