package com.fitnesstrainer.droid.ui.screens

import android.app.AlarmManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.app.NotificationManagerCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import com.fitnesstrainer.droid.ai.AiSettings
import com.fitnesstrainer.droid.engine.ExerciseAdvisory
import com.fitnesstrainer.droid.export.ShareExport
import com.fitnesstrainer.droid.plan.Plan
import com.fitnesstrainer.droid.ui.components.InstrumentButton
import com.fitnesstrainer.droid.ui.components.PlanError
import com.fitnesstrainer.droid.ui.components.RowRule
import com.fitnesstrainer.droid.ui.components.RuledHeader
import com.fitnesstrainer.droid.ui.components.Screen
import com.fitnesstrainer.droid.ui.components.ThemeSwitch
import com.fitnesstrainer.droid.ui.rememberDaySignals
import com.fitnesstrainer.droid.ui.rememberPlan
import com.fitnesstrainer.droid.ui.rememberToday
import com.fitnesstrainer.droid.ui.theme.LocalThemeMode
import com.fitnesstrainer.droid.ui.theme.Shape
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.figure
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.text
import com.fitnesstrainer.droid.ui.workout.AdvisoryLines
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.time.LocalDateTime
import java.time.ZoneId

/** Which reference page is open. [None] is the More list itself. */
private enum class Page { None, Nutrition, Supplements, Exercises, Month, BodyComp }

/**
 * Appearance, export, the AI settings, and the plan's own reference material.
 *
 * Navigation is a piece of local state rather than a nav graph. Every destination here is a
 * leaf read-only page reachable only from this list, so a route would add a back stack the
 * app has no other use for; [BackHandler] is what makes the system back button behave.
 */
@Composable
fun MoreScreen() {
    val result = rememberPlan()
    val plan = result.getOrNull()
    if (plan == null) {
        PlanError(result.exceptionOrNull() ?: IllegalStateException("plan.json missing"))
        return
    }

    var page by remember { mutableStateOf(Page.None) }
    BackHandler(enabled = page != Page.None) { page = Page.None }

    when (page) {
        Page.None -> MoreList(plan) { page = it }
        Page.Nutrition -> NutritionReference(plan)
        Page.Supplements -> SupplementReference(plan)
        Page.Exercises -> ExerciseLibrary(plan)
        Page.Month -> MonthReference(plan)
        Page.BodyComp -> BodyCompScreen()
    }
}

