package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.data.PainLog
import com.fitnesstrainer.droid.plan.Advisory
import com.fitnesstrainer.droid.plan.Exercise

/**
 * Whether a movement is wrong *today*, and why — computed, unlike [Exercise.caution].
 *
 * Pure in the same sense as [Rotation] and [AdaptiveEngine]: everything it needs is an argument,
 * it has no clock of its own, and it never touches Room. That is what lets each condition be
 * tested one at a time.
 *
 * It returns **reasons, never a verdict**. There is deliberately no `isBlocked`: a boolean is the
 * shape a caller reaches for when it wants to hide something, and hiding is the one thing this
 * must not do. The strings are authored in the catalog; nothing here writes prose.
 *
 * Mirrors `ExerciseAdvisory` in the iOS app's `Engine/ExerciseAdvisory.swift`. The one
 * intentional divergence is [DaySignals.cycle]: this app has a real cycle signal and populates
 * it, while ios passes null because it has none.
 */
object ExerciseAdvisory {
    /** The worst pain reported against one exercise recently, flattened out of [PainLog]. */
    data class PainSignal(
        val severity: String,
        /** Epoch milliseconds, the same convention every timestamped row here uses. */
        val at: Long,
    )

    /** Everything the conditions read, gathered once per screen rather than once per exercise. */
    data class DaySignals(
        /**
         * muscle -> outstanding recovery debt, 0..1, as [MuscleHeat.debtByMuscle] gives it. The
         * engine's clamped number, not the body map's graded one — a `threshold` is authored
         * against "fraction of the recovery window still owed".
         */
        val recovery: Map<String, Double> = emptyMap(),
        val phaseId: String = "",
        /** exercise id -> worst recent pain row. */
        val pain: Map<String, PainSignal> = emptyMap(),
        /** Exercise ids whose ladder rung is currently held. */
        val held: Set<String> = emptySet(),
        /** Reported cycle symptoms. [CycleSymptoms.NONE] where nothing was reported. */
        val cycle: CycleSymptoms = CycleSymptoms.NONE,
    )

    /** Symptom levels heavy enough to advise against. */
    private val HEAVY_CYCLE = setOf(CycleSymptoms.MODERATE, CycleSymptoms.HEAVY)

    private const val DAY_MILLIS = 86_400_000L

    /**
     * The authored `say` of every condition that fires, in catalog order. Empty is the common
     * case and means there is nothing to show.
     */
    fun reasons(exercise: Exercise, signals: DaySignals, now: Long): List<String> =
        exercise.advisories.filter { fires(it, exercise, signals, now) }.map { it.say }

    private fun fires(
        advisory: Advisory,
        exercise: Exercise,
        signals: DaySignals,
        now: Long,
    ): Boolean = when (advisory.kind) {
        "muscle_hot" ->
            exercise.muscles.any { (signals.recovery[it] ?: 0.0) >= advisory.threshold }

        "pain_recent" -> {
            val reported = signals.pain[exercise.id]
            val cutoff = now - advisory.withinDays * DAY_MILLIS
            // At or worse than the named severity. [isWorse] is strict, so equality is its own
            // check — and equality is the case that matters most, since `mild` named against
            // `mild` reported is what most of these are authored for.
            reported != null &&
                reported.at >= cutoff &&
                (reported.severity == advisory.severity || isWorse(reported.severity, advisory.severity))
        }

        "ladder_held" -> exercise.id in signals.held
        "phase_in" -> advisory.phases.contains(signals.phaseId)
        "cycle_heavy" -> signals.cycle in HEAVY_CYCLE

        // A plan written by a newer catalog than this build. Silence, because an advisory that
        // cannot be evaluated must not become one that always fires — it would discount the
        // exercise's score and show no reason for it.
        else -> false
    }

    /** Strictly worse than [ceiling]; an unreadable severity on either side is not worse. */
    private fun isWorse(severity: String, ceiling: String): Boolean {
        val actual = PainLog.SEVERITY_ORDER.indexOf(severity)
        val limit = PainLog.SEVERITY_ORDER.indexOf(ceiling)
        if (actual < 0 || limit < 0) return false
        return actual > limit
    }

    /**
     * Worst pain per exercise out of the rows a screen holds.
     *
     * Worst, not latest: a mild row logged an hour after a sharp one must not cancel it — the
     * joint did not stop having been hurt.
     */
    fun worstPain(rows: List<PainLog>): Map<String, PainSignal> {
        val out = mutableMapOf<String, PainSignal>()
        for (row in rows) {
            val candidate = PainSignal(row.severity, row.at)
            val existing = out[row.exerciseId]
            if (existing == null || isWorse(candidate.severity, existing.severity)) {
                out[row.exerciseId] = candidate
            }
        }
        return out
    }

    /**
     * Exercise ids with at least one advisory firing today, which is what [AdaptiveEngine]
     * discounts. Computed over the whole catalog because the swap pool is.
     */
    fun advisedAgainst(
        catalog: Map<String, Exercise>,
        signals: DaySignals,
        now: Long,
    ): Set<String> = catalog.values
        .filter { reasons(it, signals, now).isNotEmpty() }
        .map { it.id }
        .toSet()
}
