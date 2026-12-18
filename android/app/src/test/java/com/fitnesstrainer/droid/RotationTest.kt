package com.fitnesstrainer.droid

import com.fitnesstrainer.droid.engine.Rotation
import com.fitnesstrainer.droid.engine.TrainingRecord
import com.fitnesstrainer.droid.engine.WeeklyDeficit
import com.fitnesstrainer.droid.plan.DayTemplate
import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.Phase
import com.fitnesstrainer.droid.plan.Slot
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate

/**
 * The week as a circle rather than a grid: which session comes next when one was missed, and
 * why recovery debt is what decides.
 */
class RotationTest {
    private fun slot(
        title: String,
        kind: String = "strength",
        muscles: List<String>,
        exercises: List<String> = emptyList(),
        time: String? = null,
    ) = Slot(
        kind = kind,
        title = title,
        timeOfDay = "AM",
        time = time,
        muscles = muscles,
        exerciseIds = exercises,
        countsAsTraining = kind == "strength" || kind == "class" || exercises.isNotEmpty(),
    )

    private val catalog = listOf(
        Exercise(id = "rdl", name = "rdl", muscles = listOf("hamstrings", "glutes")),
        Exercise(id = "hip_thrust", name = "hip_thrust", muscles = listOf("glutes")),
        Exercise(id = "pullup", name = "pullup", muscles = listOf("lats", "mid_back")),
        Exercise(id = "row", name = "row", muscles = listOf("mid_back", "lats")),
        Exercise(id = "bench", name = "bench", muscles = listOf("chest", "triceps")),
    ).associateBy { it.id }

    /**
     * Mon lower, Tue yin only, Wed upper, Thu prehab (mobility, but names exercises), Fri
     * nothing, Sat a booked class at a clock time, Sun rest.
     */
    private val phase: Phase = run {
        val days = listOf(
            DayTemplate(
                "Mon",
                listOf(
                    slot("Lower A", muscles = listOf("hamstrings", "glutes"), exercises = listOf("rdl", "hip_thrust")),
                )
            ),
            DayTemplate(
                "Tue",
                listOf(
                    slot("Yin Splits", kind = "mobility", muscles = listOf("hamstrings", "glutes")),
                )
            ),
            DayTemplate(
                "Wed",
                listOf(
                    slot("Upper A", muscles = listOf("lats", "mid_back"), exercises = listOf("pullup", "row")),
                )
            ),
            DayTemplate(
                "Thu",
                listOf(
                    slot("Prehab", kind = "mobility", muscles = listOf("chest", "triceps"), exercises = listOf("bench")),
                )
            ),
            DayTemplate("Fri", emptyList()),
            DayTemplate(
                "Sat",
                listOf(
                    slot("We Build", kind = "class", muscles = listOf("glutes", "core"), time = "13:40"),
                )
            ),
            DayTemplate("Sun", listOf(slot("Rest", kind = "rest", muscles = emptyList()))),
        )
        Phase(id = "test", name = "Test", startsOn = "2026-01-01", week = days)
    }

    private fun pick(
        weekday: String,
        completed: Set<String> = emptySet(),
        deficit: Map<String, Int> = emptyMap(),
        recovery: Map<String, Double> = emptyMap(),
    ) = Rotation.pick(phase, catalog, completed, deficit, recovery, weekday)

    // ---- What is in the ring ----

    @Test
    fun `a booked class is not in the rotation`() {
        val titles = Rotation.movable(phase).map { it.slot.title }
        assertFalse("a class at 13:40 cannot roll to another day", titles.contains("We Build"))
        assertEquals(listOf("Lower A", "Upper A", "Prehab"), titles)
    }

    @Test
    fun `a class with no time is still not in the rotation`() {
        // The belt to the `time:` brace. A catalog edit that dropped a class's time must not
        // quietly make it rollable.
        assertFalse(slot("Untimed Class", kind = "class", muscles = listOf("glutes")).isMovable)
    }

    @Test
    fun `a mobility slot naming exercises is in the rotation`() {
        assertTrue(Rotation.movable(phase).map { it.slot.title }.contains("Prehab"))
    }

    // ---- The circle ----

    @Test
    fun `a full sweep reopens the set`() {
        val all = setOf("Lower A", "Upper A", "Prehab")
        assertEquals(
            "every session done means the ring wraps, not that nothing is left",
            3,
            Rotation.pending(phase, all).size,
        )
    }

    @Test
    fun `a completed session drops out of the pending set`() {
        assertEquals(
            listOf("Upper A", "Prehab"),
            Rotation.pending(phase, setOf("Lower A")).map { it.slot.title },
        )
    }

    // ---- Heat decides ----

    @Test
    fun `a missed lower day does not come back the day after yin`() {
        // Monday's lower day was missed and Yin for Splits was done instead. Splits logs as
        // mobility, so hamstrings and glutes carry partial debt on Tuesday. The upper day is
        // the one that should be offered — this is the case the whole feature is for.
        val chosen = pick(
            "Tue",
            recovery = mapOf("hamstrings" to 0.6, "glutes" to 0.6, "lats" to 0.0, "mid_back" to 0.0),
        )
        assertEquals("Upper A", chosen?.slot?.title)
        assertTrue(chosen!!.isRolled)
        assertTrue(chosen.reason, chosen.reason.contains("Rolled from Wed"))
    }

