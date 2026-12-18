package com.fitnesstrainer.droid.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.fitnesstrainer.droid.data.AppDatabase
import com.fitnesstrainer.droid.data.PainLog
import com.fitnesstrainer.droid.engine.AdaptiveEngine
import com.fitnesstrainer.droid.engine.ExerciseAdvisory
import com.fitnesstrainer.droid.engine.ExerciseProgression
import com.fitnesstrainer.droid.engine.MuscleHeat
import com.fitnesstrainer.droid.engine.SessionOptions
import com.fitnesstrainer.droid.engine.SessionResolver
import com.fitnesstrainer.droid.engine.WorkoutHistory
import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.PlanDates
import com.fitnesstrainer.droid.reminders.ReminderSync
import com.fitnesstrainer.droid.ui.ProgressionHistory
import com.fitnesstrainer.droid.ui.TimeBoxPreference
import com.fitnesstrainer.droid.ui.addCustomExercise
import com.fitnesstrainer.droid.ui.addNote
import com.fitnesstrainer.droid.ui.applyVerdict
import com.fitnesstrainer.droid.ui.components.InstrumentButton
import com.fitnesstrainer.droid.ui.components.LocationSwitch
import com.fitnesstrainer.droid.ui.components.Panel
import com.fitnesstrainer.droid.ui.components.PlanError
import com.fitnesstrainer.droid.ui.components.RowRule
import com.fitnesstrainer.droid.ui.components.RuledHeader
import com.fitnesstrainer.droid.ui.components.Screen
import com.fitnesstrainer.droid.ui.components.TimeBoxSwitch
import com.fitnesstrainer.droid.ui.correctSet
import com.fitnesstrainer.droid.ui.finish
import com.fitnesstrainer.droid.ui.logSet
import com.fitnesstrainer.droid.ui.markAlreadyDone
import com.fitnesstrainer.droid.ui.pin
import com.fitnesstrainer.droid.ui.rememberDaySignals
import com.fitnesstrainer.droid.ui.rememberLogs
import com.fitnesstrainer.droid.ui.rememberPlan
import com.fitnesstrainer.droid.ui.rememberProgressionHistory
import com.fitnesstrainer.droid.ui.rememberResolvedCatalog
import com.fitnesstrainer.droid.ui.rememberSessionRow
import com.fitnesstrainer.droid.ui.rememberSwappableCatalog
import com.fitnesstrainer.droid.ui.rememberTimeBoxMinutes
import com.fitnesstrainer.droid.ui.rememberToday
import com.fitnesstrainer.droid.ui.rememberTrainingLocation
import com.fitnesstrainer.droid.ui.rememberWorkoutLog
import com.fitnesstrainer.droid.ui.reportPain
import com.fitnesstrainer.droid.ui.swapSession
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.accent
import com.fitnesstrainer.droid.ui.theme.figure
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.text
import com.fitnesstrainer.droid.ui.workout.AddExerciseSheet
import com.fitnesstrainer.droid.ui.workout.ExerciseBlock
import com.fitnesstrainer.droid.ui.workout.PainPromptCard
import com.fitnesstrainer.droid.ui.workout.PinAffordance
import com.fitnesstrainer.droid.ui.workout.ProgressionPromptCard
import com.fitnesstrainer.droid.ui.workout.RestTimerBar
import com.fitnesstrainer.droid.ui.workout.SessionPicker
import com.fitnesstrainer.droid.ui.workout.rememberRestTimer
import kotlinx.coroutines.launch
import java.time.LocalDateTime
import java.time.ZoneId

/**
 * The gym screen. Read at arm's length, operated with a thumb: no keyboard on the common path,
 * big steppers, last session's numbers sitting right above today's so the target is obvious.
 *
 * The session it shows is the engine's answer, not the template's — on an interrupted rest day
 * those are different, and the row it writes records the *session*, not the slot.
 */
