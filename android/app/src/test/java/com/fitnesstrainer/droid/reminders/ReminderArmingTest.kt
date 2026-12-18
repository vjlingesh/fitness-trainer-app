package com.fitnesstrainer.droid.reminders

import com.fitnesstrainer.droid.engine.DayPlanner
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.ZoneId

/**
 * The arming rules, which is everything about a reminder except the phone showing it.
 *
 * `isFullyDone` is a case-for-case port of ios `ReminderSchedulerTests.swift`: a routine ticks
 * a session row keyed by its *title*, while `refs` carries exercise ids, so matching a routine
 * on `refs` can never succeed — the identity spaces don't overlap. Droid's `PlannedEvent` has
 * the same `refs`/`title` shape, so the same bug is equally available here.
 *
 * `requests` has no ios counterpart to port: ios ships no dedicated test for it. That gap is
 * not worth repeating, so the cases below are new.
 */
class ReminderArmingTest {
    private val date = LocalDate.of(2026, 7, 30)
    private val zone: ZoneId = ZoneId.of("Europe/London")

    /**
     * The default title deliberately differs from the id. While they matched, every assertion
     * about an id doubled as an accidental assertion about the title, and a request built from
     * the wrong one of the two passed the suite.
     */
    private fun event(
        id: String,
        kind: DayPlanner.PlannedEvent.Kind,
        title: String = "$id title",
        detail: String = "",
        at: LocalTime = LocalTime.of(9, 0),
        refs: List<String> = emptyList(),
        deferred: Boolean = false,
        packed: Boolean = false,
    ) = DayPlanner.PlannedEvent(
        id = id,
        kind = kind,
        title = title,
        detail = detail,
        time = date.atTime(at),
        pinned = false,
        refs = refs,
        deferred = deferred,
        packed = packed,
    )

    private fun routine(id: String, title: String, exercises: List<String>) =
        event(id = id, kind = DayPlanner.PlannedEvent.Kind.ROUTINE, title = title, refs = exercises)

    // MARK: - isFullyDone (ported from ios)

    @Test
    fun aRoutineTickedByTitleIsSuppressedEvenThoughRefsAreExerciseIds() {
        val e = routine("morning_mobility", "Morning Mobility", listOf("pulse_raiser", "cat_camel"))
        assertTrue(
            "the tick is a session row titled 'Morning Mobility', not the exercise ids",
            ReminderArming.isFullyDone(e, completed = setOf("Morning Mobility")),
        )
    }

    @Test
    fun aRoutineIsNotSuppressedByAnUnrelatedCompletion() {
        val e = routine("meditation", "Meditate 10 min", emptyList())
        assertFalse(ReminderArming.isFullyDone(e, completed = setOf("Morning Mobility")))
    }

    @Test
    fun aNoteOnlyRoutineWithEmptyRefsCanStillBeSuppressed() {
        // `refs.isNotEmpty()` in the general check would always fail a note-only routine, even
        // once it's ticked — the note-only case this bug also broke.
        val e = routine("meditation", "Meditate 10 min", emptyList())
        assertTrue(ReminderArming.isFullyDone(e, completed = setOf("Meditate 10 min")))
    }

    @Test
    fun aSessionStillMatchesByItsRefsAsBefore() {
        val e = event(
            id = "class-slot",
            kind = DayPlanner.PlannedEvent.Kind.SESSION,
            title = "Lower A",
            refs = listOf("Lower A"),
        )
        assertTrue(ReminderArming.isFullyDone(e, completed = setOf("Lower A")))
        assertFalse(ReminderArming.isFullyDone(e, completed = emptySet()))
    }

    @Test
    fun anEventIsNotDoneUntilEveryOneOfItsRefsIs() {
        // A morning group of four with one tick still owes three doses. `all`, never `any`.
        val e = event("morning_supps", DayPlanner.PlannedEvent.Kind.SUPPLEMENT, refs = listOf("iron", "vit_d"))
        assertFalse(ReminderArming.isFullyDone(e, completed = setOf("iron")))
        assertTrue(ReminderArming.isFullyDone(e, completed = setOf("iron", "vit_d")))
    }

    // MARK: - requests

    private fun requests(
        events: List<DayPlanner.PlannedEvent>,
        completed: Set<String> = emptySet(),
        wakeLogged: LocalDateTime? = date.atTime(6, 40),
        fullDay: Boolean = true,
    ) = ReminderArming.requests(
        date = date,
        events = events,
        wakeDefault = LocalTime.of(6, 30),
        zone = zone,
        completed = completed,
        wakeLogged = wakeLogged,
        fullDay = fullDay,
    )