@Composable
private fun MoreList(plan: Plan, open: (Page) -> Unit) {
    val context = LocalContext.current
    val ai = remember { AiSettings(context) }
    val scope = rememberCoroutineScope()

    var exported by remember { mutableStateOf<File?>(null) }
    var exportError by remember { mutableStateOf<String?>(null) }
    var keyDraft by remember { mutableStateOf("") }
    var hasKey by remember { mutableStateOf(ai.hasKey) }
    var model by remember { mutableStateOf(ai.model) }
    var paid by remember { mutableStateOf(ai.allowPaidFallback) }

    // The one state object MainActivity remembered above TrainerTheme, not a second copy of
    // it: writing here has to invalidate the composition that computed darkTheme, or the new
    // scheme would wait for the next cold start.
    val themeMode = LocalThemeMode.current

    // Re-read on every foreground rather than once per process: both of these are changed from
    // system settings, which means leaving the app and coming back, and a notice that survives
    // the fix it asked for is worse than no notice.
    var notificationsEnabled by remember { mutableStateOf(true) }
    var exactAlarmsAllowed by remember { mutableStateOf(true) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) {
        notificationsEnabled = NotificationManagerCompat.from(context).areNotificationsEnabled()
        val alarms = context.getSystemService(AlarmManager::class.java)
        exactAlarmsAllowed = alarms == null ||
            Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            alarms.canScheduleExactAlarms()
    }

    Screen(title = "More", subtitle = "Plan generated ${plan.generated}") {
        // ---- Appearance ----
        // First, and apart from the rest: everything below this acts on data — the log, the
        // key, the plan — and this only decides what the phone looks like while it does.
        item { RuledHeader(title = "Appearance") }
        item {
            ThemeSwitch(
                selection = themeMode.value,
                onSelect = { themeMode.value = it },
            )
        }

        // ---- Reminders ----
        // Only visible when there is something wrong. Reminders that work need no screen: the
        // banners are the interface, and a row saying "reminders: on" would be a control that
        // controls nothing. Both of these are different — the app keeps arming either way and
        // looks fine while doing less than it claims.
        if (!notificationsEnabled || !exactAlarmsAllowed) {
            item { Gap() }
            item { RuledHeader(title = "Reminders") }
            if (!notificationsEnabled) {
                item {
                    Caption(
                        "Notifications are off for this app, so reminders are armed but " +
                            "never shown. Turn them back on in Settings › Apps › Trainer › " +
                            "Notifications.",
                    )
                }
            }
            // Denied by default from Android 12 on, and nothing asks for it at launch: a
            // permission dialog on the first screen for a promise about *minutes* is a worse
            // trade than a line here. Without it every reminder keeps a one-hour delivery
            // window, which is fine for a supplement and wrong for a booked class.
            if (!exactAlarmsAllowed) {
                item {
                    Caption(
                        "Reminders can be up to an hour late, because exact alarms are off " +
                            "for this app. Turning them on is the difference between a class " +
                            "reminder at 18:00 and one some time that evening.",
                    )
                }
                item {
                    InstrumentButton(
                        title = "Allow exact alarms",
                        filled = false,
                        onClick = {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                                context.startActivity(
                                    Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM)
                                        .setData(Uri.fromParts("package", context.packageName, null)),
                                )
                            }
                        },
                    )
                }
            }
        }

        // ---- Export ----
        item { Gap() }
        item { RuledHeader(title = "Export") }
        item {
            Caption(
                "Everything logged on this phone, as one JSON file. Drop it into the repo's " +
                    "logs/ folder to have the plan revised from it.",
            )
        }
        item {
            val file = exported
            if (file == null) {
                InstrumentButton(title = "Build export", filled = false) {
                    scope.launch {
                        runCatching {
                            withContext(Dispatchers.IO) {
                                ShareExport.write(
                                    context,
                                    plan.generated,
                                    plan.schemaVersion,
                                    LocalDateTime.now(),
                                )
                            }
                        }.onSuccess {
                            exported = it
                            exportError = null
                        }
                            .onFailure { exportError = it.message ?: "Couldn't write the export" }
                    }
                }
            } else {
                InstrumentButton(title = "Share ${file.name}") {
                    context.startActivity(ShareExport.intent(context, file))
                }
            }
        }
        exportError?.let { message -> item { Caption(message) } }

        // ---- AI ----
        item {
            Gap()
            RuledHeader(title = "AI", trailing = if (hasKey) "ready" else "no key")
        }
        item {
            Caption(
                "Meal photos and the day's numbers are sent to OpenRouter to be read. They " +
                    "leave the phone; the cost is yours. Nothing works without a key, and " +
                    "everything still works without the AI.",
            )
        }
        item {
            if (hasKey) {
                // Two taps, not a dialog. The key is hand-pasted and this app is not where it
                // is stored — clearing it means going back to the OpenRouter dashboard — so the
                // one destructive action here cannot be a single tap on the faintest ink in the
                // palette, sitting beside the very text it destroys. Quiet is right for how
                // much attention the affordance asks for and wrong for what it costs.
                var confirming by remember { mutableStateOf(false) }
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        ai.maskedKey ?: "",
                        style = figure(TextRole.Detail),
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.weight(1f),
                    )
                    Text(
                        if (confirming) "Tap again to clear" else "Clear",
                        style = text(TextRole.Callout),
                        color = if (confirming) {
                            MaterialTheme.colorScheme.onSurface
                        } else {
                            MaterialTheme.colorScheme.onSurfaceVariant
                        },
                        modifier = Modifier
                            .defaultMinSize(minHeight = 48.dp)
                            .clickable(role = Role.Button) {
                                if (confirming) {
                                    ai.clearKey()
                                    hasKey = false
                                    keyDraft = ""
                                } else {
                                    confirming = true
                                }
                            }
                            .padding(Space.sm)
                            .wrapContentHeight(),
                    )
                }
            } else {
                Column(verticalArrangement = Arrangement.spacedBy(Space.sm)) {
                    Entry(keyDraft, { keyDraft = it }, "sk-or-v1-…", secret = true)
                    InstrumentButton(title = "Save key", filled = false) {
                        // Straight to the prefs and cleared from composition immediately — a
                        // secret left in view state is a secret in a snapshot.
                        ai.setKey(keyDraft)
                        keyDraft = ""
                        hasKey = ai.hasKey
                    }
                }
            }
        }
        item {
            Column(verticalArrangement = Arrangement.spacedBy(Space.xs)) {
                Label("Model")
                Entry(model, {
                    model = it
                    ai.model = it
                }, AiSettings.DEFAULT_MODEL)
                Caption(
                    "A free model that reads images and honours a response schema. Free tiers " +
                        "are rate-limited and small models guess portions worse — put a paid id " +
                        "here when a number looks wrong.",
                )
            }
        }
        item {
            Column(verticalArrangement = Arrangement.spacedBy(Space.xs)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        "Pay rather than fail",
                        style = text(TextRole.RowTitle),
                        color = MaterialTheme.colorScheme.onSurface,
                        modifier = Modifier.weight(1f),
                    )
                    Switch(
                        checked = paid,
                        onCheckedChange = {
                            paid = it
                            ai.allowPaidFallback = it
                        },
                        colors = SwitchDefaults.colors(
                            checkedThumbColor = MaterialTheme.colorScheme.onPrimary,
                            checkedTrackColor = MaterialTheme.colorScheme.primary,
                        ),
                    )
                }
                Caption(
                    "A free allowance runs out partway through a day. When it does the app " +
                        "works down a list of other free models first; this decides whether the " +
                        "last resort costs money or the answer fails. Any reply that didn't come " +
                        "from the model above says which one it came from.",
                )
            }
        }

        // ---- Reference ----
        item {
            Gap()
            RuledHeader(title = "Reference")
        }
        item {
            Column {
                LinkRow("This month") { open(Page.Month) }
                RowRule(inset = 0.dp)
                LinkRow("Nutrition") { open(Page.Nutrition) }
                RowRule(inset = 0.dp)
                LinkRow("Supplements") { open(Page.Supplements) }
                RowRule(inset = 0.dp)
                LinkRow("Exercise library") { open(Page.Exercises) }
                RowRule(inset = 0.dp)
                LinkRow("Body comp") { open(Page.BodyComp) }
            }
        }

        // The body map's anatomical model is a derivative of a CC BY-SA asset, so this credit is a
        // licence obligation rather than a courtesy — it has to be visible in the app that ships
        // the mesh. Wording and terms: src/fitness_trainer/bodymesh/LICENSE-ASSETS.md.
        item {
            Gap()
            Caption(
                "Anatomical model from BodyParts3D, © The Database Center for Life Science, " +
                    "licensed under CC Attribution-Share Alike 2.1 Japan.",
            )
        }
    }
}

