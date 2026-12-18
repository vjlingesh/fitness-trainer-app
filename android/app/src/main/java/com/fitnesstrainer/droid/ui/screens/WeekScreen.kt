package com.fitnesstrainer.droid.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.fitnesstrainer.droid.data.SessionLog
import com.fitnesstrainer.droid.engine.AdaptiveEngine
import com.fitnesstrainer.droid.engine.DayPlanner
import com.fitnesstrainer.droid.engine.SessionResolver
import com.fitnesstrainer.droid.engine.WeekStatus
import com.fitnesstrainer.droid.plan.Plan
import com.fitnesstrainer.droid.plan.PlanDates
import com.fitnesstrainer.droid.plan.Slot
import com.fitnesstrainer.droid.ui.components.PlanError
import com.fitnesstrainer.droid.ui.components.RowRule
import com.fitnesstrainer.droid.ui.components.RuledHeader
import com.fitnesstrainer.droid.ui.components.Screen
import com.fitnesstrainer.droid.ui.rememberLogs
import com.fitnesstrainer.droid.ui.rememberPlan
import com.fitnesstrainer.droid.ui.rememberResolvedCatalog
import com.fitnesstrainer.droid.ui.rememberToday
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.accent
import com.fitnesstrainer.droid.ui.theme.figure
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.text
import java.time.LocalDate
import java.time.format.DateTimeFormatter

/**
 * The week as the template plans it, annotated with what actually happened.
 *
 * **The grid is the template, deliberately** — for a future day the rotation's answer is a guess
 * about recovery that hasn't happened yet. What the logs add is the past: which days were done,
 * which were genuinely missed, and where a session that rolled forward actually landed.
 *
 * Each day resolves its own phase, not one phase for the week: a week straddling a phase
 * boundary otherwise shows Thursday's bookings under Monday's rules.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun WeekScreen() {
    val today = rememberToday()
    val result = rememberPlan()
    val plan = result.getOrNull()
    if (plan == null) {
        PlanError(result.exceptionOrNull() ?: IllegalStateException("plan.json missing"))
        return
    }

    var preview by remember { mutableStateOf<LocalDate?>(null) }

    val days = PlanDates.week(today)
    val todayKey = PlanDates.key(today)
    val logs = rememberLogs(days.first(), days.last())

    // One filter, shared. Two independent re-filters of the same rows by the same window is
    // exactly the shape that let the day strip drift out of sync with the per-slot markers.
    val weekLogs = logs.sessions
    val logsByDay = remember(weekLogs) { weekLogs.groupBy { it.dayKey } }
    val doneDayByTitle = remember(weekLogs) { WeekStatus.doneDayByTitle(weekLogs) }

    val template = remember(plan, days) {
        days.associate { date ->
            PlanDates.key(date) to
                plan.phase(PlanDates.key(date))?.day(PlanDates.dayKey(date))?.slots.orEmpty()
        }
    }
    val plannedDayByTitle = remember(template) { WeekStatus.plannedDayByTitle(template) }

    val phases = remember(plan, days) {
        days.mapNotNull { plan.phase(PlanDates.key(it))?.name }.distinct()
    }

    Screen(
        title = "Week",
        subtitle = "${PlanDates.key(days.first())} – ${PlanDates.key(days.last())}",
    ) {
        // Only said when it is true. A week inside one phase does not need telling.
        if (phases.size > 1) {
            item {
                Text(
                    "This week straddles ${phases.joinToString(" and ")}",
                    style = text(TextRole.Detail),
                    color = MaterialTheme.inkFaint,
                )
            }
        }

        item {
            DayStrip(
                days = days,
                todayKey = todayKey,
                template = template,
                logsByDay = logsByDay,
                doneDayByTitle = doneDayByTitle,
            )
        }

        item { WeeklyStatus(plan, today) }

        days.forEach { date ->
            val dayKey = PlanDates.key(date)
            val slots = template[dayKey].orEmpty()
            val dayLogs = logsByDay[dayKey].orEmpty()
            val isToday = dayKey == todayKey

            item {
                Column(
                    Modifier
                        .fillMaxWidth()
                        .clickable { preview = date },
                    verticalArrangement = Arrangement.spacedBy(Space.sm),
                ) {
                    RuledHeader(
                        title = PlanDates.dayName(date),
                        // Tap the day for its movements and timing — Workout only ever shows
                        // today, so this is the one way to see Thursday before Thursday.
                        trailing = if (isToday) "TODAY" else "VIEW",
                    )

                    if (slots.isEmpty() && dayLogs.isEmpty()) {
                        Text("—", style = text(TextRole.Detail), color = MaterialTheme.inkFaint)
                    }

                    slots.forEach { slot ->
                        val log = dayLogs.firstOrNull { it.title == slot.title }
                        // Where this session was actually done, when that is not here.
                        val doneOn = doneDayByTitle[slot.title]?.takeIf { it != dayKey }
                        PlannedRow(slot, log, dayKey, todayKey, doneOn, isToday)
                    }

                    // Rows the template never named on this day: a rolled session, a swap
                    // replacement, something off plan. Listed so work that happened is visible.
                    WeekStatus.extras(slots.map { it.title }.toSet(), dayLogs).forEach { extra ->
                        ExtraRow(extra, plannedDayByTitle[extra.title])
                    }
                }
            }
        }
    }

    preview?.let { date ->
        val sheetState = rememberModalBottomSheetState()
        ModalBottomSheet(
            onDismissRequest = { preview = null },
            sheetState = sheetState,
            containerColor = MaterialTheme.colorScheme.background,
        ) {
            DayPreviewSheet(date, plan, template[PlanDates.key(date)].orEmpty())
        }
    }
}

/**
 * What a day actually contains, before it arrives.
 *
 * Workout resolves today and only today, so this is the one place to see a future day's
 * movements and how the session sits against the meals and supplements. The Kotlin twin of
 * `DayPreviewSheet` in `ios/FitnessTrainer/Views/WeekView.swift`, trimmed: no last-weight
 * column (that is Workout's job) and no "log this session" jump.
 */