    @Test
    fun aDeferredEventProducesNoRequest() {
        val armed = requests(listOf(event("iron", DayPlanner.PlannedEvent.Kind.SUPPLEMENT, deferred = true)))
        assertEquals(emptyList<ReminderRequest>(), armed)
    }

    @Test
    fun aPackedEventIsStillArmed() {
        // A dose that travels is still worth reminding about — it just happens elsewhere.
        val armed = requests(listOf(event("iron", DayPlanner.PlannedEvent.Kind.SUPPLEMENT, packed = true)))
        assertEquals(listOf("2026-07-30.iron"), armed.map { it.id })
    }

    @Test
    fun aFullyDoneEventProducesNoRequest() {
        val e = event("lunch", DayPlanner.PlannedEvent.Kind.MEAL, refs = listOf("lunch"))
        assertEquals(emptyList<ReminderRequest>(), requests(listOf(e), completed = setOf("lunch")))
        assertEquals(listOf("2026-07-30.lunch"), requests(listOf(e)).map { it.id })
    }

    @Test
    fun identifiersCarryTheDayStampAndTheEventId() {
        val armed = requests(
            listOf(
                event("morning_supps", DayPlanner.PlannedEvent.Kind.SUPPLEMENT),
                event("winddown", DayPlanner.PlannedEvent.Kind.WINDDOWN, at = LocalTime.of(22, 0)),
            ),
        )
        assertEquals(listOf("2026-07-30.morning_supps", "2026-07-30.winddown"), armed.map { it.id })
    }

    @Test
    fun theWakePromptOnlyAppearsWhenTheMorningIsNotYetLogged() {
        val supps = listOf(event("morning_supps", DayPlanner.PlannedEvent.Kind.SUPPLEMENT))

        assertNull(requests(supps).firstOrNull { it.id == "2026-07-30.prompt.wake" })

        val prompt = requests(supps, wakeLogged = null).single { it.id == "2026-07-30.prompt.wake" }
        assertEquals("Morning", prompt.title)
        // Timed off the catalog's own wake default, not a second number invented here.
        assertEquals(
            date.atTime(6, 30).atZone(zone).toInstant().toEpochMilli(),
            prompt.atMillis,
        )
        // Deliberately the quieter channel: it fires while the user may still be asleep.
        assertEquals(ReminderArming.CHANNEL_WAKE, prompt.channelId)
    }

    @Test
    fun aPartlyPlannedDayArmsNothingButTheWakePrompt() {
        val events = listOf(
            event("morning_supps", DayPlanner.PlannedEvent.Kind.SUPPLEMENT),
            event("winddown", DayPlanner.PlannedEvent.Kind.WINDDOWN, at = LocalTime.of(22, 0)),
        )
        assertEquals(emptyList<ReminderRequest>(), requests(events, fullDay = false))
        assertEquals(
            listOf("2026-07-30.prompt.wake"),
            requests(events, wakeLogged = null, fullDay = false).map { it.id },
        )
    }

    @Test
    fun theSleepAndWakeEventsAreNeverArmedThemselves() {
        // The morning nudge is the wake prompt below; the evening one is the wind-down.
        val events = listOf(
            event("wake", DayPlanner.PlannedEvent.Kind.WAKE, at = LocalTime.of(6, 30)),
            event("sleep", DayPlanner.PlannedEvent.Kind.SLEEP, at = LocalTime.of(23, 0)),
        )
        assertEquals(emptyList<ReminderRequest>(), requests(events))
    }

    @Test
    fun anEventWithNoDetailFallsBackToItsOwnCopy() {
        val armed = requests(
            listOf(
                event("winddown", DayPlanner.PlannedEvent.Kind.WINDDOWN, at = LocalTime.of(22, 0)),
                event("home_session", DayPlanner.PlannedEvent.Kind.SESSION, title = "Lower A"),
                event("morning_mobility", DayPlanner.PlannedEvent.Kind.ROUTINE, title = "Morning Mobility"),
            ),
        ).associateBy { it.id }

        assertEquals("Tap when you actually go to sleep.", armed.getValue("2026-07-30.winddown").body)
        assertEquals("Tap to open today's session.", armed.getValue("2026-07-30.home_session").body)
        assertEquals("About ten minutes.", armed.getValue("2026-07-30.morning_mobility").body)

        val detailed = requests(
            listOf(event("winddown", DayPlanner.PlannedEvent.Kind.WINDDOWN, detail = "Lights out by 23:00.")),
        ).single()
        assertEquals("Lights out by 23:00.", detailed.body)
    }

