package com.fitnesstrainer.droid.engine

/**
 * How much a period day is actually affecting them, and what the day should become.
 *
 * Deliberately **not** part of `Rotation`. That file has a Swift twin kept file-for-file, and
 * putting an Android-only rule there would fork the mirror. This is its own object, and
 * `Rotation` never learns it exists.
 */
enum class CycleSymptoms {
    NONE,
    MILD,
    MODERATE,
    HEAVY,
    ;

    companion object {
        fun of(wire: String?): CycleSymptoms =
            entries.firstOrNull { it.name == wire } ?: NONE
    }
}

/**
 * What today becomes when the user says a period day is a bad one.
 *
 * Three things this deliberately does not do, each because the evidence says so:
 *
 * 1. **It does not key off the date.** Cycle phase does not appreciably change strength or
 *    adaptation; reported symptoms and readiness do. An automatic downgrade on a date takes
 *    work away on days the user felt fine, which is both wrong and patronising.
 * 2. **It does not cross the day out.** Exercise *reduces* menstrual pain rather than
 *    aggravating it — a network meta-analysis of 29 trials found every exercise type helped by
 *    eight weeks, with relaxation work best and lowest-dropout. So a heavy day offers the
 *    gentler session as the evidence-backed choice, not as a consolation prize.
 * 3. **It never drops prehab.** Same rule as everywhere else in this plan: the rehab
 *    work is the reason the programme exists, and it is unloaded anyway.
 *
 * Skipping stays available and is never nagged about.
 */
object CycleAdjustment {
    data class Adjustment(
        /** Whether the rotation's own answer still stands. */
        val keepPlanned: Boolean,
        /** What the day becomes, in one line. */
        val headline: String,
        /** Why — stated so it reads as a choice rather than the app deciding for them. */
        val reason: String,
        /** Trim the heaviest set, keeping everything else. Prehab is never trimmed. */
        val lighten: Boolean = false,
    )

    /**
     * Null when nothing changes, which is the common case and includes every non-period day
     * and every day the user says is fine. A caller that gets null shows the day exactly as planned.
     */
    fun forSymptoms(symptoms: CycleSymptoms): Adjustment? = when (symptoms) {
        CycleSymptoms.NONE, CycleSymptoms.MILD -> null
        CycleSymptoms.MODERATE -> Adjustment(
            keepPlanned = true,
            headline = "Same session, lighter",
            reason = "Drop the top set and keep the rest. The prehab stays either way.",
            lighten = true,
        )
        CycleSymptoms.HEAVY -> Adjustment(
            keepPlanned = false,
            headline = "Mobility and a walk instead",
            reason = "Movement helps period pain rather than making it worse, and the gentle " +
                "kind helps most. Strength is still one tap away if you want it.",
        )
    }
}
