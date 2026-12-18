package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.DayEvent
import com.fitnesstrainer.droid.plan.DayShape
import com.fitnesstrainer.droid.plan.Meal
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate

/**
 * Waking leads its own timestamp.
 *
 * Everything anchored to the morning is floored at the wake time — nothing belongs before you
 * were up — so on a late start the first several rows all share one stamp. A plain `(time, id)`
 * sort buried "Awake" underneath the breakfast it is supposed to anchor.
 */
class DayPlannerOrderTest {
    private val day: LocalDate = LocalDate.of(2026, 8, 29)

    @Test
    fun `waking leads the rows it shares a timestamp with`() {
        val shape = DayShape(
            wakeDefault = "07:00",
            bedTarget = "23:00",
            events = listOf(
                // The caps are what make this bite, and they are the real catalog's: breakfast
                // is capped at 10:00 and the morning stack at 10:05, so an 11:30 start pulls
                // both back under the cap and then floors them onto the wake time.
                DayEvent(
                    id = "breakfast",
                    kind = "meal",
                    anchor = "wake",
                    offset = 45,
                    ref = "breakfast",
                    latest = "10:00",
                ),
                DayEvent(
                    id = "aaa_supps",
                    kind = "supplement",
                    anchor = "wake",
                    offset = 10,
                    slot = "morning",
                    latest = "10:05",
                ),
            ),
        )
        val events = DayPlanner.plan(
            date = day,
            wake = day.atTime(11, 30),
            shape = shape,
            slots = emptyList(),
            meals = listOf(Meal(slot = "breakfast", name = "Oats")),
            supplements = listOf(
                com.fitnesstrainer.droid.plan.Supplement(id = "d3", name = "D3", daySlot = "morning"),
            ),
        )
        val sameStamp = events.filter { it.time == day.atTime(11, 30) }
        assertTrue("expected the morning to be compressed onto the wake time", sameStamp.size >= 3)
        assertEquals("wake", sameStamp.first().id)
    }

    @Test
    fun `waking does not jump ahead of something genuinely earlier`() {
        // A booked class at 10:00 with an 11:30 wake means the class was missed, and saying so
        // is more honest than reordering the day to hide it.
        val shape = DayShape(wakeDefault = "07:00", bedTarget = "23:00")
        val events = DayPlanner.plan(
            date = day,
            wake = day.atTime(11, 30),
            shape = shape,
            slots = listOf(
                com.fitnesstrainer.droid.plan.Slot(
                    kind = "class",
                    title = "We Build",
                    time = "10:00",
                    countsAsTraining = true,
                ),
            ),
            meals = emptyList(),
            supplements = emptyList(),
        )
        assertEquals("session.We Build", events.first().id)
    }
}
