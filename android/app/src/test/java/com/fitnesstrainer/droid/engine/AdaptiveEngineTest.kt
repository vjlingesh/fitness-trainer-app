package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.DayTemplate
import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.Phase
import com.fitnesstrainer.droid.plan.Slot
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate

/**
 * The engine's decisions, not its plumbing.
 *
 * Most of these are rules that look arbitrary until you know why: the rest-day guard, the
 * discount-rather-than-exclude in [AdaptiveEngine.rebuild], and the `logKind`/`logMuscles`
 * split all exist because a simpler version shipped and was wrong in a way nobody noticed for
 * a while.
 */
class AdaptiveEngineTest {
    // Mon 2026-08-24 .. Sun 2026-08-30
    private val monday = LocalDate.of(2026, 8, 24)
    private val wednesday = LocalDate.of(2026, 8, 26)

    private fun strengthSlot(title: String, ids: List<String>, muscles: List<String>) = Slot(
        kind = "strength",
        title = title,
        detail = ids.joinToString(","),
        muscles = muscles,
        exerciseIds = ids,
        countsAsTraining = true,
    )

    private fun classSlot(title: String, muscles: List<String>) = Slot(
        kind = "class",
        title = title,
        time = "18:00",
        muscles = muscles,
        countsAsTraining = true,
    )

    private fun restSlot() = Slot(kind = "rest", title = "Rest + Recovery", detail = "Walk, stretch")

    private fun exercise(id: String, muscles: List<String>, pattern: String = "push", prehab: List<String> = emptyList()) =
        Exercise(id = id, name = id, muscles = muscles, pattern = pattern, prehabFor = prehab)

    private val catalog = listOf(
        exercise("bench", listOf("chest")),
        exercise("row", listOf("lats"), pattern = "pull"),
        exercise("squat", listOf("quads"), pattern = "squat"),
        exercise("hinge", listOf("hamstrings"), pattern = "hinge"),
        exercise("curl", listOf("biceps"), pattern = "pull"),
        exercise("press", listOf("front_delts")),
        exercise("calf", listOf("calves"), pattern = "squat"),
        exercise("plank", listOf("abs"), pattern = "carry"),
        exercise("cuff", listOf("rear_delts"), pattern = "prehab", prehab = listOf("shoulder")),
        exercise("jog", listOf("quads"), pattern = "cardio"),
        exercise("stretch", listOf("hamstrings"), pattern = "mobility"),
    ).associateBy { it.id }

    private fun phase(vararg days: Pair<String, List<Slot>>) =
        Phase(id = "p", name = "Phase", week = days.map { DayTemplate(it.first, it.second) })

    private fun record(date: LocalDate, muscles: List<String>) =
        TrainingRecord(date.atTime(10, 0), muscles)

    // MARK: - Deficits

    @Test
    fun `today is excluded from what should already have happened`() {
        // Today has not happened yet, so it cannot be behind.
        val p = phase(
            "Mon" to listOf(strengthSlot("A", listOf("bench"), listOf("chest"))),
            "Wed" to listOf(strengthSlot("B", listOf("row"), listOf("lats"))),
        )
        val expected = AdaptiveEngine.expected(wednesday, p)
        assertEquals(1, expected["chest"])
        assertFalse("Wednesday's own slot must not count on Wednesday", expected.containsKey("lats"))
    }

    @Test
    fun `a deficit is what the template wanted minus what actually happened`() {
        val p = phase(
            "Mon" to listOf(strengthSlot("A", listOf("bench"), listOf("chest", "lats"))),
            "Tue" to listOf(strengthSlot("B", listOf("row"), listOf("lats"))),
        )
        val deficit = AdaptiveEngine.deficits(wednesday, p, listOf(record(monday, listOf("chest"))))
        assertFalse("the chest was trained, so it is not behind", deficit.containsKey("chest"))
        assertEquals("lats were wanted twice and trained never", 2, deficit["lats"])
    }

