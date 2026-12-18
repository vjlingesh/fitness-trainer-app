package com.fitnesstrainer.droid.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bedtime
import androidx.compose.material.icons.filled.NightsStay
import androidx.compose.material.icons.filled.WbSunny
import androidx.compose.material3.ExperimentalMaterial3Api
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.fitnesstrainer.droid.ai.MealEstimator
import com.fitnesstrainer.droid.data.AppDatabase
import com.fitnesstrainer.droid.data.MealLog
import com.fitnesstrainer.droid.engine.CycleAdjustment
import com.fitnesstrainer.droid.engine.CycleSymptoms
import com.fitnesstrainer.droid.engine.DayPlanner
import com.fitnesstrainer.droid.engine.Intake
import com.fitnesstrainer.droid.engine.MealChoice
import com.fitnesstrainer.droid.engine.MuscleHeat
import com.fitnesstrainer.droid.engine.SessionResolver
import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.Plan
import com.fitnesstrainer.droid.plan.PlanDates
import com.fitnesstrainer.droid.reminders.ReminderSync
import com.fitnesstrainer.droid.ui.Person
import com.fitnesstrainer.droid.ui.RetimeSheet
import com.fitnesstrainer.droid.ui.RetimeTarget
import com.fitnesstrainer.droid.ui.components.InstrumentButton
import com.fitnesstrainer.droid.ui.components.MarkerRow
import com.fitnesstrainer.droid.ui.components.Panel
import com.fitnesstrainer.droid.ui.components.PlanError
import com.fitnesstrainer.droid.ui.components.RowRule
import com.fitnesstrainer.droid.ui.components.RuledHeader
import com.fitnesstrainer.droid.ui.components.Screen
import com.fitnesstrainer.droid.ui.components.TickBox
import com.fitnesstrainer.droid.ui.components.TickRow
import com.fitnesstrainer.droid.ui.components.TimelineEntry
import com.fitnesstrainer.droid.ui.impliesWake
import com.fitnesstrainer.droid.ui.isCorrectable
import com.fitnesstrainer.droid.ui.isEventDone
import com.fitnesstrainer.droid.ui.isRetimable
import com.fitnesstrainer.droid.ui.logMeal
import com.fitnesstrainer.droid.ui.markCycle
import com.fitnesstrainer.droid.ui.markSleep
import com.fitnesstrainer.droid.ui.markWake
import com.fitnesstrainer.droid.ui.meal.AlternatesSheet
import com.fitnesstrainer.droid.ui.meal.MealSheet
import com.fitnesstrainer.droid.ui.overrideIdFor
import com.fitnesstrainer.droid.ui.recordedTimeForEvent
import com.fitnesstrainer.droid.ui.rememberCycle
import com.fitnesstrainer.droid.ui.rememberDayLog
import com.fitnesstrainer.droid.ui.rememberLogs
import com.fitnesstrainer.droid.ui.rememberMealLogs
import com.fitnesstrainer.droid.ui.rememberPlan
import com.fitnesstrainer.droid.ui.rememberResolvedCatalog
import com.fitnesstrainer.droid.ui.rememberScaleReadings
import com.fitnesstrainer.droid.ui.rememberToday
import com.fitnesstrainer.droid.ui.rememberTrainingLocation
import com.fitnesstrainer.droid.ui.rememberWeekSupplementTicks
import com.fitnesstrainer.droid.ui.retime
import com.fitnesstrainer.droid.ui.retimeMealLog
import com.fitnesstrainer.droid.ui.retimeMealTick
import com.fitnesstrainer.droid.ui.retimeSession
import com.fitnesstrainer.droid.ui.retimeSupplementTick
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.accent
import com.fitnesstrainer.droid.ui.theme.figure
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.text
import com.fitnesstrainer.droid.ui.tickMeal
import com.fitnesstrainer.droid.ui.tickRoutine
import com.fitnesstrainer.droid.ui.tickSupplement
import kotlinx.coroutines.launch
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter

