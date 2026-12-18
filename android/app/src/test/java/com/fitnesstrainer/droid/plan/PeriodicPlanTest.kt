package com.fitnesstrainer.droid.plan

import com.fitnesstrainer.droid.engine.DayPlanner
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.YearMonth

/**
 * `recovery` and `monthly` shipped in `plan.json` for a long time with nothing on this side
 * modelling them, so the exporter could have changed either shape and no Android test would
 * have noticed. Since FT-026 `DayPlanner` places the day-pinned ones on the timeline as well —
 * `DayPlannerMonthlyTest` covers that arithmetic; this file still covers the wire shape, and
 * the unpinned counts remain a More-tab list because they carry no date to place them on.
 *
 * Reads the exported file off disk, like `BodyMapContractTest`, because `PlanRepository`
 * needs an Android `Context`.
 */
class PeriodicPlanTest {
    private val plan: Plan by lazy {
        val file = File("src/main/assets/plan.json")
        assertTrue(
            "plan.json is missing; run `make android-export` before the tests",
            file.exists(),
        )
        Json { ignoreUnknownKeys = true }.decodeFromString(Plan.serializer(), file.readText())
    }

    @Test
    fun `the bundled plan actually carries recovery modalities`() {
        // A default of emptyList() means a decode failure and a wrong wire key look identical
        // on screen — both give a blank section. This is the check that tells them apart.
        assertTrue("no recovery modalities decoded", plan.recovery.isNotEmpty())
        val sleep = plan.recoveryById["sleep"]
        assertTrue("expected a 'sleep' modality", sleep != null)
        assertTrue("modality decoded without a name", sleep!!.name.isNotBlank())
        assertTrue("modality decoded without a frequency", sleep.frequency.isNotBlank())
    }

    @Test
    fun `the month decodes with its weeks and their events`() {
        assertTrue("no monthly weeks decoded", plan.monthly.weeks.isNotEmpty())
        val events = plan.monthly.weeks.flatMap { it.events }
        assertTrue("no monthly events decoded", events.isNotEmpty())
        assertTrue("every event should carry a ref", events.all { it.ref.isNotBlank() })
    }

    @Test
    fun `every monthly event refs a modality that exists`() {
        // A ref with no modality behind it renders as a blank row: no name, no caution, and
        // the caution is the only place a contraindication is written down.
        val known = plan.recoveryById.keys
        val dangling = plan.monthly.weeks
            .flatMap { it.events }
            .map { it.ref }
            .filterNot { it in known }
            .distinct()
        assertEquals("monthly events reference unknown modalities", emptyList<String>(), dangling)
    }

    @Test
    fun `totals sum a modality across the weeks it appears in`() {
        val monthly = Monthly(
            weeks = listOf(
                MonthWeek(week = 1, events = listOf(MonthEvent(ref = "sauna", count = 2))),
                MonthWeek(week = 2, events = listOf(MonthEvent(ref = "physio", count = 1))),
                MonthWeek(week = 3, events = listOf(MonthEvent(ref = "sauna", count = 3))),
            ),
        )
        assertEquals(mapOf("sauna" to 5, "physio" to 1), monthly.totals())
    }

    @Test
    fun `totals keep first-seen order, so the month reads as it was written`() {
        val monthly = Monthly(
            weeks = listOf(
                MonthWeek(week = 1, events = listOf(MonthEvent(ref = "zzz"), MonthEvent(ref = "aaa"))),
                MonthWeek(week = 2, events = listOf(MonthEvent(ref = "aaa"))),
            ),
        )
        // Alphabetical would put "aaa" first and quietly reorder the plan's own emphasis.
        assertEquals(listOf("zzz", "aaa"), monthly.totals().keys.toList())
    }

    @Test
    fun `the one day-pinned event in the bundled month reaches the planner`() {
        // Week 3 / Sun / massage is the only event the bundled catalog pins to a weekday, and the whole
        // point of the monthly layer landing is that it appears on that morning's timeline.
        val pinned = plan.monthly.weeks.flatMap { week ->
            week.events.filter { it.day.isNotBlank() }.map { week.week to it }
        }
        assertFalse("expected at least one day-pinned event", pinned.isEmpty())
        val (week, event) = pinned.first()
        val september = YearMonth.of(2026, 9)
        val date = (1..september.lengthOfMonth())
            .map { september.atDay(it) }
            .first { PlanDates.weekOfMonth(it) == week && PlanDates.dayKey(it) == event.day }

        val events = DayPlanner.plan(
            date = date,
            wake = null,
            shape = plan.dayShape,
            slots = emptyList(),
            meals = emptyList(),
            supplements = emptyList(),
            monthly = plan.monthly,
            recovery = plan.recovery,
        )
        assertTrue(
            "${event.ref} never reached the timeline",
            events.any { it.id == "monthly.${event.ref}" },
        )
    }

    @Test
    fun `an unpinned event has no day, and that is not a defect`() {
        // Most of the month is "twice, sometime" rather than a date. Inventing one would be a
        // lie, which is why these live on More instead of the timeline.
        val unpinned = plan.monthly.weeks.flatMap { it.events }.filter { it.day.isBlank() }
        assertFalse("expected some events to carry no day", unpinned.isEmpty())
    }
}
