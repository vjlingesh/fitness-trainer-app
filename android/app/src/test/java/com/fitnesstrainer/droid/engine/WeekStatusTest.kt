package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.data.SessionLog
import com.fitnesstrainer.droid.plan.Slot
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The grid is drawn from the template, but a rolled session is filed under the day it happened.
 * Every rule here exists to stop the grid claiming a week failed when it did exactly what it is
 * designed to do.
 */
class WeekStatusTest {
    private val mon = "2026-08-24"
    private val tue = "2026-08-25"
    private val wed = "2026-08-26"

    private fun slot(title: String, credits: Boolean = true, optional: Boolean = false) =
        Slot(kind = "strength", title = title, countsAsTraining = credits, optional = optional)

    private fun log(
        dayKey: String,
        title: String,
        done: Boolean = false,
        kind: String = "strength",
        swapped: Boolean = false,
        stampedAt: Long = 0,
    ) = SessionLog(
        dayKey = dayKey,
        kind = kind,
        title = title,
        done = done,
        stampedAt = stampedAt,
        wasSwapped = swapped,
    )

    // MARK: - Day-level

    @Test
    fun `a day is done when something on it credited training`() {
        assertTrue(WeekStatus.isDayDone(listOf(log(mon, "Upper A", done = true))))
    }

    @Test
    fun `a finished mobility session does not make the day a training day`() {
        assertFalse(WeekStatus.isDayDone(listOf(log(mon, "Core", done = true, kind = "mobility"))))
    }

    @Test
    fun `a past training day with nothing logged is missed`() {
        assertTrue(
            WeekStatus.isDayMissed(listOf(slot("Upper A")), emptyList(), mon, todayKey = wed),
        )
    }

    @Test
    fun `today is never missed, because it has not finished`() {
        assertFalse(
            WeekStatus.isDayMissed(listOf(slot("Upper A")), emptyList(), wed, todayKey = wed),
        )
    }

    @Test
    fun `a future day is never missed`() {
        assertFalse(
            WeekStatus.isDayMissed(listOf(slot("Upper A")), emptyList(), wed, todayKey = mon),
        )
    }

    @Test
    fun `a day of only optional work is never missed`() {
        assertFalse(
            WeekStatus.isDayMissed(
                listOf(slot("Optional core", optional = true)),
                emptyList(),
                mon,
                todayKey = wed,
            ),
        )
    }

    @Test
    fun `a rest day is never missed`() {
        assertFalse(WeekStatus.isDayMissed(emptyList(), emptyList(), mon, todayKey = wed))
    }

    @Test
    fun `a swapped slot is not a missed day, even when the replacement credits nothing`() {
        // Swapping a lift for a mobility class is not a miss. It is just not a credited day.
        val logs = listOf(log(mon, "Upper A", done = false, swapped = true))
        assertFalse(WeekStatus.isDayMissed(listOf(slot("Upper A")), logs, mon, todayKey = wed))
    }

    @Test
    fun `a session that rolled to another day leaves no miss behind it`() {
        // Without this, Monday's leg day reads as missed all week because its row lives on
        // Tuesday — the grid saying the plan failed when it did what it is designed to do.
        assertFalse(
            WeekStatus.isDayMissed(
                trainingSlots = listOf(slot("Upper A")),
                logs = emptyList(),
                dayKey = mon,
                todayKey = wed,
                doneElsewhere = setOf("Upper A"),
            ),
        )
    }

    @Test
    fun `a day is still missed when only some of its work moved`() {
        assertTrue(
            WeekStatus.isDayMissed(
                trainingSlots = listOf(slot("Upper A"), slot("Lower A")),
                logs = emptyList(),
                dayKey = mon,
                todayKey = wed,
                doneElsewhere = setOf("Upper A"),
            ),
        )
    }

    // MARK: - Slot-level

    @Test
    fun `a past uncompleted slot reads as missed`() {
        assertTrue(WeekStatus.isMissed(slot("Upper A"), null, mon, todayKey = wed))
    }

    @Test
    fun `a completed slot is not missed`() {
        assertFalse(
            WeekStatus.isMissed(slot("Upper A"), log(mon, "Upper A", done = true), mon, wed),
        )
    }

    @Test
    fun `a swapped slot is not missed`() {
        assertFalse(
            WeekStatus.isMissed(slot("Upper A"), log(mon, "Upper A", swapped = true), mon, wed),
        )
    }

    @Test
    fun `a slot done on another day is moved, not missed`() {
        assertFalse(WeekStatus.isMissed(slot("Upper A"), null, mon, wed, doneOn = tue))
    }

    @Test
    fun `a slot that credits nothing cannot be a missed exposure`() {
        assertFalse(WeekStatus.isMissed(slot("Walk", credits = false), null, mon, wed))
    }

    // MARK: - Where things landed

    @Test
    fun `a completed title remembers the day it landed on`() {
        val logs = listOf(
            log(mon, "Upper A", done = true),
            log(tue, "Lower A", done = true),
            log(wed, "Core", done = false),
        )
        val done = WeekStatus.doneDayByTitle(logs)
        assertEquals(mon, done["Upper A"])
        assertEquals(tue, done["Lower A"])
        assertFalse("an unfinished session has not landed anywhere", done.containsKey("Core"))
    }

    @Test
    fun `extras are the rows the template never named, oldest first`() {
        val logs = listOf(
            log(tue, "Upper A", stampedAt = 200),
            log(tue, "Off-plan swim", stampedAt = 100),
            log(tue, "Rolled leg day", stampedAt = 300),
        )
        val extras = WeekStatus.extras(plannedTitles = setOf("Upper A"), logs = logs)
        assertEquals(listOf("Off-plan swim", "Rolled leg day"), extras.map { it.title })
    }

    @Test
    fun `the template remembers where it files each session`() {
        val week = mapOf(
            mon to listOf(slot("Upper A")),
            tue to listOf(slot("Lower A"), slot("Walk", credits = false)),
        )
        val planned = WeekStatus.plannedDayByTitle(week)
        assertEquals(mon, planned["Upper A"])
        assertEquals(tue, planned["Lower A"])
        assertFalse("a slot that credits nothing is not a rotation session", planned.containsKey("Walk"))
    }
}