/**
 * The day as it actually stands — a timeline rather than a list of slots.
 *
 * Nothing movable has a clock time. Meals, supplements, the floating session and the wind-down
 * are placed as offsets from the logged wake stamp, falling back to `day.yaml`'s default until
 * the morning is tapped. A slot with a `time:` is a booked class and never moves.
 *
 * A done row shows at **when it happened**, not where the plan put it.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TodayScreen() {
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

    val phase = plan.phase(PlanDates.key(today))
    val windowStart = minOf(
        PlanDates.startOfWeek(today),
        today.minusDays(MuscleHeat.lookbackHours(plan.body) / 24 + 1),
    )
    val logs = rememberLogs(windowStart, today)
    val day = rememberDayLog(today)
    val mealLogs = rememberMealLogs(today)
    val cycle = rememberCycle(today)
    val symptoms = CycleSymptoms.of(cycle?.symptoms)
    val adjustment = CycleAdjustment.forSymptoms(symptoms)
    var loggingSlot by remember { mutableStateOf<String?>(null) }
    var pickingSlot by remember { mutableStateOf<String?>(null) }
    var retiming by remember { mutableStateOf<RetimeTarget?>(null) }
    val now = remember(today, logs, day) { LocalDateTime.now() }

    val location = rememberTrainingLocation()
    val phaseGymOpen = phase?.gymOpen ?: false
    val gymOpen = location.value.gymOpen(phaseGymOpen)
    val byId = rememberResolvedCatalog(plan)

    // The rotation's answer, which is what the day's session actually is.
    val slots =
        SessionResolver.effectiveSlots(today, now, plan, logs.sessions, logs.sets, byId, logs.customExercises)
    val pick =
        SessionResolver.recommendation(today, now, plan, logs.sessions, logs.sets, byId, logs.customExercises)
    val restingReason = phase?.let {
        com.fitnesstrainer.droid.engine.Rotation.restingReason(
            it,
            SessionResolver.completedRotationTitles(today, plan, logs.sessions),
        )
    }.orEmpty()

    val scaleReadings = rememberScaleReadings()
    // The rotation's actual answer for today, not the weekday template — a rolled session's
    // kind counts toward the energy estimate the same way it counts toward the timeline.
    val sessionKindsToday = remember(slots) { slots.filter { it.creditsExposure }.map { it.kind } }
    val targets = remember(plan, phase, scaleReadings, sessionKindsToday, today) {
        plan.targets(
            readings = scaleReadings,
            sessionKinds = sessionKindsToday,
            phase = phase,
            today = today,
        )
    }
    // Names the source of the computed macro figures, so a wrong assumption (the RMR report's
    // non-exercise factor is an unverified "Sedentary" dropdown answer, not a measurement)
    // stays visible rather than rendering anonymously. Null with no measured RMR, since the
    // fallback path is the plan's own standing target, not a computed one.
    val rmr = plan.metrics.rmr
    val energyCaption = if (rmr != null) {
        val dayLabel = sessionKindsToday.firstOrNull()?.let { "$it day" } ?: "rest day"
        // "Measured" only when it was: an RMR whose method is `lab_estimate` is an estimate, and
        // its lean figure must not read as silently precise.
        val source = if (rmr.method == "indirect_calorimetry") "measured RMR" else "estimated RMR"
        "from $source · $dayLabel"
    } else {
        null
    }

    val meals = remember(plan, today) {
        plan.nutrition.week[PlanDates.dayKey(today)] ?: plan.nutrition.templates
    }
    // What is actually due today, not the whole stack: standby items never, the pre- and
    // post-workout doses only when there is a session for them to hang off, and a `per_week`
    // item only on the days its quota still owes one. `isTrainingDay` comes off the rotation's
    // answer rather than the weekday template, because a session rolled onto a light day is
    // what those doses follow.
    val tickDays = rememberWeekSupplementTicks(today)
    val isTrainingDay = slots.any { it.creditsExposure }
    val supplements = remember(plan, today, tickDays, isTrainingDay) {
        plan.supplementsDue(today, tickDays, training = isTrainingDay)
    }
    // The whole catalog, for id -> row lookups. A row still has to render its name after the
    // list it came from was filtered.
    val supplementsById = remember(plan) { plan.supplements.associateBy { it.id } }

    val planned = remember(today, day, slots, meals, supplements) {
        DayPlanner.plan(
            date = today,
            wake = day.wakeAt,
            shape = plan.dayShape,
            slots = slots,
            meals = meals,
            supplements = supplements,
            takenAt = day.takenAt,
            overrides = day.overrideTimes,
            monthly = plan.monthly,
            recovery = plan.recovery,
        )
    }

    // A done row belongs at when it happened. Supplements are excluded inside `settling` —
    // the planner already spaced them against their settled neighbours.
    val timeline = remember(planned, day, logs) {
        DayPlanner.settling(planned) { event ->
            when (event.kind) {
                DayPlanner.PlannedEvent.Kind.MEAL ->
                    day.mealTicks.firstOrNull { it.slot in event.refs }?.let { millis(it.stampedAt) }
                DayPlanner.PlannedEvent.Kind.SESSION ->
                    logs.sessions.firstOrNull {
                        it.done && it.title in event.refs && it.dayKey == PlanDates.key(today)
                    }?.let { millis(it.stampedAt) }
                // A ticked routine settles at the moment it was ticked, like a meal. Its log
                // row is keyed by title rather than by the exercise ids in `refs`.
                DayPlanner.PlannedEvent.Kind.ROUTINE ->
                    logs.sessions.firstOrNull {
                        it.done && it.title == event.title && it.dayKey == PlanDates.key(today)
                    }?.let { millis(it.stampedAt) }
                else -> null
            }
        }
    }

    Screen(
        // The greeting is the title and the date drops to the subtitle: the day name was never
        // the thing worth reading first, and this screen is the one the user opens on waking.
        title = Person.greeting(now),
        subtitle = listOfNotNull(
            PlanDates.dayName(today).replaceFirstChar { it.uppercase() },
            phase?.name,
            PlanDates.key(today),
        ).joinToString(" · "),
    ) {
        // Sleep, not the gym/home switch. That switch belongs to Workout, which is the screen
        // whose content actually changes with it; a second copy here was a duplicate control
        // sitting where iOS puts the thing that anchors the whole day.
        item {
            val wake = day.wakeAt
            val slept = day.sleptAt
            Column(verticalArrangement = Arrangement.spacedBy(Space.md)) {
                RuledHeader(
                    title = "Sleep",
                    trailing = day.sleepHours?.let { String.format("%.1f h", it) },
                )
                Text(
                    if (wake != null) {
                        "Awake since ${clock(wake)} — the day is timed from there."
                    } else {
                        "Tap when you're up, ${Person.NAME}, and everything below re-times " +
                            "around it."
                    },
                    style = text(TextRole.Detail),
                    color = MaterialTheme.inkFaint,
                )
                Row(horizontalArrangement = Arrangement.spacedBy(Space.md)) {
                    InstrumentButton(
                        title = if (wake == null) "I'm awake" else "Awake ${clock(wake)}",
                        filled = wake == null,
                        modifier = Modifier.weight(1f),
                    ) {
                        scope.launch {
                            dao.markWake(today, LocalDateTime.now())
                            // The morning nudge exists to ask for this stamp. Leaving it armed
                            // after the tap is the app asking a question it just got answered.
                            ReminderSync.requestRebuild(context)
                        }
                    }
                    InstrumentButton(
                        title = if (slept == null) "Going to sleep" else "Slept ${clock(slept)}",
                        filled = false,
                        modifier = Modifier.weight(1f),
                    ) {
                        scope.launch {
                            dao.markSleep(today, LocalDateTime.now())
                            ReminderSync.requestRebuild(context)
                        }
                    }
                }
            }
        }

        // Under sleep because both answer "how is today starting", and this is the one that can
        // change what the session should be.
        item {
            CycleRow(cycle, symptoms, adjustment) { newSymptoms, isStart ->
                scope.launch {
                    dao.markCycle(today, newSymptoms, isStart, LocalDateTime.now())
                    // Symptoms feed CycleAdjustment, which can change what the day's session
                    // is — and the session reminder names it.
                    ReminderSync.requestRebuild(context)
                }
            }
        }

        val note = when {
            pick?.isRolled == true -> pick.reason
            pick == null && restingReason.isNotBlank() -> restingReason
            else -> ""
        }
        if (note.isNotBlank()) {
            item {
                Text(
                    note,
                    style = text(TextRole.Detail),
                    // Oxide means heat or deficit — which is exactly what a rolled session is.
                    color = MaterialTheme.accent,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }

        // The day against its targets. Protein and energy are the two figures worth reading at
        // arm's length; carbs, fat and the tracked micronutrients are quiet rows beneath.
        item {
            val intake = Intake.food(meals, day.mealTicks, mealLogs)
            val eaten = intake.nutrients
            val adhoc = mealLogs.filter { it.isAdhoc }

            Column(verticalArrangement = Arrangement.spacedBy(Space.md)) {
                RuledHeader(title = "Food", trailing = "${intake.tickedCount + adhoc.size} logged")

                Row(horizontalArrangement = Arrangement.spacedBy(Space.lg)) {
                    Figure(eaten.macros.protein, targets.proteinG, "g protein")
                    Figure(eaten.kcal, targets.kcal, "kcal")
                }
                energyCaption?.let {
                    Text(it, style = text(TextRole.Caption), color = MaterialTheme.inkFaint)
                }

                Column {
                    NutrientRow("Carbs", eaten.macros.carbs, targets.carbsG, "g")
                    RowRule(inset = 0.dp)
                    NutrientRow("Fat", eaten.macros.fat, targets.fatG, "g")
                    // Micronutrients sit under the same heading but are never folded into the
                    // macro figures above — the plan tracks them for a medical reason, not as
                    // part of the energy budget.
                    plan.nutrition.micronutrients.filter { it.target != null }.forEach { micro ->
                        RowRule(inset = 0.dp)
                        NutrientRow(
                            micro.label,
                            eaten.micros[micro.id] ?: 0,
                            micro.target!!.toInt(),
                            micro.unit,
                        )
                    }
                }

                // Extras are listed rather than folded into the planned rows: a 400 kcal
                // surprise should read as one.
                if (adhoc.isNotEmpty()) {
                    Column {
                        RuledHeader(title = "Extra")
                        adhoc.forEachIndexed { index, row ->
                            if (index > 0) RowRule(inset = 0.dp)
                            Row(
                                Modifier.fillMaxWidth().padding(vertical = Space.sm),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Text(
                                    row.name.ifBlank { row.described.orEmpty().take(40) },
                                    style = text(TextRole.Callout),
                                    color = MaterialTheme.colorScheme.onSurface,
                                    maxLines = 1,
                                    modifier = Modifier.weight(1f),
                                )
                                Text(
                                    "${row.kcal} kcal",
                                    style = figure(TextRole.Caption),
                                    color = MaterialTheme.inkFaint,
                                )
                            }
                        }
                    }
                }

                InstrumentButton(title = "I'm eating now", filled = false) {
                    loggingSlot = MealLog.ADHOC
                }
            }
        }

        items(timeline.size) { index ->
            val event = timeline[index]
            TimelineRow(
                event = event,
                day = day,
                byId = byId,
                supplements = supplementsById,
                gymOpen = gymOpen,
                onTapTime = if (event.isRetimable()) {
                    {
                        val k = PlanDates.key(today)
                        retiming = RetimeTarget(
                            id = event.id,
                            title = event.title,
                            at = recordedTimeForEvent(
                                event,
                                k,
                                day.mealTicks,
                                mealLogs,
                                day.supplementTicks,
                                logs.sessions,
                            ) ?: event.time,
                            pinned = event.pinned,
                            done = isEventDone(
                                event,
                                k,
                                day.mealTicks,
                                mealLogs,
                                day.supplementTicks,
                                logs.sessions,
                            ),
                            overrideId = overrideIdFor(event),
                        )
                    }
                } else {
                    null
                },
                onWake = {
                    scope.launch {
                        dao.markWake(today, LocalDateTime.now())
                        ReminderSync.requestRebuild(context)
                    }
                },
                onTickSupplement = { id, on ->
                    scope.launch {
                        val at = LocalDateTime.now()
                        dao.tickSupplement(today, id, at, on)
                        // Ticking something wake-anchored before the cutoff implies the morning.
                        if (on && impliesWake(at, plan.isWakeAnchored(event.id), day.wakeAt)) {
                            dao.markWake(today, at)
                        }
                        // A tick changes the shape of the rest of the day: doses spaced against
                        // this one move, and a weekly quota may now be met. Armed requests are
                        // still rewritable, so rewrite them rather than leave banners that
                        // contradict the screen.
                        ReminderSync.requestRebuild(context)
                    }
                },
                mealLogged = { slot -> mealLogs.any { it.slot == slot } },
                onLogMeal = { slot -> loggingSlot = slot },
                onPickAlternate = { slot -> pickingSlot = slot },
                routineDone = logs.sessions.any {
                    it.done && it.title == event.title && it.dayKey == PlanDates.key(today)
                },
                onTickRoutine = { on ->
                    scope.launch {
                        val at = LocalDateTime.now()
                        dao.tickRoutine(today, event.title, event.muscles, at, on)
                        // Same rule as a supplement or a meal: a wake-anchored tick before the
                        // cutoff says the morning started, even if the stamp was never tapped.
                        if (on && impliesWake(at, plan.isWakeAnchored(event.id), day.wakeAt)) {
                            dao.markWake(today, at)
                        }
                        ReminderSync.requestRebuild(context)
                    }
                },
                sessionDone = logs.sessions.any {
                    it.done && it.title in event.refs && it.dayKey == PlanDates.key(today)
                },
                onTickMeal = { slot, on ->
                    scope.launch {
                        val at = LocalDateTime.now()
                        dao.tickMeal(today, slot, at, on)
                        if (on && impliesWake(at, plan.isWakeAnchored(event.id), day.wakeAt)) {
                            dao.markWake(today, at)
                        }
                        ReminderSync.requestRebuild(context)
                    }
                },
            )
        }

        if (timeline.size <= 1) {
            item {
                Text(
                    "Nothing planned.",
                    style = text(TextRole.Body),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }

    // Something else for this slot, from the catalog. No network, no key, no allowance — every
    // number here was written down, which is the whole reason this isn't the estimator.
    pickingSlot?.let { slot ->
        val sheetState = rememberModalBottomSheetState()
        val intake = Intake.food(meals, day.mealTicks, mealLogs)
        val remaining = intake.nutrients.remaining(
            of = com.fitnesstrainer.droid.plan.Nutrients.flat(
                targets.kcal,
                targets.proteinG,
                targets.carbsG,
                targets.fatG,
                0,
            ),
        )
        val plannedMeal = meals.firstOrNull { it.slot == slot }
        ModalBottomSheet(
            onDismissRequest = { pickingSlot = null },
            sheetState = sheetState,
            containerColor = MaterialTheme.colorScheme.background,
        ) {
            AlternatesSheet(
                slot = slot,
                planned = plannedMeal,
                options = MealChoice.forSlot(plan.nutrition.alternates, slot, plannedMeal, remaining),
                onPick = { chosen ->
                    scope.launch {
                        // Logged as the meal for that slot, so it replaces the planned one in
                        // the day's totals rather than adding to it. Its macros are the
                        // catalog's, not an estimate — nothing was guessed.
                        dao.logMeal(
                            today,
                            slot,
                            chosen.name,
                            com.fitnesstrainer.droid.ai.MealEstimate(
                                kcal = chosen.kcal,
                                proteinG = chosen.nutrients.macros.protein,
                                carbsG = chosen.nutrients.macros.carbs,
                                fatG = chosen.nutrients.macros.fat,
                                calciumMg = chosen.nutrients.micros[
                                    com.fitnesstrainer.droid.plan.Nutrients.CALCIUM,
                                ] ?: 0,
                                described = chosen.items.joinToString(", "),
                            ),
                        )
                        pickingSlot = null
                    }
                },
            )
        }
    }

    loggingSlot?.let { slot ->
        val sheetState = rememberModalBottomSheetState()
        val intake = Intake.food(meals, day.mealTicks, mealLogs)
        ModalBottomSheet(
            onDismissRequest = { loggingSlot = null },
            sheetState = sheetState,
            containerColor = MaterialTheme.colorScheme.background,
        ) {
            MealSheet(
                slot = slot,
                plannedMeal = meals.firstOrNull { it.slot == slot }?.name.orEmpty(),
                context = MealEstimator.Context(
                    targets = com.fitnesstrainer.droid.plan.Nutrients.flat(
                        targets.kcal,
                        targets.proteinG,
                        targets.carbsG,
                        targets.fatG,
                        plan.nutrition.micronutrients
                            .firstOrNull { it.id == com.fitnesstrainer.droid.plan.Nutrients.CALCIUM }
                            ?.target?.toInt() ?: 0,
                    ),
                    slot = slot,
                    eatenSoFar = intake.nutrients,
                    // Their own corrected meals are the best guide to their portions.
                    priorMeals = mealLogs.mapNotNull { it.described }.takeLast(3),
                ),
                onSave = { name, edited, original ->
                    scope.launch {
                        dao.logMeal(today, slot, name, edited, original)
                        loggingSlot = null
                    }
                },
            )
        }
    }

    // Tap a row's time to edit it: a past time corrects when it happened, a future time moves
    // today's plan. `RetimeSheet` decides which from the target; this only routes the writes.
    retiming?.let { target ->
        val sheetState = rememberModalBottomSheetState()
        ModalBottomSheet(
            onDismissRequest = { retiming = null },
            sheetState = sheetState,
            containerColor = MaterialTheme.colorScheme.background,
        ) {
            RetimeSheet(
                target = target,
                now = LocalDateTime.now(),
                onCorrect = { pickedTime ->
                    val ok = correctEventTime(
                        event = timeline.firstOrNull { it.id == target.id },
                        picked = pickedTime,
                        todayKey = PlanDates.key(today),
                        day = day,
                        mealLogs = mealLogs,
                        sessions = logs.sessions,
                        now = LocalDateTime.now(),
                        dao = dao,
                        scope = scope,
                        context = context,
                    )
                    if (ok) retiming = null
                    ok
                },
                onMove = { eventId, at ->
                    scope.launch {
                        dao.retime(today, eventId, at)
                        // The override is exactly the time the reminder was armed for.
                        ReminderSync.requestRebuild(context)
                    }
                    retiming = null
                },
                onRestore = { eventId ->
                    scope.launch {
                        dao.retime(today, eventId, null)
                        ReminderSync.requestRebuild(context)
                    }
                    retiming = null
                },
            )
        }
    }
}

/**
 * Correct when an event actually happened, dispatching to the tick or log [isEventDone] found
 * true. Returns false and writes nothing when the pick is refused — the future/other-day
 * guard in [isCorrectable]. Coroutines are launched for the writes; the boolean is the
 * validity check the sheet needs synchronously, exactly as the iOS `correctTime` does.
 */
