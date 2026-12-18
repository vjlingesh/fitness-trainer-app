package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.DayEvent
import com.fitnesstrainer.droid.plan.DayShape
import com.fitnesstrainer.droid.plan.Meal
import com.fitnesstrainer.droid.plan.Slot
import com.fitnesstrainer.droid.plan.Supplement
import com.fitnesstrainer.droid.plan.Work
import com.fitnesstrainer.droid.plan.WorkShift
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate
import java.time.LocalTime

/**
 * What survives a late start on a work day.
 *
 * The morning is already floored at the wake time, so without this the plan cheerfully proposes
 * breakfast at 09:20 on a day the user left the house at 07:30 — not a plan, a list of things that
 * were never going to happen.
 */
class DayPlannerWorkTest {
    // Monday: 08:00-16:00 with a 30 minute commute, so the user leaves at 07:30.
    private val monday: LocalDate = LocalDate.of(2026, 8, 24)
    private val friday: LocalDate = LocalDate.of(2026, 8, 28) // no shift

    private val work = Work(
        commuteMinutes = 30,
        shifts = listOf(
            WorkShift(day = "Mon", start = "08:00", end = "16:00"),
            WorkShift(day = "Tue", start = "11:00", end = "19:00"),
        ),
    )

    private fun shape(vararg events: DayEvent) =
        DayShape(wakeDefault = "06:30", bedTarget = "22:30", events = events.toList(), work = work)

    private fun pill(id: String, slot: String, portable: Boolean = true) =
        Supplement(id = id, name = id, dose = "1", daySlot = slot, portable = portable)

    private fun plan(
        date: LocalDate,
        wake: LocalTime,
        shape: DayShape,
        supplements: List<Supplement> = emptyList(),
        meals: List<Meal> = emptyList(),
        slots: List<Slot> = emptyList(),
    ) = DayPlanner.plan(
        date = date,
        wake = date.atTime(wake),
        shape = shape,
        slots = slots,
        meals = meals,
        supplements = supplements,
    )

    private fun find(events: List<DayPlanner.PlannedEvent>, id: String) =
        events.first { it.id == id }

    // MARK: - An ordinary morning

    @Test
    fun `an early start leaves everything alone`() {
        val s = shape(DayEvent(id = "morning_supps", kind = "supplement", offset = 30, slot = "morning"))
        val events = plan(monday, LocalTime.of(6, 30), s, listOf(pill("d3", "morning")))
        val supps = find(events, "morning_supps")
        assertFalse(supps.packed)
        assertFalse(supps.deferred)
    }

    @Test
    fun `a day with no shift is never triaged`() {
        // Friday is off. A late wake on a day off is just a late wake.
        val s = shape(DayEvent(id = "morning_supps", kind = "supplement", offset = 30, slot = "morning"))
        val events = plan(friday, LocalTime.of(11, 0), s, listOf(pill("d3", "morning")))
        assertFalse(find(events, "morning_supps").missable)
    }

    // MARK: - A late start

    @Test
    fun `a portable dose that misses the door is packed, not lost`() {
        val s = shape(DayEvent(id = "morning_supps", kind = "supplement", offset = 30, slot = "morning"))
        // Awake at 07:20, so the 07:50 stack lands after the 07:30 departure.
        val events = plan(monday, LocalTime.of(7, 20), s, listOf(pill("d3", "morning")))
        val supps = find(events, "morning_supps")
        assertTrue(supps.packed)
        assertFalse("packing is not the same as having nowhere to go", supps.deferred)
        assertTrue("07:30" in supps.packedReason)
        assertTrue("Pack it" in supps.packedReason)
    }

    @Test
    fun `something that does not travel is marked missed instead`() {
        // Mobility is not happening at a desk.
        val s = shape(DayEvent(id = "morning_mobility", kind = "routine", offset = 30, title = "Mobility"))
        val events = plan(monday, LocalTime.of(7, 20), s)
        val mobility = find(events, "morning_mobility")
        assertTrue(mobility.deferred)
        assertFalse(mobility.packed)
        assertTrue("Missed" in mobility.deferredReason)
    }