@Composable
fun WorkoutScreen() {
    val today = rememberToday()
    val result = rememberPlan()
    val plan = result.getOrNull()
    if (plan == null) {
        PlanError(result.exceptionOrNull() ?: IllegalStateException("plan.json missing"))
        return
    }

    val context = LocalContext.current
    val dao = remember { AppDatabase.get(context).logs() }
    val scope = rememberCoroutineScope()
    val timer = rememberRestTimer()

    val windowStart = minOf(
        PlanDates.startOfWeek(today),
        today.minusDays(MuscleHeat.lookbackHours(plan.body) / 24 + 1),
    )
    val logs = rememberLogs(windowStart, today)
    val now = remember(today, logs) { LocalDateTime.now() }

    val phase = plan.phase(PlanDates.key(today))
    if (phase == null) {
        Screen(title = "Workout", subtitle = "No phase covers today") {}
        return
    }

    val location = rememberTrainingLocation()
    val gymOpen = location.value.gymOpen(phase.gymOpen)

    // Two maps, and the difference matters. [catalog] keeps every key so a set logged against
    // any rung still resolves to its muscles; [swappable] drops the non-current rungs so a
    // rebuilt session can't offer two rungs of the same ladder.
    val catalog = rememberResolvedCatalog(plan)
    val swappable = rememberSwappableCatalog(plan)

    // A longer window than the screen's own: "three sessions at target" on a twice-weekly
    // movement is two to three weeks of history, and the week the screen loads would never
    // accumulate enough to advance anything.
    val history = rememberProgressionHistory(today)
    var pending by remember { mutableStateOf(emptyList<ExerciseProgression.Verdict>()) }
    // Anchors still owed a "how did that feel?" before anything is judged, and the answers so
    // far. Held locally rather than re-read: the Flow has not necessarily delivered the row
    // yet when the last answer lands, and judging on stale pain is the one thing this must
    // not do.
    var painAsks by remember { mutableStateOf(emptyList<String>()) }
    var answered by remember { mutableStateOf(emptyList<PainLog>()) }
    // "I did a different session today." Lived on Today until FT-002; recording a session is
    // this screen's job, and Today is the day's timeline.
    var pickingSession by remember { mutableStateOf(false) }
    // "I did something the plan didn't ask for."
    var addingExercise by remember { mutableStateOf(false) }

    val recovery = MuscleHeat.debtByMuscle(
        SessionResolver.loadHistory(logs.sessions, logs.sets, catalog, logs.customExercises, windowStart),
        plan.body,
        now,
    )
    // Gathered once for every row on this screen, and for the sheet it presents.
    val signals = rememberDaySignals(today, now, plan)
    val advisedAgainst = ExerciseAdvisory.advisedAgainst(
        swappable,
        signals,
        now.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
    )
    val nowMillis = now.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
    val timeBoxMinutes = rememberTimeBoxMinutes(today)
    val timeBox = TimeBoxPreference.active(
        timeBoxMinutes.value,
        TimeBoxPreference.dayKey(today),
        today,
    )
    val session = AdaptiveEngine.session(
        date = today,
        phase = phase,
        exercises = swappable,
        history = SessionResolver.history(logs.sessions, PlanDates.startOfWeek(today)),
        recovery = recovery,
        completed = SessionResolver.completedRotationTitles(today, plan, logs.sessions),
        advisedAgainst = advisedAgainst,
        timeBudget = timeBox,
        protected = plan.protectedExerciseIds,
    )

    val row = rememberSessionRow(today, session.title, session.logKind, session.logMuscles)
    val workout = rememberWorkoutLog(row?.id ?: -1L)

    val extras = remember(row, session.exercises, workout, logs.sets) {
        WorkoutHistory.extraExercises(
            slotTitle = session.title,
            sessionId = row?.id ?: -1L,
            planned = session.exercises,
            catalog = catalog,
            customExercises = workout.customExercises,
            pins = workout.pins,
            setLogs = logs.sets,
        )
    }
    val displayed = session.exercises + extras
    // Which of the displayed movements a pin can add or remove. A planned one is not something
    // pinning reaches, so it carries no control at all.
    val extraIds = remember(extras) { extras.map { it.id }.toSet() }

    // Which circuit each displayed movement opens, or null when it opens none. Computed here
    // rather than in the loop because a header belongs to the *first* movement of a circuit, and
    // that is a fact about the list, not about the movement. Anything the engine swapped in, and
    // every ad-hoc extra, simply carries no circuit and stays an ungrouped row.
    val opensCircuit =
        remember(displayed, session.slot) {
            val byExercise =
                session.slot?.circuits.orEmpty()
                    .flatMap { circuit -> circuit.exerciseIds.map { it to circuit } }
                    .toMap()
            var current: String? = null
            displayed.map { exercise ->
                val circuit = byExercise[exercise.id]
                val opens = circuit?.takeIf { it.name != current }
                current = circuit?.name
                opens
            }
        }

    Box(Modifier.fillMaxSize()) {
        Screen(
            title = session.title,
            subtitle = subtitle(displayed.size, logs.sets.count { it.sessionId == row?.id }),
        ) {
            // The strength block. It carries the kind/time-of-day header and the two ways to
            // record a session without logging sets — deliberately not the session's title,
            // its rotation note or its movements, all three of which this screen already
            // prints below.
            session.slot?.let { slot ->
                item {
                    Panel {
                        Row(
                            Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                kindLabel(slot.kind).uppercase(),
                                style = text(TextRole.Caption, FontWeight.Medium),
                                color = MaterialTheme.inkFaint,
                            )
                            slot.timeOfDay?.takeIf { it.isNotBlank() }?.let {
                                Text(
                                    it.uppercase(),
                                    style = figure(TextRole.Caption, FontWeight.SemiBold),
                                    color = MaterialTheme.inkFaint,
                                )
                            }
                        }
                        TimeBoxSwitch(
                            minutes = timeBoxMinutes.value,
                            onSelect = { timeBoxMinutes.value = it },
                        )
                        if (row?.done != true) {
                            // Work that happened and never got marked leaves the rotation a
                            // session behind reality, and every day after it offers the same
                            // thing. This says so without inventing sets that aren't
                            // remembered.
                            InstrumentButton(
                                title = "Did this already",
                                filled = false,
                                modifier = Modifier.padding(top = Space.sm),
                            ) {
                                scope.launch {
                                    // The session's own kind and muscles, never the slot's — a
                                    // rest day interrupted by real work is the case that breaks
                                    // if you use the slot's.
                                    dao.markAlreadyDone(
                                        today,
                                        session.title,
                                        session.logKind,
                                        session.logMuscles,
                                        LocalDateTime.now(),
                                    )
                                    // The session reminder is asking for work that is done.
                                    ReminderSync.requestRebuild(context)
                                }
                            }
                        }
                        InstrumentButton(
                            title = "Log another session",
                            filled = false,
                            modifier = Modifier.padding(top = Space.sm),
                        ) { pickingSession = true }
                    }
                }
            }

            // Two lines, not one, because they mean different things. The rotation's reason is
            // about deficit and earns the oxide accent; the fit note is a fact about the
            // calendar and must never wear it.
            if (session.fitNote.isNotBlank()) {
                item {
                    Text(
                        session.fitNote,
                        style = text(TextRole.Detail),
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }

            if (session.reason.isNotBlank()) {
                item {
                    Text(
                        session.reason,
                        style = text(TextRole.Detail),
                        // Oxide only when the session was rewritten to cover a deficit; a plain
                        // rotation note is not a warning.
                        color = if (session.isSwap) {
                            MaterialTheme.accent
                        } else {
                            MaterialTheme.colorScheme.onSurfaceVariant
                        },
                    )
                }
            }

            item {
                LocationSwitch(
                    selection = location.value,
                    onSelect = { location.value = it },
                    phaseGymOpen = phase.gymOpen,
                )
            }

            if (displayed.isEmpty()) {
                item {
                    Panel {
                        RuledHeader(title = "No sets to log")
                        Text(
                            session.slot?.detail?.takeIf { it.isNotBlank() }
                                ?: "Rest day. Walk, stretch, sleep.",
                            style = text(TextRole.Body),
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
            }

            drills("Warm-up", session.slot?.warmupIds, catalog, gymOpen)

            displayed.forEachIndexed { index, exercise ->
                opensCircuit[index]?.let { circuit ->
                    item(key = "circuit-${circuit.name}") {
                        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            RuledHeader(
                                title = circuit.name,
                                trailing = circuit.rounds.takeIf { it > 0 }?.let { "$it rounds" },
                            )
                            circuit.note.takeIf { it.isNotBlank() }?.let {
                                Text(
                                    it,
                                    style = text(TextRole.Detail),
                                    color = MaterialTheme.inkFaint,
                                )
                            }
                        }
                    }
                }
                item(key = exercise.id) {
                    val sets = WorkoutHistory.sets(logs.sets, row?.id ?: -1L, exercise.id)
                    ExerciseBlock(
                        index = index + 1,
                        exercise = exercise,
                        gymOpen = gymOpen,
                        sets = sets,
                        previous = WorkoutHistory.previousSets(
                            logs.sets,
                            exercise.id,
                            PlanDates.key(today),
                        ),
                        // The PR for the way it is being loaded today. A band set and a
                        // weighted set of the same movement are two histories, not one.
                        personalRecord = WorkoutHistory.personalRecord(
                            logs.sets,
                            exercise.id,
                            exercise.loadType(gymOpen),
                        ),
                        notes = WorkoutHistory.notes(workout.notes, row?.id ?: -1L, exercise.id),
                        recovery = recovery,
                        advisories = ExerciseAdvisory.reasons(exercise, signals, nowMillis),
                        onLog = { weight, reps, loadType, tension ->
                            val current = row ?: return@ExerciseBlock
                            scope.launch {
                                dao.logSet(current, exercise, weight, reps, logs.sets, loadType, tension)
                                timer.start()
                            }
                        },
                        onCorrect = { set, weight, reps ->
                            scope.launch { dao.correctSet(set, weight, reps) }
                        },
                        onNote = { text ->
                            val current = row ?: return@ExerciseBlock
                            scope.launch { dao.addNote(current, exercise.id, text) }
                        },
                        pin = if (exercise.id in extraIds) {
                            val pinned = workout.pins.any {
                                it.slotTitle == session.title && it.exerciseId == exercise.id
                            }
                            PinAffordance(pinned, session.title) {
                                scope.launch {
                                    if (pinned) {
                                        dao.unpin(session.title, exercise.id)
                                    } else {
                                        dao.pin(session.title, exercise.id)
                                    }
                                }
                            }
                        } else {
                            null
                        },
                    )
                }
            }

            // Also the entry point on an empty or rest day, so an unplanned session can still be
            // logged — which is most of what this is for.
            item {
                InstrumentButton(title = "Add exercise", filled = false) { addingExercise = true }
            }

            drills("Cool-down", session.slot?.cooldownIds, catalog, gymOpen)

            if (displayed.isNotEmpty()) {
                item {
                    if (row?.done == true) {
                        Text(
                            "Session logged",
                            style = text(TextRole.Body, FontWeight.SemiBold),
                            color = MaterialTheme.colorScheme.primary,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    } else {
                        InstrumentButton(title = "Finish session") {
                            val current = row ?: return@InstrumentButton
                            scope.launch {
                                dao.finish(current)
                                ReminderSync.requestRebuild(context)
                                // Ask before judging. A session short of its rep target might
                                // be a bad day or might be the shoulder, and those two want
                                // opposite answers.
                                painAsks = ExerciseProgression.needsPainCheck(
                                    sessionId = current.id,
                                    exercisesById = plan.exercisesById,
                                    patternsById = plan.progressionPatternsById,
                                    sets = history.sets,
                                )
                                if (painAsks.isEmpty()) {
                                    pending = judge(current.id, plan, history, answered)
                                }
                            }
                        }
                    }
                }
            }

            items(painAsks, key = { it }) { anchorId ->
                val anchor = plan.exercisesById[anchorId] ?: return@items
                PainPromptCard(exercise = anchor) { severity ->
                    scope.launch {
                        val logged = anchor.ladder.getOrNull(
                            ExerciseProgression.currentRung(
                                anchor,
                                history.states.firstOrNull { it.exerciseId == anchorId },
                            ),
                        ) ?: anchorId
                        dao.reportPain(logged, severity)
                        answered = answered + PainLog(
                            exerciseId = logged,
                            at = System.currentTimeMillis(),
                            severity = severity,
                        )
                        painAsks = painAsks - anchorId
                        if (painAsks.isEmpty()) {
                            pending = judge(row?.id ?: -1L, plan, history, answered)
                        }
                    }
                }
            }

            items(pending, key = { it.exerciseId }) { verdict ->
                val anchor = plan.exercisesById[verdict.exerciseId] ?: return@items
                val state = history.states.firstOrNull { it.exerciseId == anchor.id }
                val current = ExerciseProgression.currentRung(anchor, state)
                ProgressionPromptCard(
                    exercise = anchor,
                    nextRung = anchor.ladder
                        .getOrNull(ExerciseProgression.rungAfter(anchor, current, verdict))
                        ?.let { plan.exercisesById[it] },
                    verdict = verdict,
                    onAccept = {
                        scope.launch {
                            dao.applyVerdict(anchor, current, verdict)
                            pending = pending.filterNot { it.exerciseId == verdict.exerciseId }
                        }
                    },
                    onDismiss = {
                        pending = pending.filterNot { it.exerciseId == verdict.exerciseId }
                    },
                )
            }

            // Room for the timer bar so the last control is never under it.
            if (timer.isRunning) item { Box(Modifier.padding(top = 56.dp)) {} }
        }

        if (timer.isRunning) {
            RestTimerBar(timer, Modifier.align(Alignment.BottomCenter))
        }
    }

    // "I did something the plan didn't ask for." The first set is logged on the way out of the
    // sheet, so there is no chosen-but-empty state for a backgrounded app to lose.
    if (addingExercise) {
        ModalBottomSheet(
            onDismissRequest = { addingExercise = false },
            sheetState = rememberModalBottomSheetState(),
            containerColor = MaterialTheme.colorScheme.background,
        ) {
            AddExerciseSheet(
                slotTitle = session.title,
                // The swappable map rather than the resolved one: it serves the rung the user is on
                // under the anchor's key, so a ladder offers one entry instead of three.
                // `plannable` is not filtered here or anywhere on this path.
                catalog = swappable.values,
                bodyGroups = plan.body.groups,
                groups = plan.groups,
                gymOpen = gymOpen,
                signals = signals,
                nowMillis = nowMillis,
                onLog = { draft ->
                    val current = row ?: return@AddExerciseSheet
                    scope.launch {
                        // The custom row first: the set is logged against the id it gives, and
                        // a set pointing at a custom exercise that does not exist yet would
                        // resolve to no muscles and heat nothing.
                        if (draft.custom) {
                            dao.addCustomExercise(
                                draft.exercise.name,
                                draft.exercise.muscles,
                                draft.exercise.pattern,
                            )
                        }
                        dao.logSet(
                            current,
                            draft.exercise,
                            draft.weightKg,
                            draft.reps,
                            logs.sets,
                            draft.loadType,
                            draft.tension,
                        )
                        if (draft.pin) dao.pin(session.title, draft.exercise.id)
                        addingExercise = false
                        timer.start()
                    }
                },
            )
        }
    }

    // "I did a different session today." The one code path that writes `wasSwapped`.
    if (pickingSession) {
        val sheetState = rememberModalBottomSheetState()
        val plannedTitle = session.title
        ModalBottomSheet(
            onDismissRequest = { pickingSession = false },
            sheetState = sheetState,
            containerColor = MaterialTheme.colorScheme.background,
        ) {
            SessionPicker(
                options = SessionOptions.forPhase(phase, catalog, excluding = plannedTitle),
                exercises = catalog,
                plannedTitle = plannedTitle,
                onPick = { chosen ->
                    scope.launch {
                        dao.swapSession(today, plannedTitle, chosen, catalog, LocalDateTime.now())
                        pickingSession = false
                    }
                },
            )
        }
    }
}

private fun kindLabel(kind: String): String = when (kind) {
    "strength" -> "Strength"
    "class" -> "Class"
    "cardio" -> "Cardio"
    "mobility" -> "Mobility"
    else -> "Today"
}

private fun subtitle(movements: Int, sets: Int): String =
    "$movements movement${if (movements == 1) "" else "s"} · " +
        "$sets set${if (sets == 1) "" else "s"} logged"

/**
 * Warm-up and cool-down: a read-only list of drills, deliberately without steppers.
 *
 * Nothing here is logged. Warm-up sets aren't training volume, and giving them a set row would
 * put them in the same history the progression targets are read from.
 */
private fun androidx.compose.foundation.lazy.LazyListScope.drills(
    title: String,
    ids: List<String>?,
    catalog: Map<String, Exercise>,
    gymOpen: Boolean,
) {
    val resolved = ids.orEmpty().mapNotNull { catalog[it] }
    if (resolved.isEmpty()) return
    item {
        Column(verticalArrangement = Arrangement.spacedBy(Space.sm)) {
            RuledHeader(title = title, trailing = "${resolved.size}")
            Panel {
                resolved.forEachIndexed { index, exercise ->
                    if (index > 0) RowRule(inset = 0.dp)
                    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(
                            exercise.name,
                            style = text(TextRole.RowTitle, FontWeight.Medium),
                            color = MaterialTheme.colorScheme.onSurface,
                        )
                        exercise.instructions(gymOpen)?.let {
                            Text(it, style = text(TextRole.Detail), color = MaterialTheme.inkFaint)
                        }
                    }
                }
            }
        }
    }
}

/**
 * The session's verdicts, judged on the history plus whatever the user just answered.
 *
 * [justAnswered] is passed in rather than re-read because the pain rows were written moments
 * ago and the Flow has not necessarily delivered them yet. Judging on stale pain is the one
 * mistake this flow exists to prevent.
 */
private fun judge(
    sessionId: Long,
    plan: com.fitnesstrainer.droid.plan.Plan,
    history: ProgressionHistory,
    justAnswered: List<PainLog>,
): List<ExerciseProgression.Verdict> = ExerciseProgression.verdicts(
    sessionId = sessionId,
    exercisesById = plan.exercisesById,
    patternsById = plan.progressionPatternsById,
    states = history.states,
    sets = history.sets,
    pain = history.pain + justAnswered,
)
