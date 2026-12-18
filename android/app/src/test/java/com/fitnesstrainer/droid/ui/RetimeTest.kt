package com.fitnesstrainer.droid.ui

import com.fitnesstrainer.droid.data.MealLog
import com.fitnesstrainer.droid.data.MealTick
import com.fitnesstrainer.droid.data.SessionLog
import com.fitnesstrainer.droid.data.SupplementTick
import com.fitnesstrainer.droid.engine.DayPlanner
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate
import java.time.ZoneId

/**
 * The pure half of the retime sheet: which write a row offers, and when it actually happened.
 * Mirrors `RetimeTargetTests` on iOS.
 */
class RetimeTest {
    private val day: LocalDate = LocalDate.of(2026, 8, 29)
    private val key = "2026-08-29"
    private val zone: ZoneId = ZoneId.systemDefault()

    private fun event(
        id: String,
        kind: DayPlanner.PlannedEvent.Kind,
        title: String = id,
        refs: List<String> = emptyList(),
        pinned: Boolean = false,
    ) = DayPlanner.PlannedEvent(
        id = id,
        kind = kind,
        title = title,
        detail = "",
        time = day.atTime(9, 0),
        pinned = pinned,
        refs = refs,
    )

    private fun epoch(hour: Int, minute: Int = 0): Long =
        day.atTime(hour, minute).atZone(zone).toInstant().toEpochMilli()

    // MARK: - overrideIdFor

    @Test
    fun `a floating slot writes its override under the shared session event`() {
        assertEquals(
            "home_session",
            overrideIdFor(event("session.Lower Strength", DayPlanner.PlannedEvent.Kind.SESSION)),
        )
    }

    @Test
    fun `a meal, routine or supplement writes under its own day-yaml id`() {
        assertEquals("breakfast", overrideIdFor(event("breakfast", DayPlanner.PlannedEvent.Kind.MEAL)))
        assertEquals(
            "morning_mobility",
            overrideIdFor(event("morning_mobility", DayPlanner.PlannedEvent.Kind.ROUTINE)),
        )
    }

    @Test
    fun `a monthly row offers no plan-move`() {
        assertNull(overrideIdFor(event("monthly.massage", DayPlanner.PlannedEvent.Kind.ROUTINE)))
    }

    // MARK: - isRetimable

    @Test
    fun `markers are not retimable`() {
        assertFalse(event("wake", DayPlanner.PlannedEvent.Kind.WAKE).isRetimable())
        assertFalse(event("winddown", DayPlanner.PlannedEvent.Kind.WINDDOWN).isRetimable())
        assertFalse(event("sleep", DayPlanner.PlannedEvent.Kind.SLEEP).isRetimable())
        assertTrue(event("breakfast", DayPlanner.PlannedEvent.Kind.MEAL).isRetimable())
    }

    // MARK: - isEventDone / recordedTimeForEvent

    @Test
    fun `a supplement group is done only when every dose is ticked`() {
        val e = event("morning_supps", DayPlanner.PlannedEvent.Kind.SUPPLEMENT, refs = listOf("d3", "k2"))
        val oneTicked = listOf(SupplementTick(dayKey = key, supplementId = "d3", takenAt = epoch(8)))
        assertFalse(isEventDone(e, key, emptyList(), emptyList(), oneTicked, emptyList()))

        val bothTicked = oneTicked + SupplementTick(dayKey = key, supplementId = "k2", takenAt = epoch(9))
        assertTrue(isEventDone(e, key, emptyList(), emptyList(), bothTicked, emptyList()))
        // Recorded time is the latest dose.
        assertEquals(
            day.atTime(9, 0),
            recordedTimeForEvent(e, key, emptyList(), emptyList(), bothTicked, emptyList()),
        )
    }

    @Test
    fun `a meal is done from either the tick or the log, and the log wins the time`() {
        val e = event("lunch", DayPlanner.PlannedEvent.Kind.MEAL, refs = listOf("lunch"))
        val tick = listOf(MealTick(dayKey = key, slot = "lunch", stampedAt = epoch(12, 30)))
        assertTrue(isEventDone(e, key, tick, emptyList(), emptyList(), emptyList()))
        assertEquals(
            day.atTime(12, 30),
            recordedTimeForEvent(e, key, tick, emptyList(), emptyList(), emptyList()),
        )

        val log = listOf(
            MealLog(dayKey = key, slot = "lunch", name = "Bowl", stampedAt = epoch(13, 15)),
        )
        assertEquals(
            day.atTime(13, 15),
            recordedTimeForEvent(e, key, tick, log, emptyList(), emptyList()),
        )
    }

    @Test
    fun `a session is done from a matching done log on the same day`() {
        val e = event("session.Lower Strength", DayPlanner.PlannedEvent.Kind.SESSION, refs = listOf("Lower Strength"))
        val notDone = listOf(
            SessionLog(dayKey = key, kind = "strength", title = "Lower Strength", done = false, stampedAt = epoch(17)),
        )
        assertFalse(isEventDone(e, key, emptyList(), emptyList(), emptyList(), notDone))

        val done = listOf(notDone.first().copy(done = true))
        assertTrue(isEventDone(e, key, emptyList(), emptyList(), emptyList(), done))
        assertEquals(
            day.atTime(17, 0),
            recordedTimeForEvent(e, key, emptyList(), emptyList(), emptyList(), done),
        )
    }
}
