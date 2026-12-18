package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.data.ExerciseProgressState
import com.fitnesstrainer.droid.data.PainLog
import com.fitnesstrainer.droid.data.SetLog
import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.ProgressionPattern
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The rules that decide whether one exercise has earned a rung, or lost one.
 *
 * Every case here is a table of history in and one verdict out — the engine is pure, so a
 * test needs no database, no clock and no Compose.
 */
class ExerciseProgressionTest {
    private val singleLegSquat = ProgressionPattern(
        id = "single_leg_squat",
        advanceSessions = 3,
        advanceMinReps = 8,
        advanceMaxPain = PainLog.MILD,
        regressMissedSessions = 2,
        regressPainfulSessions = 1,
    )

    /** The shoulder/spine shape: no pain tolerance, and one bad session is enough. */
    private val press = ProgressionPattern(
        id = "press",
        advanceSessions = 3,
        advanceMinReps = 10,
        advanceMaxPain = PainLog.NONE,
        regressMissedSessions = 1,
        regressPainfulSessions = 1,
    )

    /** No rep target at all — SetLog has no duration column to check a hold against. */
    private val isometric = ProgressionPattern(
        id = "isometric_rehab",
        advanceSessions = 3,
        advanceMinReps = null,
        advanceMaxPain = PainLog.MILD,
        regressMissedSessions = null,
        regressPainfulSessions = 1,
    )

    private val stepDown = Exercise(
        id = "step_down",
        progressionPattern = "single_leg_squat",
        ladder = listOf("step_down_easy", "step_down", "step_down_weighted"),
    )

    private fun set(session: Long, reps: Int) = SetLog(
        sessionId = session,
        dayKey = "2026-09-01",
        exerciseId = "step_down",
        setIndex = 0,
        reps = reps,
        weightKg = null,
        stampedAt = session,
    )

    private fun pain(severity: String, at: Long = 1L) =
        PainLog(exerciseId = "step_down", at = at, severity = severity)

    private fun verdict(
        pattern: ProgressionPattern = singleLegSquat,
        state: ExerciseProgressState? = null,
        sets: List<SetLog> = emptyList(),
        pain: List<PainLog> = emptyList(),
    ) = ExerciseProgression.evaluate(stepDown, pattern, state, sets, pain)

    // --- Advancing ---------------------------------------------------------------------

    @Test
    fun `three sessions at target with no pain earns an advance`() {
        val v = verdict(sets = listOf(set(1, 8), set(2, 8), set(3, 10)))
        assertEquals(ExerciseProgression.Action.ADVANCE, v.action)
    }

    @Test
    fun `sessions are counted, not sets - three sets in one session is one session`() {
        val v = verdict(sets = listOf(set(1, 8), set(1, 8), set(1, 8)))
        assertEquals(ExerciseProgression.Action.HOLD, v.action)
    }

    @Test
    fun `a session counts when its best set reaches target, not its worst`() {
        // A working set at target after a lighter opener is a session at target.
        val v = verdict(sets = listOf(set(1, 5), set(1, 9), set(2, 8), set(3, 8)))
        assertEquals(ExerciseProgression.Action.ADVANCE, v.action)
    }

    @Test
    fun `a pattern with no rep target advances on session count alone`() {
        val v = verdict(pattern = isometric, sets = listOf(set(1, 0), set(2, 0), set(3, 0)))
        assertEquals(ExerciseProgression.Action.ADVANCE, v.action)
    }

    @Test
    fun `pain within the pattern's tolerance does not block an advance`() {
        val v = verdict(
            sets = listOf(set(1, 8), set(2, 8), set(3, 8)),
            pain = listOf(pain(PainLog.MILD)),
        )
        assertEquals(ExerciseProgression.Action.ADVANCE, v.action)
    }

    @Test
    fun `already at the top rung never proposes an advance`() {
        val top = ExerciseProgressState(exerciseId = "step_down", rung = 2, since = 0L)
        val v = verdict(state = top, sets = listOf(set(1, 8), set(2, 8), set(3, 8)))
        assertEquals(ExerciseProgression.Action.HOLD, v.action)
    }

    // --- Regressing --------------------------------------------------------------------

    @Test
    fun `pain worse than the pattern tolerates proposes a regress`() {
        val v = verdict(sets = listOf(set(1, 8)), pain = listOf(pain(PainLog.SHARP)))
        assertEquals(ExerciseProgression.Action.REGRESS, v.action)
    }

