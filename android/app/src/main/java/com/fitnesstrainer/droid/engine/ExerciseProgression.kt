package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.data.ExerciseProgressState
import com.fitnesstrainer.droid.data.PainLog
import com.fitnesstrainer.droid.data.SetLog
import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.ProgressionPattern

/**
 * Whether one exercise has earned a rung on its own ladder, or lost one.
 *
 * Pure, on the same terms as [AdaptiveEngine] and [Rotation]: no Room, no clock of its own,
 * everything by argument. It asks about one exercise at a time and knows nothing about any
 * other — which is the whole point of the design. Two rehabbing joints can be at completely
 * different stages, and a single plan-wide phase could never let one move without the other.
 *
 * A verdict is **proposed, never applied.** Nothing here writes state; the caller decides
 * whether to act on it, and the user decides whether the caller may. That is deliberate in
 * both directions — the catalog's own monthly checklist warns that advancing early costs a
 * re-injury, and a false "you're getting worse" is demoralising enough to be its own harm.
 *
 * See `design note 2026-08-30-per-exercise-adaptive-progression-design.md`.
 */
object ExerciseProgression {
    enum class Action { ADVANCE, REGRESS, HOLD }

    data class Verdict(
        val exerciseId: String,
        val action: Action,
        /** What to tell them. Empty when nothing is being proposed. */
        val reason: String,
    )

    /**
     * Where this exercise currently sits on its ladder.
     *
     * With no stored state the answer is the exercise's **own index in its own ladder**, not
     * zero. `step_down` is the middle of its three rungs because a year of supervised lifting
     * means the working version is where the user starts; defaulting to the bottom would silently
     * demote them on day one. Falls back to the bottom only when the catalog is malformed —
     * the loader rejects that case, so this is belt and braces.
     */
    fun currentRung(exercise: Exercise, state: ExerciseProgressState?): Int {
        state?.let { return it.rung }
        return exercise.ladder.indexOf(exercise.id).coerceAtLeast(0)
    }

    /**
     * [recentSets] and [recentPain] must already be filtered to this exercise and to whatever
     * lookback window the caller considers current — this function windows nothing itself,
     * the same way [AdaptiveEngine.rebuild] takes its deficit pre-computed rather than
     * deriving it.
     */
    fun evaluate(
        exercise: Exercise,
        pattern: ProgressionPattern,
        state: ExerciseProgressState?,
        recentSets: List<SetLog>,
        recentPain: List<PainLog>,
    ): Verdict {
        fun hold() = Verdict(exercise.id, Action.HOLD, "")

        // Nothing to move along. The loader forbids a progression_pattern without a ladder,
        // but a hand-built Exercise in a test can still get here.
        if (exercise.ladder.size < 2) return hold()

        val rung = currentRung(exercise, state)
        val worstPain = recentPain.maxByOrNull { PainLog.SEVERITY_ORDER.indexOf(it.severity) }

        // Regression outranks progression. A window that both hit its rep target and produced
        // real pain is not a window that earned anything — reading the reps first would
        // advance them straight through the signal that says stop.
        if (worstPain != null && isWorseThan(worstPain.severity, pattern.advanceMaxPain)) {
            val painful = recentPain.count { isWorseThan(it.severity, pattern.advanceMaxPain) }
            if (painful >= pattern.regressPainfulSessions) {
                return regress(exercise, rung, painReason(worstPain.severity)) ?: hold()
            }
            // Under the count that would pull back, but still not a window to advance on.
            return hold()
        }

        val sessions = recentSets.groupBy { it.sessionId }
        val minReps = pattern.advanceMinReps

        // A session counts by its BEST set, not its worst: a lighter opening set before a
        // working set at target is a normal session, not a missed one.
        if (minReps != null && pattern.regressMissedSessions != null) {
            val missed = sessions.count { (_, sets) -> sets.maxOf { it.reps } < minReps }
            if (missed >= pattern.regressMissedSessions) {
                return regress(exercise, rung, MISSED_REASON) ?: hold()
            }
        }

        val atTarget = sessions.count { (_, sets) ->
            minReps == null || sets.maxOf { it.reps } >= minReps
        }
        if (atTarget >= pattern.advanceSessions) {
            if (rung >= exercise.ladder.lastIndex) return hold()
            return Verdict(
                exercise.id,
                Action.ADVANCE,
                "Clean and pain-free for ${pattern.advanceSessions} sessions.",
            )
        }

        return hold()
    }