    /**
     * The droid half of FT-029, raised by the FT-019 parity scan and already pinned on ios
     * (`AdaptiveEngineTests.testASessionLoggedEarlierTodayAlreadyCountsAgainstTheDeficit`,
     * ios `8de0288`).
     *
     * ios filters on a `Date` carrying a time of day, so a session logged this morning counts
     * against this afternoon's deficit. This side took a `LocalDate` and excluded everything
     * from `atStartOfDay()` onward, so today's own work never counted — which tells the user they are
     * behind on something they have already done. Same category of wrong as FT-026's O-1 showing
     * a supplement as due after it was taken.
     *
     * Note this is *not* the same rule as `today is excluded from what should already have
     * happened` above. That one is about `expected`: today's planned slots are not yet owed.
     * This one is about `actual`: today's *logged* work is real and already done. The two
     * coexist, and conflating them is what produced the bug.
     */
    @Test
    fun `a session logged earlier today already counts against the deficit`() {
        val p = phase(
            "Mon" to listOf(strengthSlot("A", listOf("bench"), listOf("chest"))),
            "Tue" to listOf(strengthSlot("B", listOf("bench"), listOf("chest"))),
        )
        val thisMorning = TrainingRecord(wednesday.atTime(7, 30), listOf("chest"))

        assertEquals(
            "two Wednesday-owed exposures, nothing logged",
            2,
            AdaptiveEngine.deficits(wednesday, p, emptyList())["chest"],
        )
        assertEquals(
            "this morning's session already happened and must pay one down",
            1,
            AdaptiveEngine.deficits(wednesday, p, listOf(thisMorning))["chest"],
        )
    }

    @Test
    fun `last week's training does not pay down this week's deficit`() {
        val p = phase("Mon" to listOf(strengthSlot("A", listOf("bench"), listOf("chest"))))
        val deficit = AdaptiveEngine.deficits(
            wednesday,
            p,
            listOf(record(monday.minusDays(7), listOf("chest"))),
        )
        assertEquals(1, deficit["chest"])
    }

    @Test
    fun `hard days counts distinct days, not sessions`() {
        val history = listOf(
            record(monday, listOf("chest")),
            record(monday, listOf("lats")),
            record(monday.plusDays(1), listOf("quads")),
        )
        assertEquals(2, AdaptiveEngine.hardDays(wednesday, history))
    }

    // MARK: - Session selection

    @Test
    fun `a booked class stands whatever else is owed`() {
        // A booking is at a clock time in a room; the rotation does not get a say.
        val p = phase("Wed" to listOf(classSlot("Yin", listOf("hips"))))
        val session = AdaptiveEngine.session(wednesday, p, catalog, emptyList())
        assertEquals("Yin", session.slot?.title)
        assertFalse(session.isSwap)
    }

    @Test
    fun `a class is never rewritten, however far behind we are`() {
        val p = phase(
            "Mon" to listOf(strengthSlot("A", listOf("bench"), listOf("chest"))),
            "Tue" to listOf(strengthSlot("B", listOf("row"), listOf("chest"))),
            "Wed" to listOf(classSlot("Yin", listOf("hips"))),
        )
        val session = AdaptiveEngine.session(wednesday, p, catalog, emptyList())
        assertFalse("a class cannot be rebuilt around a deficit", session.isSwap)
        assertTrue(
            "but it should say the deficit will be picked up later",
            "next open strength slot" in session.reason,
        )
    }

    @Test
    fun `five hard days already means today is kept light`() {
        val p = phase("Wed" to listOf(strengthSlot("A", listOf("bench"), listOf("chest"))))
        val history = (0..4).map { record(monday.plusDays(it.toLong()), listOf("chest")) }
        val session = AdaptiveEngine.session(wednesday, p, catalog, history)
        assertTrue(session.exercises.isEmpty())
        assertTrue("hard days already this week" in session.reason)
        assertTrue(session.isOptionalOffer)
    }

    // MARK: - The rest-day guard

    @Test
    fun `a rest day is not interrupted for something only one exposure behind`() {
        val p = phase(
            "Mon" to listOf(strengthSlot("A", listOf("bench"), listOf("chest"))),
            "Wed" to listOf(restSlot()),
        )
        val session = AdaptiveEngine.session(wednesday, p, catalog, emptyList())
        assertTrue("one behind is not enough to spend a rest day", session.exercises.isEmpty())
        assertEquals("", session.reason)
    }