private fun correctEventTime(
    event: DayPlanner.PlannedEvent?,
    picked: LocalDateTime,
    todayKey: String,
    day: com.fitnesstrainer.droid.ui.DayLog,
    mealLogs: List<com.fitnesstrainer.droid.data.MealLog>,
    sessions: List<com.fitnesstrainer.droid.data.SessionLog>,
    now: LocalDateTime,
    dao: com.fitnesstrainer.droid.data.LogDao,
    scope: kotlinx.coroutines.CoroutineScope,
    // Only to re-arm after the correction lands. Taken rather than reached for, the same as
    // `dao` and `scope` — this function is not a composable and has no LocalContext.
    context: android.content.Context,
): Boolean {
    event ?: return false
    return when (event.kind) {
        DayPlanner.PlannedEvent.Kind.SUPPLEMENT -> {
            val rows = day.supplementTicks
                .filter { it.supplementId in event.refs && it.dayKey == todayKey }
            if (rows.isEmpty()) return false
            // Check every row before writing any — mutating one inside the predicate deciding
            // the others would make the result depend on iteration order.
            if (rows.any { !isCorrectable(picked, millis(it.takenAt), now) }) return false
            scope.launch {
                rows.forEach { dao.retimeSupplementTick(it, picked) }
                // A corrected time is what the planner spaces the rest of the day against.
                ReminderSync.requestRebuild(context)
            }
            true
        }

        DayPlanner.PlannedEvent.Kind.MEAL -> {
            val slot = event.refs.firstOrNull() ?: return false
            val log = mealLogs.firstOrNull { it.slot == slot && it.dayKey == todayKey }
            if (log != null) {
                if (!isCorrectable(picked, millis(log.stampedAt), now)) return false
                scope.launch {
                    dao.retimeMealLog(log, picked)
                    ReminderSync.requestRebuild(context)
                }
                return true
            }
            val tick = day.mealTicks.firstOrNull { it.slot == slot && it.dayKey == todayKey }
                ?: return false
            if (!isCorrectable(picked, millis(tick.stampedAt), now)) return false
            scope.launch {
                dao.retimeMealTick(tick, picked)
                ReminderSync.requestRebuild(context)
            }
            true
        }

        DayPlanner.PlannedEvent.Kind.SESSION, DayPlanner.PlannedEvent.Kind.ROUTINE -> {
            val title = if (event.kind == DayPlanner.PlannedEvent.Kind.SESSION) {
                event.refs.firstOrNull() ?: event.title
            } else {
                event.title
            }
            val log = sessions.firstOrNull { it.done && it.title == title && it.dayKey == todayKey }
                ?: return false
            if (!isCorrectable(picked, millis(log.stampedAt), now)) return false
            scope.launch {
                dao.retimeSession(log, picked)
                ReminderSync.requestRebuild(context)
            }
            true
        }

        else -> false
    }
}

