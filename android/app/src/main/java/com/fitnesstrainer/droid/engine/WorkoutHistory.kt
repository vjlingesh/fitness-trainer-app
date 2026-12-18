package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.data.CustomExercise
import com.fitnesstrainer.droid.data.ExerciseNote
import com.fitnesstrainer.droid.data.PinnedExercise
import com.fitnesstrainer.droid.data.SetLog
import com.fitnesstrainer.droid.plan.BandTension
import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.LoadType

/**
 * What the Workout screen needs to know about what has already been lifted.
 *
 * All pure list operations taking the rows as arguments, the same rule the rest of `engine/`
 * follows — a query hidden in here would mean a Compose screen redrawing by luck rather than
 * because the rows changed.
 */
object WorkoutHistory {
    /** This session's sets for one exercise, in the order they were performed. */
    fun sets(all: List<SetLog>, sessionId: Long, exerciseId: String): List<SetLog> =
        all.filter { it.sessionId == sessionId && it.exerciseId == exerciseId }
            .sortedBy { it.setIndex }

    /**
     * The sets from the **last session that trained this exercise**, so today's target is the
     * line above today's entry.
     *
     * All of that session's sets, not merely the most recent one: "last time" is a session, and
     * showing one set of it would suggest a single-set workout. Sets logged on the same day but
     * in an earlier session are deliberately included — the day is the unit the wearer thinks
     * in, and two sessions in one day is the rare case.
     */
    fun previousSets(all: List<SetLog>, exerciseId: String, beforeDayKey: String): List<SetLog> {
        val earlier = all
            .filter { it.exerciseId == exerciseId && it.dayKey < beforeDayKey }
            .sortedByDescending { it.dayKey }
        val latestDay = earlier.firstOrNull()?.dayKey ?: return emptyList()
        return earlier.filter { it.dayKey == latestDay }.sortedBy { it.setIndex }
    }

    /**
     * The best set ever logged for an exercise, **within one way of loading it**.
     *
     * [loadType] is required rather than optional, and that is the whole point. A band set and
     * a weighted set of the same exercise cannot be ranked against each other at all: there is
     * no kilogram value for a medium band, and inventing one would put a fictional number at
     * the top of the history. So they are two histories, and the caller asks for the one that
     * matches the set about to be logged.
     *
     * Within weights: heaviest, reps breaking a tie. A bodyweight set has no weight and
     * competes on reps alone.
     *
     * Within bands: the ordinal, reps breaking a tie — and only among sets on the *same* band
     * type, because a medium loop band and a medium flat band are different tensions. That
     * filtering happens at the call site, which knows the exercise; this compares what it is
     * given.
     */
    fun personalRecord(all: List<SetLog>, exerciseId: String, loadType: LoadType): SetLog? {
        val candidates = all.filter {
            it.exerciseId == exerciseId && LoadType.of(it.loadType) == loadType
        }
        return when (loadType) {
            LoadType.BAND -> candidates.maxWithOrNull(
                compareBy<SetLog> { BandTension.of(it.bandTension)?.ordinal ?: -1 }
                    .thenBy { it.reps },
            )
            else -> candidates.maxWithOrNull(
                compareBy<SetLog> { it.weightKg ?: 0.0 }.thenBy { it.reps },
            )
        }
    }

    /** Notes against one exercise in one session, oldest first. */
    fun notes(all: List<ExerciseNote>, sessionId: Long, exerciseId: String): List<ExerciseNote> =
        all.filter { it.sessionId == sessionId && it.exerciseId == exerciseId }
            .sortedBy { it.stampedAt }

    /** The next set number for an exercise in a session. One-based, as the screen shows it. */
    fun nextSetIndex(all: List<SetLog>, sessionId: Long, exerciseId: String): Int =
        sets(all, sessionId, exerciseId).size + 1

    /**
     * Exercises to show beyond the ones the session planned.
     *
     * Three sources, and the union rather than a precedence order: an exercise pinned to this
     * slot, a custom exercise that has sets logged against this session, and any catalog
     * exercise with sets logged against this session that the plan did not schedule. The last
     * one matters because the engine can rebuild a session *after* sets were logged against it —
     * dropping an exercise that has real sets would hide work that actually happened.
     *
     * Ordered by id so the list does not reshuffle between recompositions.
     */
    fun extraExercises(
        slotTitle: String,
        sessionId: Long,
        planned: List<Exercise>,
        catalog: Map<String, Exercise>,
        customExercises: List<CustomExercise>,
        pins: List<PinnedExercise>,
        setLogs: List<SetLog>,
    ): List<Exercise> {
        val plannedIds = planned.map { it.id }.toSet()
        val custom = customExercises.associate { it.exerciseId to it.asExercise() }

        val withSets = setLogs.filter { it.sessionId == sessionId }.map { it.exerciseId }.toSet()
        val pinned = pins.filter { it.slotTitle == slotTitle }.map { it.exerciseId }.toSet()

        return (withSets + pinned)
            .asSequence()
            .filter { it !in plannedIds }
            .mapNotNull { catalog[it] ?: custom[it] }
            .distinctBy { it.id }
            .sortedBy { it.id }
            .toList()
    }
}

/**
 * A custom exercise as the rest of the app sees it.
 *
 * It becomes an ordinary [Exercise] at the boundary so nothing downstream — the engine, the
 * body map, the screen — has to know the difference between something the catalog planned and
 * something the user invented.
 */
fun CustomExercise.asExercise(): Exercise = Exercise(
    id = exerciseId,
    name = name,
    muscles = muscleList,
    pattern = pattern,
)
