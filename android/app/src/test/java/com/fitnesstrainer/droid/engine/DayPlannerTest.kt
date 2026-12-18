package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.DayEvent
import com.fitnesstrainer.droid.plan.DayShape
import com.fitnesstrainer.droid.plan.Meal
import com.fitnesstrainer.droid.plan.Slot
import com.fitnesstrainer.droid.plan.Supplement
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate
import java.time.LocalTime

/**
 * The planner's rules. Almost every one of these exists because a simpler version shipped and
 * placed something somewhere wrong — the fibre_supplement at half past midnight, the mobility block
 * before the spine had decompressed, a meal ten minutes before a weighted circuit.
 */
class DayPlannerTest {
    private val monday: LocalDate = LocalDate.of(2026, 8, 24)

    private fun at(hour: Int, minute: Int = 0) = monday.atTime(hour, minute)

    private fun shape(vararg events: DayEvent) =
        DayShape(wakeDefault = "07:00", bedTarget = "23:00", events = events.toList())

    private fun plan(
        shape: DayShape,
        wake: LocalTime? = null,
        slots: List<Slot> = emptyList(),
        meals: List<Meal> = emptyList(),
        supplements: List<Supplement> = emptyList(),
        takenAt: Map<String, java.time.LocalDateTime> = emptyMap(),
        overrides: Map<String, java.time.LocalDateTime> = emptyMap(),
    ) = DayPlanner.plan(
        date = monday,
        wake = wake?.let { monday.atTime(it) },
        shape = shape,
        slots = slots,
        meals = meals,
        supplements = supplements,
        takenAt = takenAt,
        overrides = overrides,
    )

    private fun event(
        id: String,
        kind: String,
        offset: Int = 0,
        anchor: String = "wake",
        ref: String? = null,
        slot: String? = null,
        title: String? = null,
        earliest: String? = null,
        latest: String? = null,
        gap: Int? = null,
        avoidClass: Int = 0,
        days: List<String> = emptyList(),
    ) = DayEvent(
        id = id,
        kind = kind,
        anchor = anchor,
        offset = offset,
        ref = ref,
        slot = slot,
        title = title,
        days = days,
        earliest = earliest,
        latest = latest,
        gap = gap,
        avoidClass = avoidClass,
    )

    private fun supplement(id: String, slot: String, frequency: String = "daily") =
        Supplement(id = id, name = id, dose = "1", daySlot = slot, frequency = frequency)

    private fun byId(events: List<DayPlanner.PlannedEvent>, id: String) =
        events.firstOrNull { it.id == id }

    // MARK: - The wake anchor

    @Test
    fun `the day starts at the logged wake time`() {
        val events = plan(shape(), wake = LocalTime.of(6, 40))
        assertEquals(at(6, 40), byId(events, "wake")!!.time)
    }

    @Test
    fun `with no stamp the day falls back to the plan's default`() {
        assertEquals(at(7, 0), byId(plan(shape()), "wake")!!.time)
    }

    @Test
    fun `everything hangs off the wake stamp, so a late start moves the day`() {
        val s = shape(event("breakfast", "meal", offset = 45, ref = "breakfast"))
        val meals = listOf(Meal(slot = "breakfast", name = "Oats"))
        assertEquals(at(7, 45), byId(plan(s, wake = LocalTime.of(7, 0), meals = meals), "breakfast")!!.time)
        assertEquals(at(9, 45), byId(plan(s, wake = LocalTime.of(9, 0), meals = meals), "breakfast")!!.time)
    }

    @Test
    fun `bedtime is the same clock time whatever time you got up`() {
        // It used to be wake + 16h, so a lie-in bought a later night and the schedule drifted
        // one late morning at a time. A late wake now costs a shorter night and nothing else.
        val s = shape()
        assertEquals(at(23, 0), DayPlanner.bedtime(s, monday))
        val late = plan(shape(event("sleep", "sleep", anchor = "bed")), wake = LocalTime.of(10, 0))
        assertEquals(at(23, 0), byId(late, "sleep")!!.time)
    }

    @Test
    fun `nothing is placed before you were awake`() {
        // A late wake can drag an event under its own `latest` cap and out the far side of the
        // morning.
        val s = shape(event("breakfast", "meal", offset = 45, ref = "breakfast", latest = "10:00"))
        val events = plan(s, wake = LocalTime.of(11, 30), meals = listOf(Meal(slot = "breakfast", name = "Oats")))
        assertEquals(at(11, 30), byId(events, "breakfast")!!.time)
    }

    // MARK: - Clamps

    @Test
    fun `an earliest cap holds an event back`() {
        val s = shape(event("lunch", "meal", offset = 120, ref = "lunch", earliest = "11:30"))
        val events = plan(s, wake = LocalTime.of(6, 0), meals = listOf(Meal(slot = "lunch", name = "Rice")))
        assertEquals(at(11, 30), byId(events, "lunch")!!.time)
    }

