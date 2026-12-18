package com.fitnesstrainer.droid.data

import androidx.room.Entity
import androidx.room.Index
import androidx.room.PrimaryKey

/**
 * What the phone owns. Nothing here is generated from the catalog, and nothing here is ever
 * written back to the repo except through an explicit export.
 *
 * Every row is filed under [dayKey] — an ISO date string, the day the row belongs to —
 * while [stampedAt] is the epoch millisecond it actually happened. The two can differ when a
 * day is backfilled, and the timeline shows a done row at when it happened.
 */
@Entity(
    tableName = "session_log",
    indices = [Index(value = ["dayKey", "title"], unique = true)],
)
data class SessionLog(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val dayKey: String,
    /** The session's own kind, not the slot's — an interrupted rest day logs real work. */
    val kind: String,
    val title: String,
    /** Comma-separated muscle ids. Empty for a session whose sets carry the muscles. */
    val muscles: String = "",
    val done: Boolean = false,
    val stampedAt: Long,
    val note: String? = null,
    /**
     * This slot was deliberately replaced rather than skipped.
     *
     * The distinction belongs to the Week grid rather than to the engine: a swapped slot keeps
     * `done = false` on its own row, and without this it is indistinguishable from a day that
     * was simply missed — the grid saying the plan failed when it did exactly what it is
     * designed to do.
     */
    val wasSwapped: Boolean = false,
) {
    val muscleList: List<String> get() = muscles.split(",").filter { it.isNotBlank() }

    /** Feeds the weekly deficit. A mobility class trains nothing. */
    val countsAsTraining: Boolean get() = kind == "strength" || kind == "class"

    /** Feeds the body map. A yin class heats hips without crediting a dose. */
    val countsAsLoad: Boolean get() = done && muscles.isNotBlank()
}

@Entity(
    tableName = "set_log",
    indices = [Index(value = ["dayKey"]), Index(value = ["sessionId"])],
)
data class SetLog(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val sessionId: Long,
    val dayKey: String,
    val exerciseId: String,
    val setIndex: Int,
    val reps: Int,
    val weightKg: Double?,
    val stampedAt: Long,
    /**
     * What this set was measured in: `weight` | `band` | `bodyweight`.
     *
     * Recorded per set rather than looked up from the catalog, because the same exercise is a
     * dumbbell in the gym and a band at home. A set that does not say which it was is a set
     * that cannot be compared to anything — and the catalog can change under a stored row,
     * where the row itself cannot.
     *
     * Defaults to `weight`, which is what every row written before this column existed was.
     */
    val loadType: String = "weight",
    /**
     * Which band, when [loadType] is `band`: X_LIGHT … X_HEAVY. Null otherwise.
     *
     * Ordinal, not numeric, and **not comparable across band types** — a medium loop band and
     * a medium flat band are different tensions and the catalog claims no equivalence.
     */
    val bandTension: String? = null,
)

/** Keyed by the morning a night ends on, which is why marking sleep writes tomorrow's row. */
@Entity(tableName = "sleep_log", indices = [Index(value = ["dayKey"], unique = true)])
data class SleepLog(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val dayKey: String,
    val sleptAt: Long?,
    val wakeAt: Long?,
    val quality: Int? = null,
) {
    /**
     * Last night's length, once both ends are stamped. Null until then.
     *
     * Both ends live on the same row precisely because the row is keyed by the morning: going
     * to bed on Tuesday night writes Wednesday's row, so Wednesday holds one whole night rather
     * than two halves of two different ones.
     */
    val hours: Double?
        get() {
            val slept = sleptAt ?: return null
            val woke = wakeAt ?: return null
            if (woke <= slept) return null
            return (woke - slept) / 3_600_000.0
        }
}

/** "Ate the planned thing." The common case; a photographed meal is a different record. */
@Entity(
    tableName = "meal_tick",
    indices = [Index(value = ["dayKey", "slot"], unique = true)],
)
data class MealTick(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val dayKey: String,
    val slot: String,
    val stampedAt: Long,
)

@Entity(
    tableName = "supplement_tick",
    indices = [Index(value = ["dayKey", "supplementId"], unique = true)],
)
data class SupplementTick(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val dayKey: String,
    val supplementId: String,
    val takenAt: Long,
)
