package com.fitnesstrainer.droid.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.fitnesstrainer.droid.ai.AiSettings
import com.fitnesstrainer.droid.ai.CoachChat
import com.fitnesstrainer.droid.engine.AdaptiveEngine
import com.fitnesstrainer.droid.engine.Intake
import com.fitnesstrainer.droid.engine.MuscleHeat
import com.fitnesstrainer.droid.engine.SessionResolver
import com.fitnesstrainer.droid.plan.PlanDates
import com.fitnesstrainer.droid.ui.components.InstrumentButton
import com.fitnesstrainer.droid.ui.components.Panel
import com.fitnesstrainer.droid.ui.components.PlanError
import com.fitnesstrainer.droid.ui.components.RuledHeader
import com.fitnesstrainer.droid.ui.components.Screen
import com.fitnesstrainer.droid.ui.rememberDayLog
import com.fitnesstrainer.droid.ui.rememberLogs
import com.fitnesstrainer.droid.ui.rememberMealLogs
import com.fitnesstrainer.droid.ui.rememberPlan
import com.fitnesstrainer.droid.ui.rememberScaleReadings
import com.fitnesstrainer.droid.ui.rememberSwappableCatalog
import com.fitnesstrainer.droid.ui.rememberToday
import com.fitnesstrainer.droid.ui.theme.Shape
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.text
import kotlinx.coroutines.launch
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter

/**
 * Ask about your own plan.
 *
 * What makes this worth having over a general chatbot is the context bundle: the model is told
 * this week's sessions, what is behind, and today's targets before it sees the question.
 *
 * The thread lives in saved instance state rather than in Room. It survives rotation and process
 * death, which is what a conversation needs, and it is deliberately not permanent history —
 * making it so would be a schema version for something nobody has asked to keep.
 */