    @Test
    fun `a latest cap pulls an event forward`() {
        val s = shape(event("breakfast", "meal", offset = 300, ref = "breakfast", latest = "10:00"))
        val events = plan(s, wake = LocalTime.of(7, 0), meals = listOf(Meal(slot = "breakfast", name = "Oats")))
        assertEquals(at(10, 0), byId(events, "breakfast")!!.time)
    }

    // MARK: - The morning mobility floor

    @Test
    fun `an override may push mobility later but never earlier than the medical floor`() {
        // Intradiscal pressure is about 240% of its resting value right on waking. The offset is
        // a medical floor, not a preference.
        val s = shape(event("morning_mobility", "routine", offset = 60, title = "Mobility"))
        val tooEarly = plan(s, wake = LocalTime.of(7, 0), overrides = mapOf("morning_mobility" to at(7, 10)))
        assertEquals("an override must not beat the floor", at(8, 0), byId(tooEarly, "morning_mobility")!!.time)

        val later = plan(s, wake = LocalTime.of(7, 0), overrides = mapOf("morning_mobility" to at(9, 30)))
        assertEquals("later is fine — more time upright only helps", at(9, 30), byId(later, "morning_mobility")!!.time)
    }

    // MARK: - Meals around a booked class

    @Test
    fun `a meal too close to a booked class moves earlier, not later`() {
        // Eating ten minutes before a weighted circuit is worse than eating an hour before it,
        // and the class cannot move.
        val s = shape(event("lunch", "meal", offset = 300, ref = "lunch", avoidClass = 60))
        val slots = listOf(
            Slot(kind = "class", title = "Build", time = "12:30", countsAsTraining = true),
        )
        val events = plan(s, wake = LocalTime.of(7, 0), slots = slots, meals = listOf(Meal(slot = "lunch", name = "Rice")))
        assertEquals(at(11, 30), byId(events, "lunch")!!.time)
    }

    @Test
    fun `a meal the user placed on purpose is left where they put it`() {
        // Adjusting it here would report `moved` while quietly showing a different time.
        val s = shape(event("lunch", "meal", offset = 300, ref = "lunch", avoidClass = 60))
        val slots = listOf(Slot(kind = "class", title = "Build", time = "12:30", countsAsTraining = true))
        val events = plan(
            s,
            wake = LocalTime.of(7, 0),
            slots = slots,
            meals = listOf(Meal(slot = "lunch", name = "Rice")),
            overrides = mapOf("lunch" to at(12, 20)),
        )
        assertEquals(at(12, 20), byId(events, "lunch")!!.time)
        assertTrue(byId(events, "lunch")!!.moved)
    }

    // MARK: - The cold plunge guard

    @Test
    fun `the plunge is dropped on a day that lifts`() {
        // Cold after strength blunts the growth signal for hours.
        val s = shape(event("cold_plunge", "routine", offset = 480, title = "Cold plunge"))
        val lifting = listOf(Slot(kind = "strength", title = "Upper A", countsAsTraining = true))
        assertNull(byId(plan(s, slots = lifting), "cold_plunge"))
        assertTrue(byId(plan(s), "cold_plunge") != null)
    }

    @Test
    fun `banded prehab does not suppress the plunge`() {
        // A mobility slot naming exercise ids credits exposure, but it is not resistance
        // training and is not what the rule is about.
        val s = shape(event("cold_plunge", "routine", offset = 480, title = "Cold plunge"))
        val prehab = listOf(
            Slot(kind = "mobility", title = "Home Prehab", countsAsTraining = true, exerciseIds = listOf("band_pull")),
        )
        assertTrue(byId(plan(s, slots = prehab), "cold_plunge") != null)
    }

    @Test
    fun `an event restricted to other days simply does not happen`() {
        val s = shape(event("cold_plunge", "routine", offset = 480, title = "Plunge", days = listOf("Tue", "Thu")))
        assertNull("Monday is not one of its days", byId(plan(s), "cold_plunge"))
    }

    // MARK: - Supplements

    @Test
    fun `a supplement group gathers the doses due in its slot`() {
        val s = shape(event("morning_supps", "supplement", offset = 30, slot = "morning"))
        val events = plan(
            s,
            wake = LocalTime.of(7, 0),
            supplements = listOf(supplement("d3", "morning"), supplement("k2", "morning")),
        )
        assertEquals(listOf("d3", "k2"), byId(events, "morning_supps")!!.refs)
    }