    @Test
    fun `a stack is only packable when every dose in it travels`() {
        // Half a stack in a bag is not the dose the plan asked for.
        val s = shape(DayEvent(id = "morning_supps", kind = "supplement", offset = 30, slot = "morning"))
        val events = plan(
            monday,
            LocalTime.of(7, 20),
            s,
            listOf(pill("d3", "morning"), pill("smoothie", "morning", portable = false)),
        )
        val supps = find(events, "morning_supps")
        assertFalse(supps.packed)
        assertTrue(supps.deferred)
    }

    @Test
    fun `a meal travels, because the user has to eat at some point`() {
        val s = shape(DayEvent(id = "breakfast", kind = "meal", offset = 40, ref = "breakfast"))
        val events = plan(
            monday,
            LocalTime.of(7, 20),
            s,
            meals = listOf(Meal(slot = "breakfast", name = "Oats")),
        )
        assertTrue(find(events, "breakfast").packed)
    }

    @Test
    fun `the row keeps the time the arithmetic gave it`() {
        // "This was due at 08:00, which is after you left" is the useful reading. A tidied-up
        // time would hide the collision that is the whole point.
        val s = shape(DayEvent(id = "morning_supps", kind = "supplement", offset = 40, slot = "morning"))
        val events = plan(monday, LocalTime.of(7, 20), s, listOf(pill("d3", "morning")))
        assertEquals(monday.atTime(8, 0), find(events, "morning_supps").time)
    }

    // MARK: - Boundaries

    @Test
    fun `something landing exactly at the door still counts as missed`() {
        // Leaving is not a moment to also be taking things.
        val s = shape(DayEvent(id = "morning_supps", kind = "supplement", offset = 60, slot = "morning"))
        val events = plan(monday, LocalTime.of(6, 30), s, listOf(pill("d3", "morning")))
        assertEquals(monday.atTime(7, 30), find(events, "morning_supps").time)
        assertTrue(find(events, "morning_supps").packed)
    }

    @Test
    fun `an evening event after the shift ends is at home again and untouched`() {
        val s = shape(DayEvent(id = "bedtime_supps", kind = "supplement", anchor = "bed", offset = -120, slot = "bedtime"))
        val events = plan(monday, LocalTime.of(7, 20), s, listOf(pill("mag", "bedtime")))
        val supps = find(events, "bedtime_supps")
        assertEquals(monday.atTime(20, 30), supps.time)
        assertFalse(supps.missable)
    }

    @Test
    fun `a booked class inside working hours is left alone`() {
        // The studio decided when it runs, and the plan already knew where it was.
        val s = shape()
        val events = plan(
            monday,
            LocalTime.of(7, 20),
            s,
            slots = listOf(Slot(kind = "class", title = "We Build", time = "12:30", countsAsTraining = true)),
        )
        val session = events.first { it.kind == DayPlanner.PlannedEvent.Kind.SESSION }
        assertFalse(session.missable)
    }

    @Test
    fun `the later shift gives the morning more room`() {
        // Tuesday starts at 11:00, so the user leaves at 10:30 and a 07:50 stack is fine.
        val s = shape(DayEvent(id = "morning_supps", kind = "supplement", offset = 30, slot = "morning"))
        val tuesday = LocalDate.of(2026, 8, 25)
        val events = plan(tuesday, LocalTime.of(7, 20), s, listOf(pill("d3", "morning")))
        assertFalse(find(events, "morning_supps").missable)
    }

    @Test
    fun `a dose already taken is never retriaged`() {
        // It happened. Telling the user to pack something they have swallowed is nonsense.
        val s = shape(DayEvent(id = "morning_supps", kind = "supplement", offset = 30, slot = "morning"))
        val events = DayPlanner.plan(
            date = monday,
            wake = monday.atTime(7, 20),
            shape = s,
            slots = emptyList(),
            meals = emptyList(),
            supplements = listOf(pill("d3", "morning")),
            takenAt = mapOf("d3" to monday.atTime(7, 45)),
        )
        val supps = find(events, "morning_supps")
        assertTrue(supps.settled)
        assertFalse(supps.missable)
    }
}
