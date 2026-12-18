package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.Phase
import com.fitnesstrainer.droid.plan.Slot

/**
 * Sessions that could be logged today besides the one the rotation offered.
 *
 * The android app has no swap sheet, which is why `SessionLog.wasSwapped` has existed since
 * Room v4 with nothing writing it — the Week grid reads the column and no code path sets it.
 * This is the missing half.
 *
 * Deliberately **not** a class picker. That is what the iOS app needs, because its plan is
 * built around a studio timetable and a phase's `rooms:` decide what is bookable. This catalog has no
 * classes at all and empty rooms, so a picker filtered by room would offer an empty list. The
 * question worth asking here is the other one: "I did a different session today."
 */
object SessionOptions {
    /**
     * Every session in the phase that could stand in for today's, in template order.
     *
     * A session is offerable when it has exercises to log — a rest day and a cardio slot with
     * prose instead of an exercise list are real parts of the plan but there is nothing to
     * record against them, so they are not offered as a *replacement* for a session.
     *
     * Today's own is excluded: it is already on the screen, and offering it as an alternative
     * to itself is the kind of row that makes a list look untrustworthy.
     */
    fun forPhase(phase: Phase, exercises: Map<String, Exercise>, excluding: String?): List<Slot> =
        phase.week
            .flatMap { it.slots }
            .filter { it.title != excluding && it.resolvedExercises(exercises).isNotEmpty() }
            .distinctBy { it.title }
}