    @Test
    fun `a supplement claimed by name is dropped from its slot's group`() {
        // So casein doesn't appear twice on a night it is needed.
        val s = shape(
            event("bedtime_supps", "supplement", anchor = "bed", offset = -30, slot = "bedtime"),
            event("casein", "supplement", anchor = "bed", offset = -60, ref = "casein"),
        )
        val events = plan(
            s,
            supplements = listOf(supplement("casein", "bedtime"), supplement("mag", "bedtime")),
        )
        assertEquals(listOf("mag"), byId(events, "bedtime_supps")!!.refs)
        assertEquals(listOf("casein"), byId(events, "casein")!!.refs)
    }

    @Test
    fun `an empty supplement group is not shown at all`() {
        val s = shape(event("morning_supps", "supplement", slot = "morning"))
        assertNull(byId(plan(s), "morning_supps"))
    }

    @Test
    fun `a fully ticked group settles at when it actually happened`() {
        val s = shape(event("morning_supps", "supplement", offset = 30, slot = "morning"))
        val events = plan(
            s,
            wake = LocalTime.of(7, 0),
            supplements = listOf(supplement("d3", "morning"), supplement("k2", "morning")),
            takenAt = mapOf("d3" to at(8, 15), "k2" to at(8, 20)),
        )
        val group = byId(events, "morning_supps")!!
        assertTrue(group.settled)
        assertEquals("the latest tick is when the group was finished", at(8, 20), group.time)
    }

    @Test
    fun `a partly ticked group is still a plan`() {
        val s = shape(event("morning_supps", "supplement", offset = 30, slot = "morning"))
        val events = plan(
            s,
            wake = LocalTime.of(7, 0),
            supplements = listOf(supplement("d3", "morning"), supplement("k2", "morning")),
            takenAt = mapOf("d3" to at(8, 15)),
        )
        val group = byId(events, "morning_supps")!!
        assertFalse(group.settled)
        assertEquals(at(7, 30), group.time)
    }

    @Test
    fun `settled beats moved, so a recorded fact is not shown as a choice`() {
        val s = shape(event("morning_supps", "supplement", offset = 30, slot = "morning"))
        val events = plan(
            s,
            wake = LocalTime.of(7, 0),
            supplements = listOf(supplement("d3", "morning")),
            takenAt = mapOf("d3" to at(8, 15)),
            overrides = mapOf("morning_supps" to at(9, 0)),
        )
        val group = byId(events, "morning_supps")!!
        assertTrue(group.settled)
        assertFalse("a settled group must not also claim to be moved", group.moved)
    }

    // MARK: - Gap separation

    @Test
    fun `a gap-declaring dose is pushed clear of the other supplements`() {
        // Fibre supplement binds minerals.
        val s = shape(
            event(
                "afternoon_supps",
                "supplement",
                offset = 480,
                slot = "afternoon",
                gap = 120,
                earliest = "12:00",
                latest = "20:00"
            ),
            event("pre_dinner_supps", "supplement", offset = 600, slot = "pre_dinner"),
        )
        val events = plan(
            s,
            wake = LocalTime.of(7, 0),
            supplements = listOf(supplement("fibre_supplement", "afternoon"), supplement("iron", "pre_dinner")),
        )
        val fiber = byId(events, "afternoon_supps")!!
        val iron = byId(events, "pre_dinner_supps")!!
        val apart = java.time.Duration.between(fiber.time, iron.time).toMinutes()
        assertTrue("wanted 120 minutes of clear air, got ${Math.abs(apart)}", Math.abs(apart) >= 120)
    }

    @Test
    fun `separation searches both directions rather than only forwards`() {
        // A forwards-only version walked the afternoon fiber past dinner, past the magnesium,
        // past the casein and out the far side of bedtime — which is how fibre_supplement ended up
        // scheduled for 00:30.
        val s = shape(
            event(
                "fiber",
                "supplement",
                offset = 480,
                ref = "fibre_supplement",
                gap = 120,
                earliest = "10:00",
                latest = "20:00"
            ),
            event("dinner_supps", "supplement", offset = 660, slot = "dinner"),
            event("bed_supps", "supplement", anchor = "bed", offset = -30, slot = "bedtime"),
        )
        val events = plan(
            s,
            wake = LocalTime.of(7, 0),
            supplements = listOf(
                supplement("fibre_supplement", "afternoon"),
                supplement("iron", "dinner"),
                supplement("mag", "bedtime"),
            ),
        )
        val fiber = byId(events, "fiber")!!
        assertTrue("must stay inside its own window, not run past bedtime", fiber.time <= at(20, 0))
        assertTrue(fiber.time >= at(10, 0))
    }

    @Test
    fun `an all-optional dose with nowhere to go is deferred rather than crammed in`() {
        // Fiber that blocks mineral absorption is worse than no fiber.
        val s = shape(
            event(
                "fiber",
                "supplement",
                offset = 60,
                ref = "fibre_supplement",
                gap = 600,
                earliest = "07:30",
                latest = "08:30"
            ),
            event("morning_supps", "supplement", offset = 65, slot = "morning"),
        )
        val events = plan(
            s,
            wake = LocalTime.of(7, 0),
            supplements = listOf(
                supplement("fibre_supplement", "afternoon", frequency = "as_needed"),
                supplement("d3", "morning"),
            ),
        )
        val fiber = byId(events, "fiber")!!
        assertTrue(fiber.deferred)
        assertTrue("skip it" in fiber.deferredReason)
    }