@Composable
private fun TimelineRow(
    event: DayPlanner.PlannedEvent,
    day: com.fitnesstrainer.droid.ui.DayLog,
    byId: Map<String, Exercise>,
    supplements: Map<String, com.fitnesstrainer.droid.plan.Supplement>,
    gymOpen: Boolean,
    onTapTime: (() -> Unit)? = null,
    mealLogged: (String) -> Boolean,
    sessionDone: Boolean = false,
    routineDone: Boolean = false,
    onTickRoutine: ((Boolean) -> Unit)? = null,
    onLogMeal: (String) -> Unit,
    onPickAlternate: ((String) -> Unit)? = null,
    onWake: () -> Unit,
    onTickSupplement: (String, Boolean) -> Unit,
    onTickMeal: (String, Boolean) -> Unit,
) {
    TimelineEntry(
        time = clock(event.time),
        pinned = event.pinned,
        moved = event.moved,
        onTapTime = onTapTime,
    ) {
        when (event.kind) {
            DayPlanner.PlannedEvent.Kind.WAKE -> {
                val stamped = day.wakeAt != null
                MarkerRow(
                    title = if (stamped) "Awake" else "Tap when you're up",
                    icon = Icons.Filled.WbSunny,
                    detail = if (stamped) null else "Everything today is placed from this",
                    modifier = Modifier.clickable(enabled = !stamped, onClick = onWake),
                )
            }

            DayPlanner.PlannedEvent.Kind.WINDDOWN -> MarkerRow(
                title = event.title,
                icon = Icons.Filled.NightsStay,
                detail = event.detail.takeIf { it.isNotBlank() },
            )

            DayPlanner.PlannedEvent.Kind.SLEEP -> MarkerRow(
                title = event.title,
                icon = Icons.Filled.Bedtime,
                detail = event.detail.takeIf { it.isNotBlank() },
            )

            DayPlanner.PlannedEvent.Kind.SUPPLEMENT -> {
                // One row per dose rather than per group: they are ticked individually, and a
                // group row would make a half-taken stack unrepresentable. The name and dose
                // come from the catalog rather than from the event, whose title is the whole
                // group joined together.
                Column {
                    event.refs.forEachIndexed { index, id ->
                        val supplement = supplements[id]
                        val on = day.isSupplementTicked(id)
                        TickRow(
                            isOn = on,
                            title = supplement?.name ?: id.replace('_', ' '),
                            detail = supplement?.dose?.takeIf { it.isNotBlank() },
                            // The group's note belongs once, on the first row, not repeated
                            // against every dose in it.
                            // Two lines rather than one, because only the first is a deficit:
                            // a dose missed is owed, a leave time is a fact about the day.
                            note = event.owedLabel().takeIf { index == 0 },
                            fitNote = event.clockLabel().takeIf { index == 0 },
                            onClick = { onTickSupplement(id, !on) },
                        )
                    }
                }
            }

            DayPlanner.PlannedEvent.Kind.MEAL -> {
                val slot = event.refs.firstOrNull().orEmpty()
                val logged = mealLogged(slot)
                // A logged slot reads as done whatever its tick says: the log is the stronger
                // statement, and Intake already counts it over the tick.
                val on = logged || day.isMealTicked(slot)
                Column {
                    TickRow(
                        isOn = on,
                        title = event.title,
                        detail = if (logged) "logged — tap Log to edit" else event.detail,
                        note = event.owedLabel(),
                        fitNote = event.clockLabel(),
                        onClick = { if (!logged) onTickMeal(slot, !on) },
                    )
                    Row(
                        Modifier.padding(start = 34.dp, bottom = Space.sm),
                        horizontalArrangement = Arrangement.spacedBy(Space.lg),
                    ) {
                        // Two different questions, so two affordances rather than one menu.
                        // "Don't fancy it" wants the curated list and no network; "ate
                        // something else" wants the estimator. Collapsing them would put a
                        // choice in front of the user before they have made the one they came for.
                        if (!logged && onPickAlternate != null) {
                            Text(
                                "Don't fancy it?",
                                style = text(TextRole.Caption, FontWeight.Medium),
                                color = MaterialTheme.colorScheme.primary,
                                modifier = Modifier.clickable { onPickAlternate(slot) },
                            )
                        }
                        Text(
                            if (logged) "Edit what you ate" else "Ate something else? Log it",
                            style = text(TextRole.Caption, FontWeight.Medium),
                            color = MaterialTheme.colorScheme.primary,
                            modifier = Modifier.clickable { onLogMeal(slot) },
                        )
                    }
                }
            }

            DayPlanner.PlannedEvent.Kind.SESSION -> Panel(Modifier.padding(vertical = Space.xs)) {
                Text(
                    event.title,
                    style = text(TextRole.Title, FontWeight.SemiBold),
                    color = MaterialTheme.colorScheme.onSurface,
                )
                if (event.detail.isNotBlank()) {
                    val resolved = event.detail.split(',').mapNotNull { byId[it.trim()] }
                    if (resolved.isEmpty()) {
                        Text(
                            event.detail,
                            style = text(TextRole.Detail),
                            color = MaterialTheme.inkFaint,
                        )
                    } else {
                        // The movements by name, not just a count — the row read as empty
                        // otherwise. Workout is still where sets get logged; this is the
                        // "what am I in for" line.
                        Text(
                            resolved.joinToString("  ·  ") { it.name },
                            style = text(TextRole.Detail),
                            color = MaterialTheme.inkFaint,
                            maxLines = 4,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Text(
                            "${resolved.size} movements · open Workout to log",
                            style = text(TextRole.Caption),
                            color = MaterialTheme.inkFaint,
                            modifier = Modifier.padding(top = 2.dp),
                        )
                    }
                }
                // "Did this already" and "Log another session" used to sit here. They are on
                // Workout now (FT-002) — this row says what the day holds and when; recording
                // a session is the other screen's job.
                if (sessionDone) {
                    Text(
                        "Done",
                        style = text(TextRole.Detail, FontWeight.SemiBold),
                        color = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.padding(top = Space.sm),
                    )
                }
            }

            // Tickable, and the tick is the whole record: it happened or it didn't. No sets, no
            // duration — this is ten minutes of mobility, and anything more would be
            // bookkeeping. Done rows grey out, and tapping again un-ticks, because these get
            // tapped in passing and a mis-tap is ordinary rather than exceptional.
            DayPlanner.PlannedEvent.Kind.ROUTINE -> Row(
                Modifier
                    .fillMaxWidth()
                    .clickable(enabled = onTickRoutine != null) { onTickRoutine?.invoke(!routineDone) }
                    .padding(vertical = Space.md),
                verticalAlignment = Alignment.Top,
            ) {
                if (onTickRoutine != null) {
                    TickBox(isOn = routineDone, modifier = Modifier.padding(end = Space.md, top = 2.dp))
                }
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        if (event.optional) "Optional: ${event.title}" else event.title,
                        style = text(TextRole.RowTitle, FontWeight.Medium),
                        color = if (routineDone) {
                            MaterialTheme.inkFaint
                        } else {
                            MaterialTheme.colorScheme.onSurface
                        },
                    )
                    // The drills by name. Today answers *when*; Workout answers *how*, which is
                    // why this is a count and a list of names rather than instructions.
                    val drills = event.refs.mapNotNull { byId[it] }
                    if (drills.isNotEmpty()) {
                        // Capped: the mobility block names a dozen drills and unbounded it
                        // pushed the rest of the day off the screen. Workout has the full list.
                        Text(
                            drills.joinToString(" · ") { it.name },
                            style = text(TextRole.Detail),
                            color = MaterialTheme.inkFaint,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                    } else if (event.detail.isNotBlank()) {
                        Text(event.detail, style = text(TextRole.Detail), color = MaterialTheme.inkFaint)
                    }
                    event.clockLabel()?.let {
                        Text(
                            it,
                            style = text(TextRole.Caption),
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                    event.owedLabel()?.let {
                        Text(it, style = text(TextRole.Caption), color = MaterialTheme.accent)
                    }
                }
            }
        }
    }
}

private val CLOCK: DateTimeFormatter = DateTimeFormatter.ofPattern("HH:mm")

private fun clock(at: LocalDateTime): String = at.format(CLOCK)

/**
 * What to say about a row that is not going to happen where it sits. Two functions rather than
 * one, because the two readings are coloured differently and a single `label()` forced them to
 * share: `deferred` is a deficit and earns the oxide, `packed` is a logistics instruction read
 * off the calendar with nothing owed and nothing hot. `Session.fitNote` was split out from
 * `Session.reason` for exactly this, and `packedReason` is a fit note by another name.
 *
 * Null when there is nothing to say, so a caller can pass it straight through — the common
 * case is an ordinary row on an ordinary morning.
 */
private fun DayPlanner.PlannedEvent.owedLabel(): String? =
    deferredReason.takeIf { deferred && it.isNotBlank() }

/** A fact about the calendar. Renders quiet, for the same reason `Session.fitNote` does. */
private fun DayPlanner.PlannedEvent.clockLabel(): String? =
    Person.nudge(packedReason).takeIf { packed && packedReason.isNotBlank() }

private fun millis(epoch: Long): LocalDateTime =
    java.time.Instant.ofEpochMilli(epoch)
        .atZone(java.time.ZoneId.systemDefault())
        .toLocalDateTime()

/** Whether an event's time is measured from the wake stamp. */
private fun Plan.isWakeAnchored(eventId: String): Boolean =
    dayShape.events.firstOrNull { it.id == eventId }?.anchor == "wake"

/**
 * A number worth reading at arm's length: what was eaten, against the target.
 *
 * The target is stated rather than turned into a percentage — 118 of 130 g protein says what
 * to do about it, "91%" does not.
 */
@Composable
private fun Figure(value: Int, target: Int, unit: String) {
    Column {
        Row(verticalAlignment = Alignment.Bottom) {
            Text(
                "$value",
                style = figure(TextRole.Title, FontWeight.Bold),
                color = MaterialTheme.colorScheme.onBackground,
            )
            if (target > 0) {
                Text(
                    " / $target",
                    style = figure(TextRole.Detail),
                    color = MaterialTheme.inkFaint,
                    modifier = Modifier.padding(bottom = 3.dp),
                )
            }
        }
        Text(unit, style = text(TextRole.Caption), color = MaterialTheme.inkFaint)
    }
}

@Composable
private fun NutrientRow(label: String, value: Int, target: Int, unit: String) {
    Row(
        Modifier.fillMaxWidth().padding(vertical = Space.sm),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            label,
            style = text(TextRole.Body),
            color = MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.weight(1f),
        )
        Text(
            if (target > 0) "$value / $target $unit" else "$value $unit",
            style = figure(TextRole.Caption),
            color = MaterialTheme.inkFaint,
        )
    }
}

/**
 * The period-day marker.
 *
 * One quiet line until tapped, because most days are not period days and the row has to cost
 * nothing to skip past. Opened, it asks the only question that changes anything: how it
 * actually feels. The date is recorded too — `monthly.yaml` has been asking them to log day one
 * and nothing in the app could hold the answer — but the date is not what adjusts training.
 *
 * That split is the evidence, not a preference. Cycle phase does not appreciably change
 * strength or long-term adaptation; reported symptoms and readiness do. Keying an easier week
 * off a date would take work away on days the user felt fine.
 */
@Composable
private fun CycleRow(
    cycle: com.fitnesstrainer.droid.data.CycleLog?,
    symptoms: CycleSymptoms,
    adjustment: CycleAdjustment.Adjustment?,
    onMark: (CycleSymptoms, Boolean) -> Unit,
) {
    var open by remember(cycle?.id) { mutableStateOf(false) }
    val marked = cycle != null

    Column(Modifier.fillMaxWidth()) {
        Row(
            Modifier
                .fillMaxWidth()
                .clickable { open = !open }
                .padding(vertical = Space.sm),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                when {
                    !marked -> "Period day?"
                    cycle.isPeriodStart -> "Day one · ${symptoms.name.lowercase()}"
                    else -> "Period day · ${symptoms.name.lowercase()}"
                },
                style = text(TextRole.Detail, if (marked) FontWeight.SemiBold else FontWeight.Normal),
                // Oxide means heat or deficit, never chrome — so a marked day uses `primary`.
                color = if (marked) MaterialTheme.colorScheme.primary else MaterialTheme.inkFaint,
                modifier = Modifier.weight(1f),
            )
            Text(if (open) "−" else "+", style = text(TextRole.Detail), color = MaterialTheme.inkFaint)
        }

        if (open) {
            Column(
                Modifier.padding(bottom = Space.sm),
                verticalArrangement = Arrangement.spacedBy(Space.sm),
            ) {
                Text(
                    "How does it actually feel? That is what changes the session — not the date.",
                    style = text(TextRole.Caption),
                    color = MaterialTheme.inkFaint,
                )
                Row(horizontalArrangement = Arrangement.spacedBy(Space.sm)) {
                    CycleSymptoms.entries.forEach { option ->
                        val selected = option == symptoms
                        Text(
                            option.name.lowercase().replaceFirstChar { it.uppercase() },
                            style = text(
                                TextRole.Caption,
                                if (selected) FontWeight.Bold else FontWeight.Normal,
                            ),
                            color = if (selected) {
                                MaterialTheme.colorScheme.onSurface
                            } else {
                                MaterialTheme.inkFaint
                            },
                            modifier = Modifier
                                .clickable { onMark(option, cycle?.isPeriodStart ?: false) }
                                .padding(vertical = Space.xs, horizontal = Space.sm),
                        )
                    }
                }
                Row(
                    Modifier
                        .fillMaxWidth()
                        .clickable { onMark(symptoms, !(cycle?.isPeriodStart ?: false)) }
                        .padding(vertical = Space.xs),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    TickBox(
                        isOn = cycle?.isPeriodStart == true,
                        modifier = Modifier.padding(end = Space.md),
                    )
                    Text(
                        "First day of this cycle",
                        style = text(TextRole.Detail),
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                }
            }
        }

        // Shown whether or not the picker is open: once a day is marked heavy, what the day
        // becomes is the point of having marked it.
        adjustment?.let {
            Column(Modifier.padding(bottom = Space.sm)) {
                Text(
                    it.headline,
                    style = text(TextRole.RowTitle, FontWeight.SemiBold),
                    color = MaterialTheme.colorScheme.onSurface,
                )
                Text(it.reason, style = text(TextRole.Detail), color = MaterialTheme.inkFaint)
            }
        }
    }
}