    @Test
    fun `a rest day is not interrupted when everything behind is still recovering`() {
        // No rest plus a dose the muscle can't use is the worst of both.
        val p = phase(
            "Mon" to listOf(strengthSlot("A", listOf("bench"), listOf("chest"))),
            "Tue" to listOf(strengthSlot("B", listOf("bench"), listOf("chest"))),
            "Wed" to listOf(restSlot()),
        )
        val session = AdaptiveEngine.session(
            wednesday,
            p,
            catalog,
            emptyList(),
            recovery = mapOf("chest" to 0.9),
        )
        assertTrue(session.exercises.isEmpty())
        assertTrue("still recovering" in session.reason)
        assertTrue("Rest is the work today" in session.reason)
    }

    @Test
    fun `a rest day is interrupted once something behind has actually recovered`() {
        val p = phase(
            "Mon" to listOf(strengthSlot("A", listOf("bench"), listOf("chest"))),
            "Tue" to listOf(strengthSlot("B", listOf("bench"), listOf("chest"))),
            "Wed" to listOf(restSlot()),
        )
        val session = AdaptiveEngine.session(
            wednesday,
            p,
            catalog,
            emptyList(),
            recovery = mapOf("chest" to 0.0),
        )
        assertTrue(session.exercises.isNotEmpty())
        assertTrue(session.isOptionalOffer)
        assertTrue("sessions behind" in session.reason)
    }

    // MARK: - Rebuilding

    @Test
    fun `prehab work is kept even when it covers nothing that is behind`() {
        // It is there for rehab or injury prevention, and must never be dropped.
        val rebuilt = AdaptiveEngine.rebuild(
            planned = listOf(catalog.getValue("cuff")),
            deficit = mapOf("quads" to 3),
            exercises = catalog,
        )
        assertTrue("prehab must survive a rebuild", rebuilt.any { it.id == "cuff" })
    }

    @Test
    fun `recovery discounts a deficit rather than excluding it`() {
        // A muscle three exposures behind and half-recovered should still beat one that is
        // neither behind nor recovered.
        val deficit = mapOf("chest" to 3, "lats" to 1)
        val rebuilt = AdaptiveEngine.rebuild(
            planned = emptyList(),
            deficit = deficit,
            exercises = catalog,
            recovery = mapOf("chest" to 0.5),
        )
        val chestIndex = rebuilt.indexOfFirst { it.id == "bench" }
        val latsIndex = rebuilt.indexOfFirst { it.id == "row" }
        assertTrue("both should be chosen", chestIndex >= 0 && latsIndex >= 0)
        assertTrue("3 behind at half recovery (1.5) still outranks 1 behind fully rested", chestIndex < latsIndex)
    }

    @Test
    fun `a fully recovered muscle wins a tie against a hot one`() {
        val rebuilt = AdaptiveEngine.rebuild(
            planned = emptyList(),
            deficit = mapOf("chest" to 2, "lats" to 2),
            exercises = catalog,
            recovery = mapOf("chest" to 0.9),
        )
        assertTrue(
            "the recovered muscle should be served first",
            rebuilt.indexOfFirst { it.id == "row" } < rebuilt.indexOfFirst { it.id == "bench" },
        )
    }

    @Test
    fun `cardio and mobility are never swapped in as working sets`() {
        val rebuilt = AdaptiveEngine.rebuild(
            planned = emptyList(),
            deficit = mapOf("quads" to 3, "hamstrings" to 3),
            exercises = catalog,
        )
        assertTrue(rebuilt.none { it.pattern == "cardio" })
        assertTrue(rebuilt.none { it.pattern == "mobility" })
    }

    @Test
    fun `a rebuild returns the planned session rather than something threadbare`() {
        val planned = listOf(catalog.getValue("bench"))
        val rebuilt = AdaptiveEngine.rebuild(planned, emptyMap(), emptyMap())
        assertEquals(planned, rebuilt)
    }

    // MARK: - What a log row records