    @Test
    fun `a daily dose with nowhere to go keeps its honest time rather than being skipped`() {
        // That call is not the planner's to make.
        val s = shape(
            event(
                "fiber",
                "supplement",
                offset = 60,
                ref = "fibre_supplement",
                gap = 600,
                earliest = "07:30",
                latest = "08:30"
            ),
            event("morning_supps", "supplement", offset = 65, slot = "morning"),
        )
        val events = plan(
            s,
            wake = LocalTime.of(7, 0),
            supplements = listOf(supplement("fibre_supplement", "afternoon"), supplement("d3", "morning")),
        )
        assertFalse(byId(events, "fiber")!!.deferred)
    }

    @Test
    fun `a dose already taken is never rescheduled`() {
        // Rescheduling it would be telling you to take it again at a tidier time.
        val s = shape(
            event("fiber", "supplement", offset = 60, ref = "fibre_supplement", gap = 120),
            event("morning_supps", "supplement", offset = 65, slot = "morning"),
        )
        val events = plan(
            s,
            wake = LocalTime.of(7, 0),
            supplements = listOf(supplement("fibre_supplement", "afternoon"), supplement("d3", "morning")),
            takenAt = mapOf("fibre_supplement" to at(8, 0)),
        )
        assertEquals(at(8, 0), byId(events, "fiber")!!.time)
    }

    // MARK: - Sessions

    @Test
    fun `a booked class is pinned at its own clock time`() {
        val slots = listOf(Slot(kind = "class", title = "Build", time = "18:00", countsAsTraining = true))
        val events = plan(shape(), slots = slots)
        val session = events.first { it.kind == DayPlanner.PlannedEvent.Kind.SESSION }
        assertEquals(at(18, 0), session.time)
        assertTrue(session.pinned)
    }

    @Test
    fun `floating sessions are spaced rather than stacked on one minute`() {
        val s = shape(event("home_session", "session", offset = 180))
        val slots = listOf(
            Slot(kind = "strength", title = "Upper A", countsAsTraining = true),
            Slot(kind = "mobility", title = "Core"),
        )
        val sessions = plan(s, wake = LocalTime.of(7, 0), slots = slots)
            .filter { it.kind == DayPlanner.PlannedEvent.Kind.SESSION }
            .sortedBy { it.time }
        assertEquals(2, sessions.size)
        assertEquals(30, java.time.Duration.between(sessions[0].time, sessions[1].time).toMinutes())
    }

    @Test
    fun `a rest slot is not offered as a session`() {
        val s = shape(event("home_session", "session", offset = 180))
        val slots = listOf(Slot(kind = "rest", title = "Rest + Recovery"))
        assertTrue(plan(s, slots = slots).none { it.kind == DayPlanner.PlannedEvent.Kind.SESSION })
    }

    @Test
    fun `class-anchored events hang off a floating session, not only a booked one`() {
        // Requiring a pinned time here would silently drop glycine, electrolytes and whey on
        // every day whose training isn't a class — which is the whole gym phase.
        val s = shape(
            event("home_session", "session", offset = 180),
            event("pre_workout", "supplement", anchor = "class", offset = -30, slot = "pre_workout"),
        )
        val slots = listOf(Slot(kind = "strength", title = "Upper A", countsAsTraining = true))
        val events = plan(
            s,
            wake = LocalTime.of(7, 0),
            slots = slots,
            supplements = listOf(supplement("caffeine", "pre_workout")),
        )
        assertEquals(at(9, 30), byId(events, "pre_workout")!!.time)
    }

    @Test
    fun `a class-anchored event drops on a day with no training at all`() {
        val s = shape(event("pre_workout", "supplement", anchor = "class", offset = -30, slot = "pre_workout"))
        val events = plan(s, supplements = listOf(supplement("caffeine", "pre_workout")))
        assertNull(byId(events, "pre_workout"))
    }

    // MARK: - Order

    @Test
    fun `the day comes back in time order`() {
        val s = shape(
            event("sleep", "sleep", anchor = "bed"),
            event("breakfast", "meal", offset = 45, ref = "breakfast"),
            event("winddown", "winddown", anchor = "bed", offset = -60),
        )
        val events = plan(s, wake = LocalTime.of(7, 0), meals = listOf(Meal(slot = "breakfast", name = "Oats")))
        assertEquals(events.sortedBy { it.time }, events)
        assertEquals("wake", events.first().id)
    }
}
