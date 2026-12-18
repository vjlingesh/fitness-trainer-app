package com.fitnesstrainer.droid.engine

/**
 * Turns "I have N minutes" into a number of exercises.
 *
 * Pure arithmetic over three constants, kept in its own file because it is the one part of
 * time-boxing that is a judgement about the real world rather than about the plan — how long a
 * working set and its rest actually take. Tuning the feature means editing three numbers here
 * and nothing else.
 *
 * Deliberately not a catalog field. Real session duration is dominated by rest between sets and
 * setup rather than by which movement is being done, so per-exercise precision would cost an
 * authored value on every entry in two catalogs and buy very little.
 *
 * Mirrors `TimeBox` in the iOS app's `Engine/TimeBox.swift`.
 */
object TimeBox {
    /** Warm-up, cool-down, and getting to the first working set. Charged once per session. */
    const val OVERHEAD_MINUTES = 8

    /** The movement plus its rest between sets. */
    const val MINUTES_PER_EXERCISE = 6

    /**
     * Below this it is not a session.
     *
     * Without a floor a ten-minute box computes zero and [AdaptiveEngine.rebuild] returns
     * nothing, which reads on screen as "no session today" rather than "here are the two things
     * worth doing". Two is short, but it is an answer.
     */
    const val FLOOR_EXERCISES = 2

    /**
     * How many exercises fit in [minutes].
     *
     * Rounds down: promising a sixth exercise that does not fit is the failure this feature
     * exists to prevent. Clamped above by [AdaptiveEngine.MAX_EXERCISES], so a generous box
     * never builds a *longer* session than the plan otherwise would — a time box may shorten a
     * session and may never inflate one.
     */
    fun exerciseCount(minutes: Int): Int {
        val usable = minutes - OVERHEAD_MINUTES
        val raw = if (usable > 0) usable / MINUTES_PER_EXERCISE else 0
        return minOf(AdaptiveEngine.MAX_EXERCISES, maxOf(FLOOR_EXERCISES, raw))
    }
}