    @Test
    fun `a pattern tolerating no pain regresses on mild`() {
        val v = verdict(pattern = press, sets = listOf(set(1, 10)), pain = listOf(pain(PainLog.MILD)))
        assertEquals(ExerciseProgression.Action.REGRESS, v.action)
    }

    @Test
    fun `pain outranks a clean rep count in the same window`() {
        // Three sessions at target would otherwise advance. It must not.
        val v = verdict(
            sets = listOf(set(1, 8), set(2, 8), set(3, 8)),
            pain = listOf(pain(PainLog.SHARP)),
        )
        assertEquals(ExerciseProgression.Action.REGRESS, v.action)
    }

    @Test
    fun `missing the rep target enough times proposes a regress`() {
        val v = verdict(sets = listOf(set(1, 5), set(2, 4)))
        assertEquals(ExerciseProgression.Action.REGRESS, v.action)
    }

    @Test
    fun `one missed session is enough on the stricter patterns`() {
        val v = verdict(pattern = press, sets = listOf(set(1, 6)))
        assertEquals(ExerciseProgression.Action.REGRESS, v.action)
    }

    @Test
    fun `a pattern with no rep target never regresses on reps`() {
        // Zero reps logged against an isometric is how a hold is recorded, not a failure.
        val v = verdict(pattern = isometric, sets = listOf(set(1, 0), set(2, 0)))
        assertEquals(ExerciseProgression.Action.HOLD, v.action)
    }

    @Test
    fun `already at the bottom rung never proposes a regress`() {
        val bottom = ExerciseProgressState(exerciseId = "step_down", rung = 0, since = 0L)
        val v = verdict(state = bottom, sets = listOf(set(1, 8)), pain = listOf(pain(PainLog.SHARP)))
        assertEquals(ExerciseProgression.Action.HOLD, v.action)
    }

    // --- Holding -----------------------------------------------------------------------

    @Test
    fun `not enough sessions yet holds`() {
        val v = verdict(sets = listOf(set(1, 8)))
        assertEquals(ExerciseProgression.Action.HOLD, v.action)
    }

    @Test
    fun `no history at all holds`() {
        assertEquals(ExerciseProgression.Action.HOLD, verdict().action)
    }

    @Test
    fun `an exercise with no ladder is never a verdict`() {
        val plain = Exercise(id = "farmer_carry", progressionPattern = "single_leg_squat")
        val v = ExerciseProgression.evaluate(
            plain,
            singleLegSquat,
            null,
            listOf(set(1, 8), set(2, 8), set(3, 8)),
            emptyList(),
        )
        assertEquals(ExerciseProgression.Action.HOLD, v.action)
    }

    // --- The default rung --------------------------------------------------------------

    @Test
    fun `with no state the rung is the exercise's own place in its ladder`() {
        // step_down is index 1 of three. Defaulting to 0 would silently demote them.
        assertEquals(1, ExerciseProgression.currentRung(stepDown, null))
    }

    @Test
    fun `an exercise absent from its own ladder falls back to the bottom`() {
        val odd = Exercise(id = "ghost", ladder = listOf("a", "b"))
        assertEquals(0, ExerciseProgression.currentRung(odd, null))
    }

    @Test
    fun `stored state wins over the catalog default`() {
        val state = ExerciseProgressState(exerciseId = "step_down", rung = 0, since = 0L)
        assertEquals(0, ExerciseProgression.currentRung(stepDown, state))
    }

    // --- Session-level verdicts --------------------------------------------------------

    private val easy = Exercise(id = "step_down_easy", name = "Low Step")
    private val hard = Exercise(id = "step_down_weighted", name = "Loaded")
    private val plainExercise = Exercise(id = "farmer_carry", name = "Farmer Carry")
    private val catalog = listOf(easy, stepDown, hard, plainExercise).associateBy { it.id }
    private val patterns = mapOf("single_leg_squat" to singleLegSquat)

    private fun rungSet(exerciseId: String, session: Long, reps: Int, at: Long = session) = SetLog(
        sessionId = session,
        dayKey = "2026-09-01",
        exerciseId = exerciseId,
        setIndex = 0,
        reps = reps,
        weightKg = null,
        stampedAt = at,
    )

    @Test
    fun `work on a rung counts toward its anchor's ladder`() {
        // A set is logged against the SUBSTITUTED exercise. If that didn't count toward
        // step_down's ladder, the ladder could never advance at all.
        val sets = listOf(
            rungSet("step_down_easy", 1, 8),
            rungSet("step_down_easy", 2, 8),
            rungSet("step_down_easy", 3, 8),
        )
        val out = ExerciseProgression.verdicts(3, catalog, patterns, emptyList(), sets, emptyList())
        assertEquals(1, out.size)
        assertEquals("step_down", out.first().exerciseId)
        assertEquals(ExerciseProgression.Action.ADVANCE, out.first().action)
    }

