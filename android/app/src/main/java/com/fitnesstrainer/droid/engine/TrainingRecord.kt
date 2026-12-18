package com.fitnesstrainer.droid.engine

import java.time.LocalDateTime

/**
 * One completed session, flattened to what the engine actually reasons about.
 *
 * [intensity] is read by recovery debt alone — a weekly exposure is counted per session and
 * must never be weighted — so it defaults to a full dose and a caller that only cares about
 * exposures can ignore it.
 */
data class TrainingRecord(
    val at: LocalDateTime,
    val muscles: List<String>,
    val intensity: Double = 1.0,
) {
    companion object {
        /**
         * Recovery cost by session kind. An hour of yin warms the hips without leaving them
         * needing three days, so mobility banks a fraction of the debt loaded work does.
         *
         * Deliberately not the same distinction as `SessionLog.countsAsTraining` or
         * `countsAsLoad`: those are yes/no questions about a session, this is how hard it hit.
         */
        fun intensity(kind: String): Double = when (kind) {
            "mobility", "cardio" -> 0.35
            else -> 1.0
        }
    }
}