@Composable
fun CoachScreen() {
    val today = rememberToday()
    val result = rememberPlan()
    val plan = result.getOrNull()
    if (plan == null) {
        PlanError(result.exceptionOrNull() ?: IllegalStateException("plan.json missing"))
        return
    }

    val context = LocalContext.current
    val settings = remember { AiSettings(context) }
    val scope = rememberCoroutineScope()

    var thread by rememberSaveable(stateSaver = turnListSaver) {
        mutableStateOf(emptyList<CoachChat.Turn>())
    }
    var draft by rememberSaveable { mutableStateOf("") }
    var thinking by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf<String?>(null) }
    var answeredBy by remember { mutableStateOf<String?>(null) }

    if (!settings.hasKey) {
        Screen(title = "Coach", subtitle = "No API key") {
            item {
                Panel {
                    RuledHeader(title = "Not set up")
                    Text(
                        "The coach needs an OpenRouter key. Put one in the repo's .env as " +
                            "OPENROUTER_API_KEY and rebuild, or paste one in More.",
                        style = text(TextRole.Body),
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }
        return
    }

    val windowStart = minOf(
        PlanDates.startOfWeek(today),
        today.minusDays(MuscleHeat.lookbackHours(plan.body) / 24 + 1),
    )
    val logs = rememberLogs(windowStart, today)
    val now = remember(today, logs) { LocalDateTime.now() }
    val phase = plan.phase(PlanDates.key(today))

    // The rung the user is actually on, so the coach names the exercise the user will actually do.
    val catalog = rememberSwappableCatalog(plan)
    // Today's ticks and meal rows, so the context recomputes when something is logged
    // mid-conversation rather than staying on the day as it looked when the tab opened.
    val day = rememberDayLog(today)
    val mealLogs = rememberMealLogs(today)
    val scaleReadings = rememberScaleReadings()
    val chatContext = remember(plan, logs, today, catalog, day, mealLogs, scaleReadings) {
        buildContext(plan, phase, today, now, logs, catalog, day, mealLogs, scaleReadings)
    }

    Screen(
        title = "Coach",
        subtitle = answeredBy?.let { "answered by $it" } ?: "Knows this week's plan",
    ) {
        if (thread.isEmpty()) {
            item {
                Panel {
                    RuledHeader(title = "Try asking")
                    listOf(
                        "What's left to train this week?",
                        "Why was today's session swapped?",
                        "My shoulder aches on presses — what should I do?",
                    ).forEach { suggestion ->
                        Text(
                            suggestion,
                            style = text(TextRole.Body),
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { draft = suggestion }
                                .padding(vertical = Space.xs),
                        )
                    }
                }
            }
        }

        items(thread.size) { index ->
            val turn = thread[index]
            TurnBubble(turn)
        }

        if (thinking) {
            item {
                Text(
                    "Thinking…",
                    style = text(TextRole.Detail),
                    color = MaterialTheme.inkFaint,
                )
            }
        }

        failure?.let { message ->
            item {
                // Ink. A request that timed out is further from heat than an advisory is, and
                // `AdvisoryLines` already renders those in full ink for the same reason.
                Text(
                    message,
                    style = text(TextRole.Detail),
                    color = MaterialTheme.colorScheme.onSurface,
                )
            }
        }

        item {
            Column(verticalArrangement = Arrangement.spacedBy(Space.sm)) {
                BasicTextField(
                    value = draft,
                    onValueChange = { draft = it },
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(MaterialTheme.colorScheme.surface, Shape.control)
                        .padding(Space.md),
                    textStyle = text(TextRole.Body)
                        .copy(color = MaterialTheme.colorScheme.onSurface),
                    cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
                )
                InstrumentButton(title = if (thinking) "Asking…" else "Ask") {
                    val question = draft.trim()
                    if (question.isEmpty() || thinking) return@InstrumentButton
                    draft = ""
                    failure = null
                    thread = thread + CoachChat.Turn(fromUser = true, text = question)
                    thinking = true
                    scope.launch {
                        // Text, not vision: a chat turn needs neither images nor a schema, so it
                        // can fall through the much larger free pool and should rarely reach the
                        // paid step.
                        val client = settings.client(vision = false)
                        if (client == null) {
                            failure = "No API key."
                            thinking = false
                            return@launch
                        }
                        runCatching {
                            client.complete(
                                CoachChat.messages(chatContext, CoachChat.trimmed(thread)),
                            )
                        }.onSuccess { reply ->
                            thread = thread + CoachChat.Turn(false, reply.value)
                            // Shown whenever it is not the model that was asked for, so a day
                            // that quietly fell through to a weaker or paid model is visible.
                            answeredBy = reply.model.takeIf { reply.fellBack }
                        }.onFailure {
                            failure = it.message ?: "That didn't work."
                        }
                        thinking = false
                    }
                }
            }
        }
    }
}

@Composable
private fun TurnBubble(turn: CoachChat.Turn) {
    Row(
        Modifier.fillMaxWidth(),
        horizontalArrangement = if (turn.fromUser) Arrangement.End else Arrangement.Start,
    ) {
        Box(
            Modifier
                .fillMaxWidth(if (turn.fromUser) 0.85f else 1f)
                .background(
                    if (turn.fromUser) {
                        MaterialTheme.colorScheme.surface
                    } else {
                        MaterialTheme.colorScheme.background
                    },
                    Shape.panel,
                )
                .padding(if (turn.fromUser) Space.md else 0.dp),
        ) {
            Text(
                turn.text,
                style = text(TextRole.Body, if (turn.fromUser) FontWeight.Medium else FontWeight.Normal),
                color = MaterialTheme.colorScheme.onSurface,
            )
        }
    }
}

private fun buildContext(
    plan: com.fitnesstrainer.droid.plan.Plan,
    phase: com.fitnesstrainer.droid.plan.Phase?,
    today: java.time.LocalDate,
    now: LocalDateTime,
    logs: com.fitnesstrainer.droid.ui.LogWindow,
    catalog: Map<String, com.fitnesstrainer.droid.plan.Exercise>,
    day: com.fitnesstrainer.droid.ui.DayLog,
    mealLogs: List<com.fitnesstrainer.droid.data.MealLog>,
    scaleReadings: List<com.fitnesstrainer.droid.plan.ScaleReading>,
): CoachChat.Context {
    // The day as it actually stands, with any session the rotation rolled in — same seam
    // TodayScreen reads, so a rolled session's kind counts toward the energy estimate here too.
    val effectiveSlots = SessionResolver.effectiveSlots(
        today,
        now,
        plan,
        logs.sessions,
        logs.sets,
        catalog,
        logs.customExercises,
    )
    val targets = plan.targets(
        readings = scaleReadings,
        sessionKinds = effectiveSlots.filter { it.creditsExposure }.map { it.kind },
        phase = phase,
        today = today,
    )
    val session = phase?.let {
        AdaptiveEngine.session(
            date = today,
            phase = it,
            exercises = catalog,
            history = SessionResolver.history(logs.sessions, PlanDates.startOfWeek(today)),
            completed = SessionResolver.completedRotationTitles(today, plan, logs.sessions),
        )
    }
    val title = session?.title ?: "Rest"
    val done = logs.sessions.any { it.title == title && it.done && it.dayKey == PlanDates.key(today) }

    // Exposures against the phase's own weekly targets, which is the form the question "what's
    // left to train" is actually asking about.
    val deficit = phase?.let {
        AdaptiveEngine.deficits(today, it, SessionResolver.history(logs.sessions, PlanDates.startOfWeek(today)))
    }.orEmpty()
    val exposures = phase?.muscleTargets.orEmpty().map { (group, target) ->
        CoachChat.Exposure(group, done = (target - (deficit[group] ?: 0)).coerceAtLeast(0), target = target)
    }.sortedBy { it.group }

    // Both halves of the day's intake, the same way Today builds them. `Intake.food` is the
    // one place a tick and a log are combined — reading either alone double-counts a meal that
    // was ticked and then photographed, or reports an empty day over a ticked breakfast.
    val meals = plan.nutrition.week[PlanDates.dayKey(today)] ?: plan.nutrition.templates
    val eaten = Intake.food(meals, day.mealTicks, mealLogs).nutrients
    val fromSupplements = Intake.fromSupplements(plan.supplements, day.supplementTicks)

    return CoachChat.Context(
        phase = phase?.name ?: "No phase",
        today = today.format(DateTimeFormatter.ofPattern("EEEE, d MMMM")),
        session = title,
        sessionDone = done,
        exposures = exposures,
        targets = targets,
        micronutrients = plan.nutrition.micronutrients,
        mealsToday = meals.map { "${it.slot}: ${it.name}" },
        eatenSoFar = eaten,
        fromSupplements = fromSupplements,
        tracksIntake = true,
    )
}

/** Survives rotation and process death without becoming permanent history. */
private val turnListSaver = listSaver<List<CoachChat.Turn>, String>(
    save = { turns -> turns.map { (if (it.fromUser) "u" else "a") + it.text } },
    restore = { saved -> saved.map { CoachChat.Turn(it.startsWith("u"), it.drop(1)) } },
)