    @Test
    fun `an interrupted rest day logs as strength, not as rest`() {
        // The bug this exists for: a row written from the slot alone was neither countsAsLoad
        // nor countsAsTraining, so a Sunday of eighteen logged sets left the body map cold and
        // paid down no deficit.
        val session = AdaptiveEngine.Session(
            slot = restSlot(),
            exercises = listOf(catalog.getValue("bench")),
            reason = "",
            isSwap = false,
            isOptionalOffer = true,
        )
        assertEquals("strength", session.logKind)
    }

    @Test
    fun `a rest day that stayed rest still logs as rest`() {
        val session = AdaptiveEngine.Session(restSlot(), emptyList(), "", false, false)
        assertEquals("rest", session.logKind)
    }

    @Test
    fun `muscles are derived when the slot declares none`() {
        // Empty, not null, is the case that mattered: the rest slot exists and names nothing,
        // so a `slot?.muscles ?: derived` would never reach its fallback.
        val session = AdaptiveEngine.Session(
            slot = restSlot(),
            exercises = listOf(catalog.getValue("bench"), catalog.getValue("row")),
            reason = "",
            isSwap = false,
            isOptionalOffer = true,
        )
        assertEquals(listOf("chest", "lats"), session.logMuscles)
    }

    @Test
    fun `a slot's own muscles win when it declares them`() {
        val session = AdaptiveEngine.Session(
            slot = classSlot("Yin", listOf("hips")),
            exercises = listOf(catalog.getValue("bench")),
            reason = "",
            isSwap = false,
            isOptionalOffer = false,
        )
        assertEquals(listOf("hips"), session.logMuscles)
    }

    // MARK: - Wording

    @Test
    fun `the three worst-hit muscles are named, most behind first`() {
        val text = AdaptiveEngine.behindList(
            mapOf("chest" to 1, "quads" to 3, "lats" to 2, "abs" to 1),
        )
        assertEquals("quads, lats, abs", text)
    }

    @Test
    fun `underscores are replaced so the reason reads as a sentence`() {
        assertEquals("front delts", AdaptiveEngine.behindList(mapOf("front_delts" to 2)))
    }

    @Test
    fun `the resting note says why the obvious swap did not happen`() {
        val note = AdaptiveEngine.restingNote(
            deficit = mapOf("chest" to 2, "lats" to 1),
            recovery = mapOf("chest" to 0.8),
        )
        assertTrue("chest" in note)
        assertTrue("still recovering" in note)
        assertFalse("lats are not resting and should not be named", "lats" in note)
    }

    @Test
    fun `the resting note is empty when nothing was held back, so it appends safely`() {
        assertEquals("", AdaptiveEngine.restingNote(mapOf("chest" to 2), emptyMap()))
    }

    // Advisory discount (FT-022)

    @Test
    fun `an advised-against exercise loses to an equal candidate`() {
        val catalog = mapOf(
            "advised" to exercise("advised", listOf("quads"), "squat"),
            "clear" to exercise("clear", listOf("chest"), "push"),
        )
        val chosen = AdaptiveEngine.rebuild(
            planned = emptyList(),
            deficit = mapOf("quads" to 2, "chest" to 2),
            exercises = catalog,
            advisedAgainst = setOf("advised"),
        )
        assertEquals("clear", chosen.first().id)
    }

    /**
     * Discount, not exclusion. A deficit nothing else covers must still be covered — the
     * advisory says "not today, and why", and it is the human who decides.
     */
    @Test
    fun `an advised-against exercise is still picked when it is the only cover`() {
        val catalog = mapOf("advised" to exercise("advised", listOf("quads"), "squat"))
        val chosen = AdaptiveEngine.rebuild(
            planned = emptyList(),
            deficit = mapOf("quads" to 3),
            exercises = catalog,
            advisedAgainst = setOf("advised"),
        )
        assertEquals(listOf("advised"), chosen.map { it.id })
    }

    /** An advisory never takes work off a session that already names it. */
    @Test
    fun `a planned advised-against exercise stays on the card`() {
        val planned = listOf(exercise("advised", listOf("quads"), "squat"))
        val chosen = AdaptiveEngine.rebuild(
            planned = planned,
            deficit = mapOf("quads" to 2),
            exercises = emptyMap(),
            advisedAgainst = setOf("advised"),
        )
        assertTrue(chosen.any { it.id == "advised" })
    }
}
