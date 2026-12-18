package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.data.ExerciseProgressState
import com.fitnesstrainer.droid.plan.Exercise

/**
 * Serves the rung the user is actually on, under the id the plan asks for.
 *
 * A lookup in front of the engine rather than a change to it: [AdaptiveEngine], [Rotation] and
 * [MuscleHeat] keep working with exercise ids exactly as they always have. A slot still names
 * `step_down`; that id just now resolves to `step_down_easy`'s content when that is the
 * current rung.
 *
 * **Only the anchor carries a ladder** (the loader enforces it), which is what gives a ladder
 * one identity. State is stored against the anchor, and [anchorsByRung] maps any rung id back
 * to it — a set is logged against the *substituted* exercise, so without that mapping progress
 * would be recorded against the rung and the ladder would never advance.
 */
object LadderResolution {
    /**
     * The catalog with each anchor's key serving its current rung's content.
     *
     * **Every key survives**, including rungs that aren't current. The body map looks a logged
     * set's `exerciseId` up in this map, and a missing key contributes no muscles — which is
     * indistinguishable from "trained nothing" and is how real work vanishes from the figure.
     * For the narrower map the swap pool wants, see [swappable].
     */
    fun resolve(
        exercisesById: Map<String, Exercise>,
        states: List<ExerciseProgressState>,
    ): Map<String, Exercise> {
        val anchors = exercisesById.values.filter { it.ladder.isNotEmpty() }
        if (anchors.isEmpty()) return exercisesById

        val stateById = states.associateBy { it.exerciseId }
        val substitutions = anchors.mapNotNull { anchor ->
            val rung = ExerciseProgression.currentRung(anchor, stateById[anchor.id])
            val target = anchor.ladder.getOrNull(rung)?.let { exercisesById[it] } ?: return@mapNotNull null
            anchor.id to target
        }.toMap()
        if (substitutions.isEmpty()) return exercisesById

        return exercisesById.mapValues { (id, exercise) -> substitutions[id] ?: exercise }
    }

    /**
     * The subset [AdaptiveEngine] may build a session from: the resolved catalog with every
     * non-anchor rung dropped.
     *
     * Without this, adding rungs to the catalog also adds them to the swap-in pool, where
     * three entries all working quads let one rebuilt session offer the low step *and* the
     * loaded step. The anchor's key already carries whichever rung is current, so the others
     * are redundant here — and only here. Nothing names a bare rung in a slot, so dropping
     * them costs no lookup.
     */
    fun swappable(
        exercisesById: Map<String, Exercise>,
        states: List<ExerciseProgressState>,
    ): Map<String, Exercise> {
        val rungs = nonAnchorRungs(exercisesById)
        if (rungs.isEmpty()) return exercisesById
        return resolve(exercisesById, states).filterKeys { it !in rungs }
    }

    /**
     * Every exercise id that participates in a ladder, mapped to the anchor owning its state.
     * An anchor maps to itself; an exercise in no ladder is absent.
     */
    fun anchorsByRung(exercisesById: Map<String, Exercise>): Map<String, String> {
        val out = mutableMapOf<String, String>()
        for (anchor in exercisesById.values) {
            if (anchor.ladder.isEmpty()) continue
            for (rung in anchor.ladder) out[rung] = anchor.id
        }
        return out
    }

    /** Ladder members that are not themselves an anchor. */
    private fun nonAnchorRungs(exercisesById: Map<String, Exercise>): Set<String> =
        exercisesById.values
            .filter { it.ladder.isNotEmpty() }
            .flatMap { anchor -> anchor.ladder.filter { it != anchor.id } }
            .toSet()
}
