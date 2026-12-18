package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.data.PainLog
import com.fitnesstrainer.droid.plan.Advisory
import com.fitnesstrainer.droid.plan.Exercise
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * One test per condition, both firing and not. The failure this guards against is a condition
 * that quietly never fires: nothing in the app would look wrong, and the movement would simply
 * never be advised against.
 *
 * Twin of `ExerciseAdvisoryTests.swift`.
 */
class ExerciseAdvisoryTest {
    private val now = 1_756_600_000_000L
    private val day = 86_400_000L

    private fun exercise(
        id: String = "ohp",
        muscles: List<String> = listOf("front_delts"),
        advisories: List<Advisory>,
    ) = Exercise(
        id = id,
        name = "Overhead press",
        muscles = muscles,
        pattern = "push",
        advisories = advisories,
        gym = "Barbell",
        home = "Band",
    )

    private fun advisory(
        kind: String,
        threshold: Double = 0.5,
        severity: String = "mild",
        withinDays: Int = 7,
        phases: List<String> = emptyList(),
        say: String = "reason",
    ) = Advisory(
        kind = kind,
        say = say,
        threshold = threshold,
        severity = severity,
        withinDays = withinDays,
        phases = phases,
    )

    private fun signals(
        recovery: Map<String, Double> = emptyMap(),
        phaseId: String = "build",
        pain: Map<String, ExerciseAdvisory.PainSignal> = emptyMap(),
        held: Set<String> = emptySet(),
        cycle: CycleSymptoms = CycleSymptoms.NONE,
    ) = ExerciseAdvisory.DaySignals(recovery, phaseId, pain, held, cycle)

    @Test
    fun `no advisories says nothing`() {
        val ex = exercise(advisories = emptyList())
        assertTrue(
            ExerciseAdvisory.reasons(ex, signals(recovery = mapOf("front_delts" to 1.0)), now).isEmpty(),
        )
    }

    @Test
    fun `muscle_hot fires at or above threshold`() {
        val ex = exercise(advisories = listOf(advisory("muscle_hot", threshold = 0.6, say = "hot")))
        assertEquals(
            listOf("hot"),
            ExerciseAdvisory.reasons(ex, signals(recovery = mapOf("front_delts" to 0.6)), now),
        )
        assertTrue(
            ExerciseAdvisory.reasons(ex, signals(recovery = mapOf("front_delts" to 0.59)), now).isEmpty(),
        )
    }

    @Test
    fun `muscle_hot reads any muscle the exercise names`() {
        val ex = exercise(
            muscles = listOf("front_delts", "triceps"),
            advisories = listOf(advisory("muscle_hot", threshold = 0.5, say = "hot")),
        )
        assertEquals(
            listOf("hot"),
            ExerciseAdvisory.reasons(ex, signals(recovery = mapOf("triceps" to 0.9)), now),
        )
    }

    @Test
    fun `pain_recent respects severity and window`() {
        val ex = exercise(advisories = listOf(advisory("pain_recent", severity = "mild", say = "sore")))

        val recentMild = mapOf("ohp" to ExerciseAdvisory.PainSignal("mild", now - day))
        assertEquals(listOf("sore"), ExerciseAdvisory.reasons(ex, signals(pain = recentMild), now))

        val oldMild = mapOf("ohp" to ExerciseAdvisory.PainSignal("mild", now - 8 * day))
        assertTrue(ExerciseAdvisory.reasons(ex, signals(pain = oldMild), now).isEmpty())

        // `none` is a row that was asked and answered fine. It is not an absent row, and it is
        // not a reason to advise against anything.
        val recentNone = mapOf("ohp" to ExerciseAdvisory.PainSignal("none", now))
        assertTrue(ExerciseAdvisory.reasons(ex, signals(pain = recentNone), now).isEmpty())
    }

    @Test
    fun `pain_recent fires on a severity worse than the one named`() {
        val ex = exercise(advisories = listOf(advisory("pain_recent", severity = "mild", say = "sore")))
        val sharp = mapOf("ohp" to ExerciseAdvisory.PainSignal("sharp", now))
        assertEquals(listOf("sore"), ExerciseAdvisory.reasons(ex, signals(pain = sharp), now))
    }

