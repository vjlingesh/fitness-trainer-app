package com.fitnesstrainer.droid.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.fitnesstrainer.droid.data.AppDatabase
import com.fitnesstrainer.droid.data.CustomExercise
import com.fitnesstrainer.droid.data.SessionLog
import com.fitnesstrainer.droid.data.SetLog
import com.fitnesstrainer.droid.plan.PlanDates
import java.time.LocalDate

/** The session and set rows over a date window, as the rotation needs them. */
data class LogWindow(
    val sessions: List<SessionLog> = emptyList(),
    val sets: List<SetLog> = emptyList(),
    /**
     * Hand-typed movements, which the heat path has to merge into the catalog before a set
     * logged against one resolves to any muscle at all.
     *
     * Whole-table rather than windowed, like the DAO's own query: the row is the definition of
     * the movement, and it is older than the sets that reference it by construction.
     */
    val customExercises: List<CustomExercise> = emptyList(),
)

/**
 * Rows between two days, collected so the screen recomposes when the log changes. Passed into
 * the engine as plain lists — nothing under `engine/` ever touches Room.
 */
@Composable
fun rememberLogs(from: LocalDate, to: LocalDate): LogWindow {
    val context = LocalContext.current
    val dao = remember { AppDatabase.get(context).logs() }
    val fromKey = PlanDates.key(from)
    val toKey = PlanDates.key(to)
    val sessions by remember(fromKey, toKey) { dao.sessionsBetween(fromKey, toKey) }
        .collectAsStateWithLifecycle(emptyList())
    val sets by remember(fromKey, toKey) { dao.setsBetween(fromKey, toKey) }
        .collectAsStateWithLifecycle(emptyList())
    val custom by remember { dao.customExercises() }.collectAsStateWithLifecycle(emptyList())
    return LogWindow(sessions, sets, custom)
}

/**
 * Every scale reading, as [com.fitnesstrainer.droid.plan.ScaleReading] — the plain shape
 * `Plan.targets` reads, so `EnergyTarget`'s lean-mass scaling never has to touch Room itself.
 */
@Composable
fun rememberScaleReadings(): List<com.fitnesstrainer.droid.plan.ScaleReading> {
    val context = LocalContext.current
    val dao = remember { AppDatabase.get(context).logs() }
    val readings by remember { dao.scaleReadings() }.collectAsStateWithLifecycle(emptyList())
    val zone = java.time.ZoneId.systemDefault()
    // From `dayKey`, never from `stampedAt`: the day a reading belongs to is a fact set once at
    // entry, and re-deriving it from an instant moves a reading across a timezone change or a
    // DST boundary. Same rule `BodyCompScreen.dexaReading` states and follows.
    return readings.map {
        com.fitnesstrainer.droid.plan.ScaleReading(
            date = PlanDates.date(it.dayKey).atStartOfDay(zone).toInstant(),
            weightLb = it.weightLb,
            bodyFatPct = it.bodyFatPct,
        )
    }
}