    @Test
    fun `no deficit means no roll even when an earlier session is pending`() {
        // Lower A is still pending, but there is no argument for it over the day's own work.
        val chosen = pick("Thu", completed = setOf("Upper A"))
        assertEquals("Prehab", chosen?.slot?.title)
        assertFalse(chosen!!.isRolled)
    }

    @Test
    fun `an on-plan day does not roll`() {
        // Nothing behind, nothing hot: every candidate scores the same, and in that week the
        // answer must be "do what today says" rather than whichever sorts first.
        val chosen = pick("Wed", completed = setOf("Lower A"))
        assertEquals("Upper A", chosen?.slot?.title)
        assertFalse(chosen!!.isRolled)
        assertEquals("", chosen.reason)
    }

    @Test
    fun `today wins a tie against an earlier session`() {
        assertEquals("Lower A", pick("Mon")?.slot?.title)
        assertFalse(pick("Mon")!!.isRolled)
    }

    @Test
    fun `a deficit outweighs a small amount of heat`() {
        // Recovery discounts, it does not veto: two exposures behind at a third recovered beats
        // a fresh session with nothing owed.
        val chosen = pick(
            "Thu",
            deficit = mapOf("hamstrings" to 2, "glutes" to 2),
            recovery = mapOf("hamstrings" to 0.3, "glutes" to 0.3),
        )
        assertEquals("Lower A", chosen?.slot?.title)
    }

    @Test
    fun `nothing is offered when every pending session is still hot`() {
        val hot = mapOf(
            "hamstrings" to 0.9,
            "glutes" to 0.9,
            "lats" to 0.9,
            "mid_back" to 0.9,
            "chest" to 0.9,
            "triceps" to 0.9,
        )
        assertNull(pick("Tue", recovery = hot))
        assertTrue(Rotation.restingReason(phase, emptySet()).contains("still recovering"))
    }

    @Test
    fun `score is a mean so a wide session does not win on breadth alone`() {
        val wide = Rotation.Candidate(
            slot("Wide", muscles = listOf("a", "b", "c", "d", "e", "f")),
            "Mon",
        )
        val sharp = Rotation.Candidate(slot("Sharp", muscles = listOf("a")), "Mon")
        assertEquals(
            Rotation.score(sharp, catalog, emptyMap(), emptyMap()),
            Rotation.score(wide, catalog, emptyMap(), emptyMap()),
            1e-9,
        )
    }

    // ---- The deficit half of the score ----

    @Test
    fun `the missed session comes back once its muscles cool`() {
        // With an empty history the legs are a full exposure behind by Thursday, and they have
        // cooled, so the owed leg day outscores Thursday's own.
        val thursday = LocalDate.of(2026, 8, 6)
        val deficit = WeeklyDeficit.deficits(thursday, phase, emptyList())
        val chosen = Rotation.pick(
            phase,
            catalog,
            setOf("Upper A"),
            deficit,
            mapOf("hamstrings" to 0.0, "glutes" to 0.0),
            "Thu",
        )
        assertEquals("the legs recovered, so the owed leg day returns", "Lower A", chosen?.slot?.title)
    }

    @Test
    fun `today's own session wins after a gap when nothing is more behind`() {
        // The bug that made every return from a break open on Monday's lower day: today's own
        // session was not yet "owed", so every earlier session outscored it. Nothing done all
        // week, Thursday: each session is one exposure behind, so the tie goes to today.
        // Mirrors ios RotationTests.testTodaysOwnSessionWinsAfterAGapWhenNothingIsMoreBehind.
        val thursday = LocalDate.of(2026, 8, 6)
        val chosen = Rotation.pick(
            phase,
            catalog,
            emptySet(),
            WeeklyDeficit.deficits(thursday, phase, emptyList(), includingToday = true),
            emptyMap(),
            "Thu",
        )
        assertEquals("Prehab", chosen?.slot?.title)
    }

    @Test
    fun `today is not counted as already owed`() {
        // Monday, nothing logged: Monday's own slot has not happened yet, so nothing is behind.
        assertTrue(WeeklyDeficit.deficits(LocalDate.of(2026, 8, 3), phase, emptyList()).isEmpty())
    }

    @Test
    fun `a logged session pays down the deficit`() {
        val wednesday = LocalDate.of(2026, 8, 5)
        val trained = listOf(
            TrainingRecord(LocalDate.of(2026, 8, 3).atTime(9, 0), listOf("hamstrings", "glutes")),
        )
        assertTrue(WeeklyDeficit.deficits(wednesday, phase, trained).isEmpty())
        assertEquals(
            mapOf("hamstrings" to 1, "glutes" to 1),
            WeeklyDeficit.deficits(wednesday, phase, emptyList()),
        )
    }
}