    @Test
    fun `pain_recent reads only this exercise's rows`() {
        val ex = exercise(advisories = listOf(advisory("pain_recent", say = "sore")))
        val elsewhere = mapOf("squat" to ExerciseAdvisory.PainSignal("sharp", now))
        assertTrue(ExerciseAdvisory.reasons(ex, signals(pain = elsewhere), now).isEmpty())
    }

    @Test
    fun `ladder_held`() {
        val ex = exercise(advisories = listOf(advisory("ladder_held", say = "held")))
        assertEquals(listOf("held"), ExerciseAdvisory.reasons(ex, signals(held = setOf("ohp")), now))
        assertTrue(ExerciseAdvisory.reasons(ex, signals(held = setOf("squat")), now).isEmpty())
    }

    @Test
    fun `phase_in`() {
        val ex = exercise(advisories = listOf(advisory("phase_in", phases = listOf("deload"), say = "deload")))
        assertEquals(listOf("deload"), ExerciseAdvisory.reasons(ex, signals(phaseId = "deload"), now))
        assertTrue(ExerciseAdvisory.reasons(ex, signals(phaseId = "build"), now).isEmpty())
    }

    /**
     * The one intentional divergence from ios, which has no cycle signal and passes null. Here
     * the real enum is read, and only moderate and heavy count.
     */
    @Test
    fun `cycle_heavy fires only at moderate and above`() {
        val ex = exercise(advisories = listOf(advisory("cycle_heavy", say = "heavy")))
        assertEquals(listOf("heavy"), ExerciseAdvisory.reasons(ex, signals(cycle = CycleSymptoms.HEAVY), now))
        assertEquals(
            listOf("heavy"),
            ExerciseAdvisory.reasons(ex, signals(cycle = CycleSymptoms.MODERATE), now),
        )
        assertTrue(ExerciseAdvisory.reasons(ex, signals(cycle = CycleSymptoms.MILD), now).isEmpty())
        assertTrue(ExerciseAdvisory.reasons(ex, signals(cycle = CycleSymptoms.NONE), now).isEmpty())
    }

    @Test
    fun `multiple conditions return multiple reasons in catalog order`() {
        val ex = exercise(
            advisories = listOf(
                advisory("muscle_hot", threshold = 0.5, say = "first"),
                advisory("ladder_held", say = "second"),
            ),
        )
        assertEquals(
            listOf("first", "second"),
            ExerciseAdvisory.reasons(
                ex,
                signals(recovery = mapOf("front_delts" to 0.9), held = setOf("ohp")),
                now,
            ),
        )
    }

    /**
     * A plan.json from a newer catalog than this build. Silence is the safe reading: an advisory
     * that cannot be evaluated must not become one that always fires.
     */
    @Test
    fun `an unknown condition is silent rather than a crash`() {
        val ex = exercise(advisories = listOf(advisory("body_fat_above", say = "unreadable")))
        assertTrue(ExerciseAdvisory.reasons(ex, signals(), now).isEmpty())
    }

    /**
     * Two rows for one exercise inside the window: the advisory must read the worse one, or a
     * mild follow-up quietly cancels a sharp report.
     */
    @Test
    fun `worstPain keeps the worst row per exercise`() {
        val worst = ExerciseAdvisory.worstPain(
            listOf(
                PainLog(exerciseId = "ohp", at = now - 3_600_000, severity = "mild"),
                PainLog(exerciseId = "ohp", at = now - 7_200_000, severity = "sharp"),
                PainLog(exerciseId = "squat", at = now, severity = "none"),
            ),
        )
        assertEquals("sharp", worst["ohp"]?.severity)
        assertEquals("none", worst["squat"]?.severity)
    }

    @Test
    fun `advisedAgainst names every exercise with something firing`() {
        val catalog = mapOf(
            "ohp" to exercise(advisories = listOf(advisory("muscle_hot", threshold = 0.5, say = "hot"))),
            "row" to exercise(id = "row", muscles = listOf("lats"), advisories = emptyList()),
        )
        val advised = ExerciseAdvisory.advisedAgainst(
            catalog,
            signals(recovery = mapOf("front_delts" to 0.9)),
            now,
        )
        assertEquals(setOf("ohp"), advised)
    }
}
