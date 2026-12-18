package com.fitnesstrainer.droid.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.fitnesstrainer.droid.data.AppDatabase
import com.fitnesstrainer.droid.data.ExerciseProgressState
import com.fitnesstrainer.droid.data.PainLog
import com.fitnesstrainer.droid.data.SetLog
import com.fitnesstrainer.droid.engine.LadderResolution
import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.Plan
import com.fitnesstrainer.droid.plan.PlanDates
import java.time.LocalDate
import java.time.ZoneId

/**
 * The catalog as it currently stands for them, with each laddered exercise serving the rung
 * the user is actually on.
 *
 * One helper rather than the same three lines in four screens: every screen that reads
 * `plan.exercisesById` needs the resolved map, and a screen that forgets shows the catalog's
 * default rung while the rest of the app shows the real one.
 *
 * **Every key survives**, so a set logged against any rung still resolves to its muscles.
 * Screens that hand the map to `AdaptiveEngine` want [rememberSwappableCatalog] as well.
 */
@Composable
fun rememberResolvedCatalog(plan: Plan): Map<String, Exercise> {
    val states by rememberProgressStates()
    return remember(plan, states) { LadderResolution.resolve(plan.exercisesById, states) }
}

/**
 * The narrower map `AdaptiveEngine` may build a session from — non-current rungs dropped, so
 * a rebuilt session can't offer two rungs of the same ladder.
 */
@Composable
fun rememberSwappableCatalog(plan: Plan): Map<String, Exercise> {
    val states by rememberProgressStates()
    return remember(plan, states) { LadderResolution.swappable(plan.exercisesById, states) }
}

@Composable
private fun rememberProgressStates() = run {
    val context = LocalContext.current
    val dao = remember { AppDatabase.get(context).logs() }
    remember { dao.progressStates() }.collectAsStateWithLifecycle(emptyList())
}

/**
 * How far back a progression decision looks.
 *
 * Deliberately much longer than the window the screens already load, which is a week or so —
 * "three sessions at target" on a movement trained twice a week is two to three weeks of
 * history, and a shorter window would simply never accumulate enough to advance anything.
 * Eight weeks is generous; [ExerciseProgressState.since] is what actually bounds it once a
 * rung has changed.
 */
private const val PROGRESSION_LOOKBACK_DAYS = 56L

/** The rows a progression verdict is computed from. */
data class ProgressionHistory(
    val states: List<ExerciseProgressState> = emptyList(),
    val sets: List<SetLog> = emptyList(),
    val pain: List<PainLog> = emptyList(),
)

@Composable
fun rememberProgressionHistory(today: LocalDate): ProgressionHistory {
    val context = LocalContext.current
    val dao = remember { AppDatabase.get(context).logs() }
    val from = remember(today) { today.minusDays(PROGRESSION_LOOKBACK_DAYS) }
    val since = remember(from) {
        from.atStartOfDay(ZoneId.systemDefault()).toInstant().toEpochMilli()
    }

    val states by rememberProgressStates()
    val sets by remember(from, today) { dao.setsBetween(PlanDates.key(from), PlanDates.key(today)) }
        .collectAsStateWithLifecycle(emptyList())
    val pain by remember(since) { dao.painSince(since) }
        .collectAsStateWithLifecycle(emptyList())

    return ProgressionHistory(states, sets, pain)
}
