package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.DayShape
import com.fitnesstrainer.droid.plan.Modality
import com.fitnesstrainer.droid.plan.MonthEvent
import com.fitnesstrainer.droid.plan.MonthWeek
import com.fitnesstrainer.droid.plan.Monthly
import com.fitnesstrainer.droid.plan.PlanDates
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate

/**
 * The periodic layer, which the Android planner never placed.
 *
 * Week-of-month lives in `monthly.yaml` rather than as a field on a `day.yaml` event, because
 * `day.yaml` describes the shape of every day and "third week of the month" is not that. Only
 * items pinned to a weekday are placed — a count with no date belongs on the More tab, since
 * putting it on an arbitrary day invents one.
 *
 * The Kotlin twin of the loop in `DayPlanner.swift`.
 */
class DayPlannerMonthlyTest {
    /** Sunday 20 September 2026 — week 3 by `PlanDates.weekOfMonth`, which is the bundled catalog's massage day. */
    private val sunday: LocalDate = LocalDate.of(2026, 9, 20)

    private val shape = DayShape(wakeDefault = "07:00", bedTarget = "23:00")

    private val massage = Modality(
        id = "massage",
        name = "Sports massage",
        frequency = "monthly",
        timingRule = "Away from a heavy session",
    )

    private fun monthly(vararg events: MonthEvent, week: Int = 3) =
        Monthly(weeks = listOf(MonthWeek(week = week, events = events.toList())))

    private fun plan(monthly: Monthly, recovery: List<Modality> = listOf(massage)) =
        DayPlanner.plan(
            date = sunday,
            wake = null,
            shape = shape,
            slots = emptyList(),
            meals = emptyList(),
            supplements = emptyList(),
            monthly = monthly,
            recovery = recovery,
        )

    @Test
    fun `a day-pinned monthly event lands at wake plus four hours`() {
        val events = plan(monthly(MonthEvent(ref = "massage", day = "Sun", note = "Left shoulder.")))
        val row = events.single { it.id == "monthly.massage" }

        assertEquals(DayPlanner.PlannedEvent.Kind.ROUTINE, row.kind)
        assertEquals("Sports massage", row.title)
        assertEquals("Left shoulder.", row.detail)
        assertEquals(sunday.atTime(11, 0), row.time)
        assertTrue("the month offers this rather than expecting it today", row.optional)
    }

    @Test
    fun `an event with no note falls back to the modality's timing rule`() {
        val events = plan(monthly(MonthEvent(ref = "massage", day = "Sun")))
        assertEquals("Away from a heavy session", events.single { it.id == "monthly.massage" }.detail)
    }

    @Test
    fun `a different week of the month places nothing`() {
        val events = plan(monthly(MonthEvent(ref = "massage", day = "Sun"), week = 2))
        assertTrue(events.none { it.id.startsWith("monthly.") })
    }

    @Test
    fun `a different weekday places nothing`() {
        val events = plan(monthly(MonthEvent(ref = "massage", day = "Wed")))
        assertTrue(events.none { it.id.startsWith("monthly.") })
    }

    @Test
    fun `an unpinned count places nothing`() {
        // Most of the month is "twice, sometime". Inventing a date for it would be a lie, and
        // an empty `day` matches no `dayKey`.
        val events = plan(monthly(MonthEvent(ref = "massage", count = 2)))
        assertTrue(events.none { it.id.startsWith("monthly.") })
    }

    @Test
    fun `a ref with no modality behind it is dropped rather than rendered blank`() {
        val events = plan(monthly(MonthEvent(ref = "sauna", day = "Sun")), recovery = emptyList())
        assertTrue(events.none { it.id.startsWith("monthly.") })
    }

    @Test
    fun `a day naming its own key is what places it`() {
        // Guards the one thing a rename would break silently: `MonthEvent.day` is matched
        // against `PlanDates.dayKey`, the short "Mon" … "Sun" form the exporter writes.
        assertEquals("Sun", PlanDates.dayKey(sunday))
    }
}