    @Test
    fun `history is counted from the last rung change, not forever`() {
        // Three sessions earned the current rung. They must not immediately earn the next.
        val state = ExerciseProgressState(exerciseId = "step_down", rung = 1, since = 100L)
        val sets = listOf(
            rungSet("step_down_easy", 1, 8, at = 10L),
            rungSet("step_down_easy", 2, 8, at = 20L),
            rungSet("step_down_easy", 3, 8, at = 30L),
            rungSet("step_down", 4, 8, at = 110L),
        )
        val out = ExerciseProgression.verdicts(4, catalog, patterns, listOf(state), sets, emptyList())
        assertTrue(out.isEmpty())
    }

    @Test
    fun `only ladders this session actually touched are judged`() {
        val sets = listOf(rungSet("farmer_carry", 1, 8), rungSet("step_down", 2, 8))
        val out = ExerciseProgression.verdicts(1, catalog, patterns, emptyList(), sets, emptyList())
        assertTrue(out.isEmpty())
    }

    @Test
    fun `a hold is never surfaced`() {
        val sets = listOf(rungSet("step_down", 1, 8))
        assertTrue(
            ExerciseProgression.verdicts(1, catalog, patterns, emptyList(), sets, emptyList()).isEmpty(),
        )
    }

    @Test
    fun `an exercise whose pattern is missing from the catalog is skipped, not crashed`() {
        val sets = listOf(rungSet("step_down", 1, 8), rungSet("step_down", 2, 8), rungSet("step_down", 3, 8))
        val out = ExerciseProgression.verdicts(3, catalog, emptyMap(), emptyList(), sets, emptyList())
        assertTrue(out.isEmpty())
    }

    @Test
    fun `a session short of target is worth asking about`() {
        val sets = listOf(rungSet("step_down", 1, 5))
        assertEquals(
            listOf("step_down"),
            ExerciseProgression.needsPainCheck(1, catalog, patterns, sets),
        )
    }

    @Test
    fun `a session at target is not asked about`() {
        // Asking every session trains them to dismiss it, and a reflex dismissal is worth less
        // than no prompt at all.
        val sets = listOf(rungSet("step_down", 1, 8))
        assertTrue(ExerciseProgression.needsPainCheck(1, catalog, patterns, sets).isEmpty())
    }

    @Test
    fun `the best set decides whether to ask, not the worst`() {
        val sets = listOf(rungSet("step_down", 1, 4), rungSet("step_down", 1, 9))
        assertTrue(ExerciseProgression.needsPainCheck(1, catalog, patterns, sets).isEmpty())
    }

    @Test
    fun `a pattern with no rep target is never asked about`() {
        val isoCatalog = mapOf(
            "hold" to Exercise(
                id = "hold",
                progressionPattern = "isometric_rehab",
                ladder = listOf("hold_easy", "hold"),
            ),
            "hold_easy" to Exercise(id = "hold_easy"),
        )
        val sets = listOf(rungSet("hold", 1, 0))
        val asks = ExerciseProgression.needsPainCheck(
            1,
            isoCatalog,
            mapOf("isometric_rehab" to isometric),
            sets,
        )
        assertTrue(asks.isEmpty())
    }

    @Test
    fun `rungAfter clamps at both ends`() {
        val advance = ExerciseProgression.Verdict("step_down", ExerciseProgression.Action.ADVANCE, "")
        val regress = ExerciseProgression.Verdict("step_down", ExerciseProgression.Action.REGRESS, "")
        assertEquals(2, ExerciseProgression.rungAfter(stepDown, 2, advance))
        assertEquals(0, ExerciseProgression.rungAfter(stepDown, 0, regress))
        assertEquals(2, ExerciseProgression.rungAfter(stepDown, 1, advance))
        assertEquals(0, ExerciseProgression.rungAfter(stepDown, 1, regress))
    }

    // --- Reasons -----------------------------------------------------------------------

    @Test
    fun `an advance says how it was earned`() {
        val v = verdict(sets = listOf(set(1, 8), set(2, 8), set(3, 8)))
        assertEquals("Clean and pain-free for 3 sessions.", v.reason)
    }

    @Test
    fun `a regress says which signal tripped it`() {
        val v = verdict(sets = listOf(set(1, 8)), pain = listOf(pain(PainLog.SHARP)))
        assertEquals("Sharp pain reported. Stepping back is the faster way forward.", v.reason)
    }
}