@Composable
private fun DayPreviewSheet(date: LocalDate, plan: Plan, slots: List<Slot>) {
    val byId = rememberResolvedCatalog(plan)
    val meals = remember(plan, date) {
        plan.nutrition.week[PlanDates.dayKey(date)] ?: plan.nutrition.templates
    }
    val events = remember(plan, date, slots) {
        DayPlanner.plan(
            date = date,
            wake = null,
            shape = plan.dayShape,
            slots = slots,
            meals = meals,
            // No tick history and no rotation for a future day: quotas are ignored and the
            // weekday template answers "is this a training day". Same call iOS's
            // `DayPreviewSheet` makes.
            supplements = plan.supplementsDue(date),
            monthly = plan.monthly,
            recovery = plan.recovery,
        )
    }
    val movements = slots.sumOf { it.exerciseIds.size }

    Column(
        Modifier
            .fillMaxWidth()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = Space.xl)
            .padding(bottom = Space.xxl),
        verticalArrangement = Arrangement.spacedBy(Space.lg),
    ) {
        Text(
            PlanDates.dayName(date),
            style = text(TextRole.Title, FontWeight.Bold),
            color = MaterialTheme.colorScheme.onBackground,
        )
        Text(
            if (movements == 0) {
                "Rest and recovery"
            } else {
                "$movements movement${if (movements == 1) "" else "s"}"
            },
            style = text(TextRole.Detail),
            color = MaterialTheme.inkFaint,
        )

        Column {
            RuledHeader(title = "The day")
            events
                .filter { it.kind != DayPlanner.PlannedEvent.Kind.WAKE }
                .forEach { event ->
                    Row(
                        Modifier.fillMaxWidth().padding(vertical = 3.dp),
                        horizontalArrangement = Arrangement.spacedBy(Space.md),
                        verticalAlignment = Alignment.Top,
                    ) {
                        Text(
                            CLOCK.format(event.time),
                            style = figure(
                                TextRole.Caption,
                                if (event.pinned) FontWeight.SemiBold else FontWeight.Normal,
                            ),
                            color = if (event.pinned) {
                                MaterialTheme.colorScheme.onSurface
                            } else {
                                MaterialTheme.inkFaint
                            },
                            maxLines = 1,
                            softWrap = false,
                            modifier = Modifier.width(52.dp),
                        )
                        Text(
                            event.title,
                            style = text(TextRole.Detail),
                            color = if (event.kind == DayPlanner.PlannedEvent.Kind.SESSION) {
                                MaterialTheme.colorScheme.onSurface
                            } else {
                                MaterialTheme.inkFaint
                            },
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
        }

        slots.forEach { slot ->
            val exercises = slot.exerciseIds.mapNotNull { byId[it] }
            val at = slot.time ?: events.firstOrNull {
                it.kind == DayPlanner.PlannedEvent.Kind.SESSION && slot.title in it.refs
            }?.let { "~${CLOCK.format(it.time)}" }
            Column(verticalArrangement = Arrangement.spacedBy(Space.sm)) {
                RuledHeader(
                    title = if (slot.optional) "${slot.title} (optional)" else slot.title,
                    trailing = at,
                )
                if (exercises.isEmpty() && slot.detail.isNotBlank()) {
                    Text(slot.detail, style = text(TextRole.Detail), color = MaterialTheme.inkFaint)
                }
                exercises.forEachIndexed { index, exercise ->
                    if (index > 0) RowRule(inset = 0.dp)
                    Column(Modifier.padding(vertical = Space.xs)) {
                        Text(
                            exercise.name,
                            style = text(TextRole.RowTitle, FontWeight.Medium),
                            color = MaterialTheme.colorScheme.onSurface,
                        )
                        if (exercise.muscles.isNotEmpty()) {
                            Text(
                                exercise.muscles.joinToString(", ") { it.replace('_', ' ') },
                                style = text(TextRole.Caption),
                                color = MaterialTheme.inkFaint,
                            )
                        }
                    }
                }
            }
        }
    }
}

private val CLOCK: DateTimeFormatter = DateTimeFormatter.ofPattern("HH:mm")

/** Seven dots: done, missed, or neither. The week at a glance before any reading. */
@Composable
private fun DayStrip(
    days: List<LocalDate>,
    todayKey: String,
    template: Map<String, List<Slot>>,
    logsByDay: Map<String, List<SessionLog>>,
    doneDayByTitle: Map<String, String>,
) {
    Row(
        Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        days.forEach { date ->
            val dayKey = PlanDates.key(date)
            val slots = template[dayKey].orEmpty()
            val dayLogs = logsByDay[dayKey].orEmpty()
            val training = slots.filter { it.creditsExposure }
            val done = WeekStatus.isDayDone(dayLogs)
            val missed = WeekStatus.isDayMissed(
                trainingSlots = training,
                logs = dayLogs,
                dayKey = dayKey,
                todayKey = todayKey,
                // Titles finished on some other day this week.
                doneElsewhere = doneDayByTitle.filterValues { it != dayKey }.keys,
            )

            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(Space.xs),
            ) {
                Text(
                    PlanDates.dayKey(date).take(1),
                    style = text(
                        TextRole.Micro,
                        if (dayKey == todayKey) FontWeight.Bold else FontWeight.Normal,
                    ),
                    color = if (dayKey == todayKey) {
                        MaterialTheme.colorScheme.onSurface
                    } else {
                        MaterialTheme.inkFaint
                    },
                )
                Box(
                    Modifier
                        .size(if (training.isEmpty()) 6.dp else 10.dp)
                        .clip(CircleShape)
                        .background(
                            when {
                                done -> MaterialTheme.colorScheme.primary
                                // Oxide means deficit, and a missed exposure is exactly that.
                                missed -> MaterialTheme.accent
                                else -> MaterialTheme.colorScheme.surfaceVariant
                            },
                        ),
                )
            }
        }
    }
}

@Composable
private fun PlannedRow(
    slot: Slot,
    log: SessionLog?,
    dayKey: String,
    todayKey: String,
    doneOn: String?,
    isToday: Boolean,
) {
    val missed = WeekStatus.isMissed(slot, log, dayKey, todayKey, doneOn)
    Row(
        Modifier.fillMaxWidth().padding(vertical = 2.dp),
        horizontalArrangement = Arrangement.spacedBy(Space.sm),
        verticalAlignment = Alignment.Top,
    ) {
        Box(
            Modifier
                .padding(top = 7.dp)
                .size(7.dp)
                .clip(CircleShape)
                .background(
                    when {
                        log?.done == true -> MaterialTheme.colorScheme.primary
                        missed -> MaterialTheme.accent
                        else -> MaterialTheme.colorScheme.outline
                    },
                ),
        )
        Column(Modifier.weight(1f)) {
            Text(
                if (slot.optional) "Optional: ${slot.title}" else slot.title,
                style = text(
                    TextRole.RowTitle,
                    if (isToday) FontWeight.SemiBold else FontWeight.Normal,
                ),
                color = MaterialTheme.colorScheme.onSurface,
            )
            // A session that rolled forward says where it went, rather than reading as missed.
            doneOn?.let {
                Text(
                    "done ${shortDay(it)}",
                    style = text(TextRole.Caption),
                    color = MaterialTheme.colorScheme.primary,
                )
            }
        }
        slot.time?.let {
            Text(it, style = figure(TextRole.Micro), color = MaterialTheme.inkFaint)
        }
    }
}

@Composable
private fun ExtraRow(log: SessionLog, plannedDay: String?) {
    Row(
        Modifier.fillMaxWidth().padding(vertical = 2.dp),
        horizontalArrangement = Arrangement.spacedBy(Space.sm),
        verticalAlignment = Alignment.Top,
    ) {
        Box(
            Modifier
                .padding(top = 7.dp)
                .size(7.dp)
                .clip(CircleShape)
                .background(
                    if (log.done) {
                        MaterialTheme.colorScheme.primary
                    } else {
                        MaterialTheme.colorScheme.outline
                    },
                ),
        )
        Column(Modifier.weight(1f)) {
            Text(
                log.title,
                style = text(TextRole.RowTitle),
                color = MaterialTheme.colorScheme.onSurface,
            )
            Text(
                plannedDay?.let { "rolled from ${shortDay(it)}" } ?: "off plan",
                style = text(TextRole.Caption),
                color = MaterialTheme.inkFaint,
            )
        }
    }
}

/** How far behind the week is, against the phase's own weekly targets. */
@Composable
private fun WeeklyStatus(
    plan: com.fitnesstrainer.droid.plan.Plan,
    today: LocalDate,
) {
    val phase = plan.phase(PlanDates.key(today))
    val logs = rememberLogs(PlanDates.startOfWeek(today), today)
    val deficits = remember(phase, logs, today) {
        phase?.let {
            AdaptiveEngine.deficits(
                today,
                it,
                SessionResolver.history(logs.sessions, PlanDates.startOfWeek(today)),
            )
        }.orEmpty()
    }

    val behind = deficits.size
    Text(
        when {
            phase == null -> "No phase covers this week"
            behind == 0 -> "Nothing owed — the week is on plan"
            else -> "$behind muscle${if (behind == 1) "" else "s"} behind: " +
                AdaptiveEngine.behindList(deficits)
        },
        style = text(TextRole.Detail),
        // Oxide means deficit, which is exactly what this is when there is one.
        color = if (behind == 0) MaterialTheme.inkFaint else MaterialTheme.accent,
        modifier = Modifier.fillMaxWidth(),
    )
}

/** "2026-08-25" -> "Tue". */
private fun shortDay(dayKey: String): String =
    runCatching { PlanDates.dayKey(PlanDates.date(dayKey)) }.getOrDefault(dayKey)