// MARK: - Reference pages

/**
 * The periodic layer: real commitments that carry no date.
 *
 * That is exactly why they need a home that isn't the timeline — and this is the only place a
 * modality's caution can be read, so a row without it is showing half the entry.
 */
@Composable
private fun MonthReference(plan: Plan) {
    val totals = plan.monthly.totals()
    Screen(title = "This month", subtitle = "Counts for the month, not dates") {
        item { RuledHeader(title = "Recovery", trailing = "${totals.size}") }
        totals.entries.forEachIndexed { index, (ref, count) ->
            val modality = plan.recoveryById[ref] ?: return@forEachIndexed
            item {
                if (index > 0) RowRule(inset = 0.dp)
                Column(Modifier.padding(vertical = Space.sm)) {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            modality.name,
                            style = text(TextRole.RowTitle),
                            color = MaterialTheme.colorScheme.onSurface,
                            modifier = Modifier.weight(1f),
                        )
                        Text(
                            if (count == 1) "1x" else "${count}x",
                            style = figure(TextRole.Caption),
                            color = MaterialTheme.inkFaint,
                        )
                    }
                    modality.frequency.takeIf { it.isNotBlank() }?.let { Caption(it) }
                    modality.caution.takeIf { it.isNotBlank() }?.let { Expandable(it.trim(), collapsedLines = 3) }
                }
            }
        }
        if (plan.monthly.checklist.isNotEmpty()) {
            item {
                Gap()
                RuledHeader(title = "Checklist")
            }
            plan.monthly.checklist.forEach { line -> item { Caption(line) } }
        }
    }
}

