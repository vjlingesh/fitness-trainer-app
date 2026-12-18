package com.fitnesstrainer.droid.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.fitnesstrainer.droid.data.AppDatabase
import com.fitnesstrainer.droid.data.CustomExercise
import com.fitnesstrainer.droid.data.ExerciseNote
import com.fitnesstrainer.droid.data.ExerciseProgressState
import com.fitnesstrainer.droid.data.LogDao
import com.fitnesstrainer.droid.data.PainLog
import com.fitnesstrainer.droid.data.PinnedExercise
import com.fitnesstrainer.droid.data.SessionLog
import com.fitnesstrainer.droid.data.SetLog
import com.fitnesstrainer.droid.engine.ExerciseProgression
import com.fitnesstrainer.droid.engine.WorkoutHistory
import com.fitnesstrainer.droid.plan.BandTension
import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.LoadType
import com.fitnesstrainer.droid.plan.PlanDates
import com.fitnesstrainer.droid.plan.Slot
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId

/** The rows the Workout screen reads. Collected so a logged set redraws the screen. */
data class WorkoutLog(
    val notes: List<ExerciseNote> = emptyList(),
    val customExercises: List<CustomExercise> = emptyList(),
    val pins: List<PinnedExercise> = emptyList(),
)

@Composable
fun rememberWorkoutLog(sessionId: Long): WorkoutLog {
    val context = LocalContext.current
    val dao = remember { AppDatabase.get(context).logs() }
    val notes by remember(sessionId) { dao.notes(sessionId) }.collectAsStateWithLifecycle(emptyList())
    val custom by remember { dao.customExercises() }.collectAsStateWithLifecycle(emptyList())
    val pins by remember { dao.pinnedExercises() }.collectAsStateWithLifecycle(emptyList())
    return WorkoutLog(notes, custom, pins)
}

/**
 * Today's session row, created the first time the screen opens on it.
 *
 * **Keyed by (day, title) alone**, which is the rule the whole log turns on: any two producers
 * that generate the same title share a row. Several already do — a rolled session, a swapped
 * class, an ad-hoc entry — so adding another means auditing every reader again.
 *
 * `kind` and `muscles` come from the *session*, not the slot. An interrupted rest day is real
 * strength work under a slot that declares neither; writing the slot's values produced a row
 * that was neither `countsAsTraining` nor `countsAsLoad`, so the work vanished from both the
 * deficit and the body map.
 */
@Composable
fun rememberSessionRow(
    date: LocalDate,
    title: String,
    kind: String,
    muscles: List<String>,
): SessionLog? {
    val context = LocalContext.current
    val dao = remember { AppDatabase.get(context).logs() }
    val dayKey = PlanDates.key(date)
    val state by produceState<SessionLog?>(initialValue = null, dayKey, title, kind, muscles) {
        value = dao.sessionRow(dayKey, title, kind, muscles)
    }
    return state
}

/** Create-or-fetch, so the screen always has a row to hang sets off. */
suspend fun LogDao.sessionRow(
    dayKey: String,
    title: String,
    kind: String,
    muscles: List<String>,
): SessionLog {
    session(dayKey, title)?.let { return it }
    val row = SessionLog(
        dayKey = dayKey,
        kind = kind,
        title = title,
        muscles = muscles.joinToString(","),
        done = false,
        stampedAt = System.currentTimeMillis(),
    )
    val id = put(row)
    return row.copy(id = id)
}

/**
 * Log a set.
 *
 * The set index is derived from what is already stored rather than passed in, so two taps in
 * quick succession can't both claim set 3.
 */
suspend fun LogDao.logSet(
    session: SessionLog,
    exercise: Exercise,
    weightKg: Double?,
    reps: Int,
    existing: List<SetLog>,
    loadType: LoadType = LoadType.WEIGHT,
    tension: BandTension? = null,
) {
    put(
        SetLog(
            sessionId = session.id,
            dayKey = session.dayKey,
            exerciseId = exercise.id,
            setIndex = WorkoutHistory.nextSetIndex(existing, session.id, exercise.id),
            reps = reps,
            // A band set has no kilogram and a bodyweight set has no external load at all;
            // storing a zero for either would be a number that reads as a real measurement.
            weightKg = weightKg.takeIf { loadType == LoadType.WEIGHT },
            loadType = loadType.name.lowercase(),
            bandTension = tension?.name.takeIf { loadType == LoadType.BAND },
            stampedAt = System.currentTimeMillis(),
        ),
    )
}

/** Correct a set that was keyed in wrong. Same row, same index — only the numbers change. */
suspend fun LogDao.correctSet(set: SetLog, weightKg: Double?, reps: Int) {
    put(set.copy(weightKg = weightKg, reps = reps))
}

suspend fun LogDao.addNote(session: SessionLog, exerciseId: String, text: String) {
    if (text.isBlank()) return
    put(
        ExerciseNote(
            sessionId = session.id,
            exerciseId = exerciseId,
            text = text.trim(),
            stampedAt = System.currentTimeMillis(),
        ),
    )
}

