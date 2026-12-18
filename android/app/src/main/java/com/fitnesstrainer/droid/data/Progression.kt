package com.fitnesstrainer.droid.data

import androidx.room.Entity
import androidx.room.Index
import androidx.room.PrimaryKey

/**
 * The rung an exercise currently sits at on its own ladder.
 *
 * Keyed by [exerciseId] rather than an autoincrement id: one exercise has one current state,
 * upserted in place. An exercise that has never had a ladder decision made about it has **no
 * row at all** and stays at its catalog default, which is the index of its own id inside its
 * own `ladder`. That default is deliberate — a ladder puts the exercise the catalog schedules
 * in the middle where the tissue warrants it, so "no row" must not collapse to "rung 0".
 *
 * See `docs/superpowers/specs/2026-08-30-per-exercise-adaptive-progression-design.md`.
 */
@Entity(tableName = "exercise_progress_state")
data class ExerciseProgressState(
    @PrimaryKey val exerciseId: String,
    val rung: Int,
    /** [ACTIVE] or [HELD]. */
    val status: String = ACTIVE,
    /** Why this is held, when it is. Null while [status] is [ACTIVE]. */
    val heldReason: String? = null,
    val since: Long,
) {
    companion object {
        const val ACTIVE = "active"
        const val HELD = "held"
    }
}

/**
 * One pain report against one exercise.
 *
 * Written by the post-session prompt, which only appears when something already looked wrong
 * — a set logged under its rung's target, or an explicit tap. Silence is not recorded as
 * "none": an absent row means nothing was asked, which is a different fact from "the user was
 * asked and said it was fine", and the engine must not read the first as the second.
 *
 * Epoch milliseconds, same convention as `SessionLog.stampedAt`, so every timestamped row in
 * this database decodes the same way.
 */
@Entity(
    tableName = "pain_log",
    indices = [Index(value = ["exerciseId", "at"])],
)
data class PainLog(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val exerciseId: String,
    val at: Long,
    /** [NONE], [MILD] or [SHARP] — compared against a pattern's `advanceMaxPain`. */
    val severity: String,
) {
    companion object {
        const val NONE = "none"
        const val MILD = "mild"
        const val SHARP = "sharp"

        /** Least to most severe. Index order is the comparison; the strings are the storage. */
        val SEVERITY_ORDER = listOf(NONE, MILD, SHARP)
    }
}