@Composable
private fun NutritionReference(plan: Plan) {
    val n = plan.nutrition
    Screen(title = "Nutrition", subtitle = "Daily targets and the week's meals") {
        item { RuledHeader(title = "Targets") }
        item { StatRow("Calories", "${n.targets.kcal}") }
        item { StatRow("Protein", "${n.targets.proteinG} g") }
        item { StatRow("Carbs", "${n.targets.carbsG} g") }
        item { StatRow("Fat", "${n.targets.fatG} g") }

        if (n.micronutrients.isNotEmpty()) {
            item {
                Gap()
                RuledHeader(title = "Micronutrients")
            }
            n.micronutrients.forEach { micro ->
                item {
                    Column(Modifier.padding(vertical = Space.xs)) {
                        StatRow(
                            micro.label,
                            listOfNotNull(
                                micro.target?.let { "${it.toInt()} ${micro.unit}" },
                                micro.ceiling?.let { "max ${it.toInt()}" },
                            ).joinToString(" · ").ifEmpty { micro.unit },
                        )
                        micro.note.takeIf { it.isNotBlank() }?.let { Caption(it.trim()) }
                    }
                }
            }
        }

        item {
            Gap()
            RuledHeader(title = "Meals", trailing = "${n.templates.size}")
        }
        n.templates.forEachIndexed { index, meal ->
            item {
                if (index > 0) RowRule(inset = 0.dp)
                Column(Modifier.padding(vertical = Space.sm)) {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            meal.name,
                            style = text(TextRole.RowTitle),
                            color = MaterialTheme.colorScheme.onSurface,
                            modifier = Modifier.weight(1f),
                        )
                        Text(
                            "${meal.nutrients.kcal} kcal · ${meal.nutrients.macros.protein}p",
                            style = figure(TextRole.Caption),
                            color = MaterialTheme.inkFaint,
                        )
                    }
                    meal.items.forEach { Caption("· $it") }
                }
            }
        }

        if (n.swaps.isNotEmpty()) {
            item {
                Gap()
                RuledHeader(title = "Swaps and allergies")
            }
            n.swaps.forEach { (heading, lines) ->
                item {
                    Column(Modifier.padding(vertical = Space.sm)) {
                        Label(heading.replace('_', ' '))
                        lines.forEach { Caption("· $it") }
                    }
                }
            }
        }
    }
}

@Composable
private fun SupplementReference(plan: Plan) {
    Screen(title = "Supplements", subtitle = "${plan.supplements.size} in the stack") {
        plan.supplements.forEachIndexed { index, supplement ->
            item {
                if (index > 0) RowRule(inset = 0.dp)
                Column(Modifier.padding(vertical = Space.sm)) {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            supplement.name,
                            style = text(TextRole.RowTitle),
                            color = MaterialTheme.colorScheme.onSurface,
                            modifier = Modifier.weight(1f),
                        )
                        Text(
                            supplement.dose,
                            style = figure(TextRole.Caption),
                            color = MaterialTheme.inkFaint,
                        )
                    }
                    Caption(
                        listOfNotNull(
                            supplement.timing.takeIf { it.isNotBlank() },
                            if (supplement.withFood) "with food" else null,
                            supplement.frequency.takeIf { it != "daily" },
                            if (!supplement.owned) "not bought yet" else null,
                            if (supplement.standby) "standby" else null,
                        ).joinToString(" · "),
                    )
                    supplement.rationale.takeIf { it.isNotBlank() }?.let { Caption(it.trim()) }
                }
            }
        }
    }
}