suspend fun LogDao.finish(session: SessionLog) {
    // Set rather than toggle: the button is reachable twice and finishing twice is not undoing.
    put(session.copy(done = true))
}

/**
 * Move an exercise a rung, because the user said so.
 *
 * Only ever called from the confirm card — a verdict is a proposal, and nothing here runs
 * without a tap. `since` is stamped now, which is also what bounds the next decision's
 * history: moving a rung resets the count.
 */
suspend fun LogDao.applyVerdict(
    anchor: Exercise,
    currentRung: Int,
    verdict: ExerciseProgression.Verdict,
) {
    put(
        ExerciseProgressState(
            exerciseId = anchor.id,
            rung = ExerciseProgression.rungAfter(anchor, currentRung, verdict),
            status = ExerciseProgressState.ACTIVE,
            since = System.currentTimeMillis(),
        ),
    )
}

/**
 * Record a pain report against the exercise as it was actually performed.
 *
 * Stored against the rung rather than the anchor on purpose: it is a fact about the movement
 * the user did. `ExerciseProgression.verdicts` gathers every rung of a ladder when it judges one,
 * so it still counts — and the record stays honest about which variant produced it.
 */
suspend fun LogDao.reportPain(exerciseId: String, severity: String) {
    put(PainLog(exerciseId = exerciseId, at = System.currentTimeMillis(), severity = severity))
}

suspend fun LogDao.addCustomExercise(name: String, muscles: List<String>, pattern: String?): String {
    val id = CustomExercise.idFor(name)
    put(
        CustomExercise(
            exerciseId = id,
            name = name.trim(),
            muscles = muscles.joinToString(","),
            pattern = pattern,
            createdAt = System.currentTimeMillis(),
        ),
    )
    return id
}

suspend fun LogDao.pin(slotTitle: String, exerciseId: String) {
    put(PinnedExercise(slotTitle = slotTitle, exerciseId = exerciseId, pinnedAt = System.currentTimeMillis()))
}

/**
 * Record a session that happened but never got logged, without inventing sets.
 *
 * Work that happened and was never marked leaves the rotation a session behind reality, and
 * every day after it offers the same thing. This is how you tell it.
 *
 * **No sets are written.** Half-remembered weights would poison the progression targets, which
 * read the same history — so this contributes to the weekly deficit and to the body map, and
 * contributes nothing at all to what to lift next time.
 *
 * [kind] and [muscles] must come from the *session* (`AdaptiveEngine.Session.logKind` and
 * `.logMuscles`), never from the slot. An interrupted rest day is the case: the slot is
 * `kind: rest` with no muscles while the session is real strength work, and writing the slot's
 * values produces a row that is neither `countsAsTraining` nor `countsAsLoad` — a day of real
 * work that pays down no deficit and leaves the body map cold.
 */

/**
 * Record a session that was done *instead of* the one planned.
 *
 * Two rows, and both are needed. The chosen session gets a done row so the work counts; the
 * planned one gets `wasSwapped` so the Week grid can tell a slot that was deliberately
 * replaced from one that was simply missed. Without the second, a swapped day reads as the
 * plan having failed when it did exactly what it is designed to do.
 *
 * `wasSwapped` has existed since Room v4 and nothing has ever written it — this is the first
 * code path that does, which is why the column was there and the grid still showed nothing.
 */
suspend fun LogDao.swapSession(
    date: LocalDate,
    plannedTitle: String?,
    chosen: Slot,
    exercises: Map<String, Exercise>,
    at: LocalDateTime,
) {
    val dayKey = PlanDates.key(date)
    // The planned slot keeps `done = false`; being swapped is not being finished.
    plannedTitle?.takeIf { it != chosen.title }?.let { title ->
        val planned = session(dayKey, title)
            ?: SessionLog(
                dayKey = dayKey,
                kind = "strength",
                title = title,
                muscles = "",
                done = false,
                stampedAt = at.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli(),
            )
        put(planned.copy(wasSwapped = true))
    }
    markAlreadyDone(
        date = date,
        title = chosen.title,
        kind = chosen.kind,
        muscles = chosen.trainedMuscles(exercises),
        at = at,
    )
}

suspend fun LogDao.markAlreadyDone(
    date: LocalDate,
    title: String,
    kind: String,
    muscles: List<String>,
    at: LocalDateTime,
) {
    val dayKey = PlanDates.key(date)
    val existing = session(dayKey, title)
    val row = (
        existing ?: SessionLog(
            dayKey = dayKey,
            kind = kind,
            title = title,
            muscles = muscles.joinToString(","),
            done = false,
            stampedAt = at.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli(),
        )
    )
    // Set rather than toggle: the button is reachable twice and the second tap must not undo
    // the first.
    put(row.copy(done = true))
}