    /**
     * Every ladder this session touched, judged. Only [Action.ADVANCE] and [Action.REGRESS]
     * come back — a hold is not something to interrupt them with.
     *
     * Two things here are easy to get wrong and are what this function exists to centralise.
     *
     * **Sets are attributed to the anchor, not the rung.** A set is logged against the
     * *substituted* exercise, so work on `step_down_easy` has to count toward `step_down`'s
     * ladder or the ladder never advances at all.
     *
     * **History is counted from the last rung change**, via [ExerciseProgressState.since].
     * Moving a rung resets the clock: three sessions earned at the old rung should not
     * immediately earn the next one too.
     */
    fun verdicts(
        sessionId: Long,
        exercisesById: Map<String, Exercise>,
        patternsById: Map<String, ProgressionPattern>,
        states: List<ExerciseProgressState>,
        sets: List<SetLog>,
        pain: List<PainLog>,
    ): List<Verdict> {
        val anchors = LadderResolution.anchorsByRung(exercisesById)
        val stateById = states.associateBy { it.exerciseId }

        val touched = sets.asSequence()
            .filter { it.sessionId == sessionId }
            .mapNotNull { anchors[it.exerciseId] }
            .distinct()
            .toList()

        return touched.mapNotNull { anchorId ->
            val anchor = exercisesById[anchorId] ?: return@mapNotNull null
            val pattern = patternsById[anchor.progressionPattern] ?: return@mapNotNull null
            val state = stateById[anchorId]
            val since = state?.since ?: Long.MIN_VALUE

            // Any rung of this ladder counts toward it, since the last rung change.
            val rungIds = anchor.ladder.toSet()
            val mine = sets.filter { it.exerciseId in rungIds && it.stampedAt >= since }
            val myPain = pain.filter { it.exerciseId in rungIds && it.at >= since }

            evaluate(anchor, pattern, state, mine, myPain)
                .takeIf { it.action != Action.HOLD }
        }
    }

    /**
     * Ladder exercises this session logged short of their rung's rep target — the ones worth
     * asking about, and only those.
     *
     * The prompt is not a per-session ritual. Asking after every set trains them to dismiss it,
     * and a dismissed prompt is worth less than no prompt: the engine reads an absent answer as
     * "never asked", which is the honest reading, but only if the asking meant something.
     *
     * Returns anchor ids, since that is what a ladder is keyed by.
     */
    fun needsPainCheck(
        sessionId: Long,
        exercisesById: Map<String, Exercise>,
        patternsById: Map<String, ProgressionPattern>,
        sets: List<SetLog>,
    ): List<String> {
        val anchors = LadderResolution.anchorsByRung(exercisesById)
        return sets.asSequence()
            .filter { it.sessionId == sessionId }
            .groupBy { anchors[it.exerciseId] }
            .mapNotNull { (anchorId, logged) ->
                if (anchorId == null) return@mapNotNull null
                val anchor = exercisesById[anchorId] ?: return@mapNotNull null
                val target = patternsById[anchor.progressionPattern]?.advanceMinReps
                    ?: return@mapNotNull null
                anchorId.takeIf { logged.maxOf { set -> set.reps } < target }
            }
            .sorted()
    }

    /**
     * The rung [verdict] moves to, clamped to the ladder. Returns the current rung unchanged
     * when there is nowhere left to go, so a caller can always write the result.
     */
    fun rungAfter(exercise: Exercise, current: Int, verdict: Verdict): Int {
        val step = when (verdict.action) {
            Action.ADVANCE -> 1
            Action.REGRESS -> -1
            Action.HOLD -> 0
        }
        return (current + step).coerceIn(0, exercise.ladder.lastIndex.coerceAtLeast(0))
    }

    /** Null when there is no rung left to step back to, which is not a failure. */
    private fun regress(exercise: Exercise, rung: Int, reason: String): Verdict? {
        if (rung <= 0) return null
        return Verdict(exercise.id, Action.REGRESS, reason)
    }

    private const val MISSED_REASON =
        "Short of the rep target more than once. Dropping a rung to build it back."

    private fun painReason(severity: String): String = when (severity) {
        PainLog.SHARP -> "Sharp pain reported. Stepping back is the faster way forward."
        else -> "Pain reported on a movement that shouldn't produce any."
    }

    /** Strictly worse, by [PainLog.SEVERITY_ORDER]. An unknown severity is treated as mildest. */
    private fun isWorseThan(severity: String, ceiling: String): Boolean {
        val actual = PainLog.SEVERITY_ORDER.indexOf(severity)
        val limit = PainLog.SEVERITY_ORDER.indexOf(ceiling)
        if (actual < 0 || limit < 0) return false
        return actual > limit
    }
}