@Composable
private fun ExerciseLibrary(plan: Plan) {
    var query by remember { mutableStateOf("") }

    // The same signals Workout reads, so a movement advised against there says so here too.
    val today = rememberToday()
    val now = LocalDateTime.now()
    val signals = rememberDaySignals(today, now, plan)
    val nowMillis = now.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()

    // Search filters WITHIN a section rather than flattening the library back into one list,
    // and a section left with nothing drops out instead of rendering a bare header.
    val sections = plan.librarySections.mapNotNull { section ->
        val matches = section.exercises.filter {
            query.isBlank() ||
                it.name.contains(query, ignoreCase = true) ||
                it.muscles.any { muscle -> muscle.contains(query, ignoreCase = true) }
        }
        if (matches.isEmpty()) null else section.title to matches
    }

    Screen(title = "Exercise library", subtitle = "${plan.exercises.size} movements") {
        item { Entry(query, { query = it }, "Search name or muscle") }
        sections.forEach { (title, matches) ->
            item { RuledHeader(title = title, trailing = "${matches.size}") }
            matches.forEachIndexed { index, exercise ->
                item {
                    if (index > 0) RowRule(inset = 0.dp)
                    Column(Modifier.padding(vertical = Space.sm)) {
                        Text(
                            exercise.name,
                            style = text(TextRole.RowTitle),
                            color = MaterialTheme.colorScheme.onSurface,
                        )
                        if (exercise.muscles.isNotEmpty()) {
                            Caption(exercise.muscles.joinToString(", ") { it.replace('_', ' ') })
                        }
                        // Both variants, because this is reference rather than today's session —
                        // the screen that has to choose one is Workout.
                        exercise.gym?.takeIf { it.isNotBlank() }?.let { Caption("Gym: $it") }
                        exercise.home?.takeIf { it.isNotBlank() }?.let { Caption("Home: $it") }
                        AdvisoryLines(ExerciseAdvisory.reasons(exercise, signals, nowMillis))
                        exercise.caution.takeIf { it.isNotBlank() }?.let {
                            // Full ink rather than the faint caption grey, and deliberately
                            // NOT the oxide accent: that colour means heat or deficit, and a
                            // second meaning would break what the body map reads as.
                            Text(
                                "Caution — ${it.trim()}",
                                style = text(TextRole.Detail),
                                color = MaterialTheme.colorScheme.onSurface,
                                modifier = Modifier.padding(vertical = 2.dp),
                            )
                        }
                        exercise.notes?.takeIf { it.isNotBlank() }?.let { Caption(it) }
                    }
                }
            }
        }
    }
}

// MARK: - Small pieces

@Composable
private fun Gap() = Column(Modifier.padding(top = Space.lg)) {}

@Composable
private fun Caption(value: String) {
    Text(
        value,
        style = text(TextRole.Detail),
        color = MaterialTheme.inkFaint,
        modifier = Modifier.padding(vertical = 2.dp),
    )
}

/**
 * A long passage, collapsed to its opening lines until tapped.
 *
 * Only worth it where the text is genuinely long — the phase summaries and the modality
 * cautions, both of which are several hundred words of clinical reasoning that belong in the
 * app but not across the whole screen.
 */
@Composable
private fun Expandable(value: String, collapsedLines: Int = 4) {
    var expanded by remember(value) { mutableStateOf(false) }
    Column(
        Modifier
            .fillMaxWidth()
            .clickable { expanded = !expanded }
            .padding(vertical = 2.dp),
    ) {
        Text(
            value,
            style = text(TextRole.Detail),
            color = MaterialTheme.inkFaint,
            maxLines = if (expanded) Int.MAX_VALUE else collapsedLines,
            overflow = TextOverflow.Ellipsis,
        )
        Text(
            if (expanded) "Less" else "More",
            style = text(TextRole.Caption, FontWeight.SemiBold),
            color = MaterialTheme.colorScheme.primary,
            modifier = Modifier.padding(top = 2.dp),
        )
    }
}

@Composable
private fun Label(value: String) {
    Text(
        value.uppercase(),
        style = text(TextRole.Caption, FontWeight.SemiBold),
        color = MaterialTheme.inkFaint,
    )
}

@Composable
private fun StatRow(label: String, value: String) {
    Row(
        Modifier.fillMaxWidth().padding(vertical = Space.xs),
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Text(label, style = text(TextRole.Body), color = MaterialTheme.colorScheme.onSurface)
        Text(value, style = figure(TextRole.Detail), color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun LinkRow(title: String, onClick: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(vertical = Space.md),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            title,
            style = text(TextRole.RowTitle),
            color = MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.weight(1f),
        )
        Text("›", style = text(TextRole.RowTitle), color = MaterialTheme.inkFaint)
    }
}

@Composable
private fun Entry(
    value: String,
    onChange: (String) -> Unit,
    hint: String,
    secret: Boolean = false,
) {
    Column {
        BasicTextField(
            value = value,
            onValueChange = onChange,
            singleLine = true,
            visualTransformation = if (secret) PasswordVisualTransformation() else androidx.compose.ui.text.input.VisualTransformation.None,
            modifier = Modifier
                .fillMaxWidth()
                .background(MaterialTheme.colorScheme.surface, Shape.control)
                .padding(Space.md),
            textStyle = figure(TextRole.Detail).copy(color = MaterialTheme.colorScheme.onSurface),
            cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
        )
        if (value.isEmpty()) {
            Text(
                hint,
                style = text(TextRole.Caption),
                color = MaterialTheme.inkFaint,
                modifier = Modifier.padding(top = 2.dp),
            )
        }
    }
}