    @Test
    fun aSupplementOrMealCarriesItsOwnTitleAndItsDetailVerbatim() {
        // The two highest-volume banners of the day, and their body is the dose or the plate —
        // "65 mg · 1000 IU". Nothing else in this suite would notice either going missing.
        val armed = requests(
            listOf(
                event(
                    "morning_supps",
                    DayPlanner.PlannedEvent.Kind.SUPPLEMENT,
                    title = "Iron · Vitamin D",
                    detail = "65 mg · 1000 IU",
                ),
                event(
                    "lunch",
                    DayPlanner.PlannedEvent.Kind.MEAL,
                    title = "Lunch",
                    detail = "Chicken, rice, greens",
                    at = LocalTime.of(12, 15),
                ),
            ),
        ).associateBy { it.id }

        val supps = armed.getValue("2026-07-30.morning_supps")
        assertEquals("Iron · Vitamin D", supps.title)
        assertEquals("65 mg · 1000 IU", supps.body)

        val lunch = armed.getValue("2026-07-30.lunch")
        assertEquals("Lunch", lunch.title)
        assertEquals("Chicken, rice, greens", lunch.body)
    }

    @Test
    fun aSessionAndARoutineCarryTheirOwnTitle() {
        val armed = requests(
            listOf(
                event("home_session", DayPlanner.PlannedEvent.Kind.SESSION, title = "Lower A"),
                event("morning_mobility", DayPlanner.PlannedEvent.Kind.ROUTINE, title = "Morning Mobility"),
            ),
        ).associateBy { it.id }

        assertEquals("Lower A", armed.getValue("2026-07-30.home_session").title)
        assertEquals("Morning Mobility", armed.getValue("2026-07-30.morning_mobility").title)
        // The wind-down's title is the app's own copy, not the event's — see the other case.
    }

    @Test
    fun theWindDownTitleIsTheAppsOwnCopyNotTheEventsTitle() {
        val armed = requests(
            listOf(
                event(
                    "winddown",
                    DayPlanner.PlannedEvent.Kind.WINDDOWN,
                    title = "Some planner wording",
                    at = LocalTime.of(22, 0),
                ),
            ),
        ).single()
        assertEquals("Wind down", armed.title)
    }

    @Test
    fun aFiringTimeIsResolvedInTheZoneItIsGiven() {
        // Pinned against a literal rather than the implementation's own expression, and on the
        // spring-forward day: 01:30 does not exist in Europe/London on 2026-03-29, and
        // `atZone` resolves a gap forward to 02:30 BST = 01:30 UTC.
        val gapDay = LocalDate.of(2026, 3, 29)
        val armed = ReminderArming.requests(
            date = gapDay,
            events = listOf(
                DayPlanner.PlannedEvent(
                    id = "early",
                    kind = DayPlanner.PlannedEvent.Kind.SUPPLEMENT,
                    title = "Early",
                    detail = "",
                    time = gapDay.atTime(1, 30),
                    pinned = false,
                ),
            ),
            wakeDefault = LocalTime.of(6, 30),
            zone = zone,
            wakeLogged = gapDay.atTime(6, 40),
        ).single()
        assertEquals(1774747800000L, armed.atMillis)
    }

    @Test
    fun everyArmedRequestFiresAtItsOwnEventTime() {
        val armed = requests(
            listOf(event("lunch", DayPlanner.PlannedEvent.Kind.MEAL, at = LocalTime.of(12, 15))),
        ).single()
        assertEquals(
            date.atTime(12, 15).atZone(zone).toInstant().toEpochMilli(),
            armed.atMillis,
        )
        assertEquals(ReminderArming.CHANNEL_REMINDERS, armed.channelId)
    }

    // MARK: - isStale

    @Test
    fun aQueueBuiltTodayIsNotStale() {
        assertFalse(ReminderArming.isStale(lastBuilt = "2026-07-30", now = date))
    }

    @Test
    fun aQueueBuiltOnAnotherDayIsStale() {
        assertTrue(ReminderArming.isStale(lastBuilt = "2026-07-29", now = date))
        assertTrue(ReminderArming.isStale(lastBuilt = "2026-07-31", now = date))
    }

    @Test
    fun aQueueNeverBuiltIsStale() {
        assertTrue(ReminderArming.isStale(lastBuilt = null, now = date))
    }
}
