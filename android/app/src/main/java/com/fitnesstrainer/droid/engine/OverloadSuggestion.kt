package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.data.SetLog
import com.fitnesstrainer.droid.plan.BandTension
import com.fitnesstrainer.droid.plan.LoadType

/**
 * What to aim for on this exercise today, given the best set ever logged and how recovered the
 * muscles it works actually are.
 *
 * Deliberately a suggestion rather than a prescription: it reads the personal record, not a
 * programme, and every number it offers is one the user can ignore. The recovery check is the
 * point — telling someone to add weight to a muscle that is still two days into a three-day
 * window is how a progression target becomes an injury.
 */
object OverloadSuggestion {
    /** The step the ±5 stepper moves in, so a suggestion is always a number that's reachable. */
    const val STEP = 5.0

    fun suggest(pr: SetLog?, muscles: List<String>, recovery: Map<String, Double>): String {
        if (pr == null) return "No history yet — this becomes the PR."
        // The *most* rested-out of the muscles involved decides, not the average: a press is
        // limited by whichever part of it is least ready.
        val debt = muscles.mapNotNull { recovery[it] }.maxOrNull() ?: 0.0
        val weight = formatWeight(pr.weightKg)
        if (debt >= AdaptiveEngine.RESTING_THRESHOLD) {
            return "Still recovering — hold at $weight×${pr.reps}, or drop a rep."
        }
        val next = formatWeight((pr.weightKg ?: 0.0) + STEP)
        return "Recovered — try $next×${pr.reps}, or +1 rep at $weight."
    }

    /**
     * The same suggestion for a band, where there is no "+5" to offer.
     *
     * A band progresses in two ways and only one of them always exists: the next band up, and
     * more reps at this one. At X_HEAVY there is no next band — the scale runs out — so the
     * only honest advance is reps or tempo, and saying "try the next band" there would be
     * advice that cannot be followed.
     *
     * Kept separate from [suggest] rather than folded into it. The two share a shape and
     * nothing else: one arithmetic on a number, one a step along an ordinal with an end.
     */
    fun suggestBand(
        pr: SetLog?,
        muscles: List<String>,
        recovery: Map<String, Double>,
    ): String {
        if (pr == null) return "No history yet — this becomes the PR."
        val tension = BandTension.of(pr.bandTension)
            ?: return "No band recorded last time — pick one and this becomes the PR."
        val debt = muscles.mapNotNull { recovery[it] }.maxOrNull() ?: 0.0
        if (debt >= AdaptiveEngine.RESTING_THRESHOLD) {
            return "Still recovering — hold at ${tension.label.lowercase()}×${pr.reps}, or drop a rep."
        }
        val next = BandTension.entries.getOrNull(tension.ordinal + 1)
            ?: return "Recovered — ${tension.label.lowercase()} is the heaviest band, so add reps " +
                "or slow the lowering."
        return "Recovered — try ${next.label.lowercase()}×${pr.reps}, or +1 rep at " +
            "${tension.label.lowercase()}."
    }

    /**
     * Whole numbers print bare ("60"); anything a ±5 stepper can't reach keeps its fraction
     * ("32.5") rather than rounding a manually-entered plate away. A set with no weight is
     * bodyweight.
     */
    fun formatWeight(value: Double?): String {
        if (value == null || value <= 0.0) return "BW"
        return if (value % 1.0 == 0.0) value.toInt().toString() else String.format("%.1f", value)
    }

    /** One logged set, as the history lines show it. */
    fun formatSet(set: SetLog): String = when {
        LoadType.of(set.loadType) == LoadType.BAND ->
            "${BandTension.of(set.bandTension)?.short ?: "?"}×${set.reps}"
        (set.weightKg ?: 0.0) > 0 -> "${formatWeight(set.weightKg)}×${set.reps}"
        else -> "BW×${set.reps}"
    }
}
