package com.fitnesstrainer.droid.data

import androidx.room.Entity
import androidx.room.Index
import androidx.room.PrimaryKey

/**
 * What the Workout screen adds to the log: a note against one exercise in one session, an
 * exercise the user invented, and a pin that keeps an off-plan exercise on a session.
 *
 * Schema v2. The logs are the only copy, so this arrives as a real migration that creates three
 * tables and touches no existing row — never a destructive one.
 */

/** A note against one exercise in one session. "Left shoulder felt it on the third set." */
@Entity(
    tableName = "exercise_note",
    indices = [Index(value = ["sessionId", "exerciseId"])],
)
data class ExerciseNote(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val sessionId: Long,
    val exerciseId: String,
    val text: String,
    val stampedAt: Long,
)

/**
 * An exercise the user added that the catalog does not contain.
 *
 * Deliberately not written back into `plan.json`: the catalog is generated from the YAML and the
 * app never writes plan data. A custom exercise is a log-side fact — it exists because it was
 * performed, not because it was planned.
 */
@Entity(tableName = "custom_exercise", indices = [Index(value = ["exerciseId"], unique = true)])
data class CustomExercise(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    /** Namespaced so it can never collide with a catalog id. */
    val exerciseId: String,
    val name: String,
    /** Comma-separated muscle ids, the same wire shape `SessionLog.muscles` uses. */
    val muscles: String = "",
    val pattern: String? = null,
    val createdAt: Long,
) {
    val muscleList: List<String> get() = muscles.split(",").filter { it.isNotBlank() }

    companion object {
        const val PREFIX = "custom:"

        /** A catalog id and a custom id can never be confused. */
        fun isCustom(exerciseId: String) = exerciseId.startsWith(PREFIX)

        /**
         * The id a typed name becomes.
         *
         * One rule in one place because two callers derive it: the add-exercise sheet builds
         * the [com.fitnesstrainer.droid.plan.Exercise] it is about to log, and the DAO writes
         * the row. A second slug rule would let the two disagree and log sets against an id no
         * custom exercise has.
         */
        fun idFor(name: String): String =
            PREFIX + name.trim().lowercase().replace(Regex("[^a-z0-9]+"), "_")
    }
}

/**
 * An exercise added to a session that the plan did not schedule.
 *
 * Kept by slot title rather than by session row id so it survives the session being rebuilt —
 * the engine can rewrite a day's working sets, and a pin is a statement about *that session*,
 * not about the row that happened to exist when it was made.
 */
@Entity(
    tableName = "pinned_exercise",
    indices = [Index(value = ["slotTitle", "exerciseId"], unique = true)],
)
data class PinnedExercise(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val slotTitle: String,
    val exerciseId: String,
    val pinnedAt: Long,
)
