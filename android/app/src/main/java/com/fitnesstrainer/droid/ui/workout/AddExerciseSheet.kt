package com.fitnesstrainer.droid.ui.workout

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.fitnesstrainer.droid.data.CustomExercise
import com.fitnesstrainer.droid.engine.ExerciseAdvisory
import com.fitnesstrainer.droid.engine.OverloadSuggestion
import com.fitnesstrainer.droid.plan.BandTension
import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.ExerciseGroup
import com.fitnesstrainer.droid.plan.LoadType
import com.fitnesstrainer.droid.plan.MuscleGroup
import com.fitnesstrainer.droid.plan.Plan
import com.fitnesstrainer.droid.ui.components.InstrumentButton
import com.fitnesstrainer.droid.ui.components.RowRule
import com.fitnesstrainer.droid.ui.components.RuledHeader
import com.fitnesstrainer.droid.ui.components.Stepper2
import com.fitnesstrainer.droid.ui.theme.Shape
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.figure
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.text

/**
 * What the add-exercise picker offers, and what a hand-typed movement is tagged with.
 *
 * Pure so it can be tested without a composition — the sheet below only renders it.
 */
object AddExercise {
    /**
     * Patterns that are not working exercises.
     *
     * Warm-up, cool-down and mobility drills carry no muscles by design and nothing logs sets
     * against them, so they would show as dead entries with nothing to record.
     */
    private val NOT_WORKING = setOf("mobility", "warmup", "cooldown")

    /**
     * The catalog as the picker offers it, narrowed by [query] on the name.
     *
     * **`plannable` is deliberately not filtered.** That flag says the *engine* may never
     * select a movement; it says nothing about what the user may choose. The general gym work and
     * movements the catalog excludes are `plannable: false` and are most of the point of this sheet
     * — filtering them here would empty it of exactly what it exists for.
     */
    fun results(catalog: Collection<Exercise>, query: String): List<Exercise> {
        val pool = catalog.filter { it.pattern.orEmpty() !in NOT_WORKING }
        val trimmed = query.trim()
        if (trimmed.isEmpty()) return pool
        return pool.filter { it.name.contains(trimmed, ignoreCase = true) }
    }

    /**
     * [results], grouped in [groups]' authored order — the same sections
     * `MoreView`/`ExerciseLibrary` shows, so this picker isn't a single flat list. Falls back to
     * one ungrouped section for a plan exported before schemaVersion 9 (empty `groups`), same as
     * `Plan.librarySections`.
     */
    fun resultSections(
        catalog: Collection<Exercise>,
        query: String,
        groups: List<ExerciseGroup>,
    ): List<Plan.LibrarySection> {
        val filtered = results(catalog, query)
        if (groups.isEmpty()) {
            return if (filtered.isEmpty()) emptyList() else listOf(Plan.LibrarySection("Exercises", filtered))
        }
        val byGroup = filtered.groupBy { it.group }
        return groups.mapNotNull { group ->
            byGroup[group.id]?.takeIf { it.isNotEmpty() }?.let { Plan.LibrarySection(group.label, it) }
        }
    }

    /**
     * The muscles a hand-typed movement is tagged with: one per selected body group.
     *
     * A custom exercise with no muscles logs sets that heat nothing, so the sheet requires at
     * least one group. The group's first member stands for the group, which is what makes the
     * tag resolve through `body.yaml` like any catalog movement's.
     */
    fun musclesFor(groups: List<MuscleGroup>, selected: Set<String>): List<String> =
        groups.filter { it.id in selected }.mapNotNull { it.members.firstOrNull() }

    /**
     * The first set of an off-plan movement, and whether it recurs.
     *
     * [custom] says the exercise does not exist yet — the screen writes the `custom_exercise`
     * row before the set, under the id [CustomExercise.idFor] already gave it.
     */
    data class Draft(
        val exercise: Exercise,
        val custom: Boolean,
        val weightKg: Double?,
        val reps: Int,
        val loadType: LoadType,
        val tension: BandTension?,
        val pin: Boolean,
    )
}

/**
 * Log something the plan didn't ask for — picked from the catalog, or typed by hand.
 *
 * Compose twin of `ios/FitnessTrainer/Views/AddExerciseSheet.swift`.
 *
 * Logging the first set happens right here, on selection: there is no "chosen but not yet
 * logged" state for a backgrounded app to lose. A typed name requires at least one muscle group
 * so it still reaches the heat map — an untagged custom exercise trains something the map can
 * never show.
 */
@Composable
fun AddExerciseSheet(
    slotTitle: String,
    catalog: Collection<Exercise>,
    bodyGroups: List<MuscleGroup>,
    groups: List<ExerciseGroup>,
    gymOpen: Boolean,
    onLog: (AddExercise.Draft) -> Unit,
    modifier: Modifier = Modifier,
    /**
     * The day's signals, passed in rather than gathered here: this sheet reads no Room Flow of
     * its own and the screen presenting it already holds the rows.
     */
    signals: ExerciseAdvisory.DaySignals = ExerciseAdvisory.DaySignals(),
    nowMillis: Long = System.currentTimeMillis(),
) {
    var query by remember { mutableStateOf("") }
    var typing by remember { mutableStateOf(false) }
    var customName by remember { mutableStateOf("") }
    var selected by remember { mutableStateOf(emptySet<String>()) }
    var picked by remember { mutableStateOf<Exercise?>(null) }

    Column(
        modifier
            .fillMaxWidth()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = Space.xl)
            .padding(bottom = Space.xxl),
        verticalArrangement = Arrangement.spacedBy(Space.md),
    ) {
        Text(
            "Add exercise",
            style = text(TextRole.Title, FontWeight.Bold),
            color = MaterialTheme.colorScheme.onBackground,
        )
        Text(slotTitle, style = text(TextRole.Detail), color = MaterialTheme.inkFaint)

        val chosen = picked
        when {
            chosen != null -> LoggingForm(chosen, slotTitle, gymOpen, onLog, signals, nowMillis)

            typing -> CustomForm(
                name = customName,
                onName = { customName = it },
                groups = bodyGroups,
                selected = selected,
                onToggle = { id -> selected = if (id in selected) selected - id else selected + id },
                onNext = {
                    picked = Exercise(
                        id = CustomExercise.idFor(customName),
                        name = customName.trim(),
                        muscles = AddExercise.musclesFor(bodyGroups, selected),
                    )
                },
            )

            else -> SearchList(
                query = query,
                onQuery = { query = it },
                sections = AddExercise.resultSections(catalog, query, groups),
                onPick = { picked = it },
                onCustom = { typing = true },
                signals = signals,
                nowMillis = nowMillis,
            )
        }
    }
}

@Composable
private fun SearchList(
    query: String,
    onQuery: (String) -> Unit,
    sections: List<Plan.LibrarySection>,
    onPick: (Exercise) -> Unit,
    onCustom: () -> Unit,
    signals: ExerciseAdvisory.DaySignals,
    nowMillis: Long,
) {
    Field(query, onQuery, "Search exercises")

    if (sections.isEmpty()) {
        Text(
            "No match in the catalog.",
            style = text(TextRole.Callout),
            color = MaterialTheme.inkFaint,
        )
    } else {
        sections.forEach { section ->
            RuledHeader(title = section.title)
            section.exercises.forEachIndexed { index, exercise ->
                if (index > 0) RowRule(inset = 0.dp)
                Column(
                    Modifier
                        .fillMaxWidth()
                        .clickable { onPick(exercise) }
                        .padding(vertical = Space.sm),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        exercise.name,
                        style = text(TextRole.RowTitle, FontWeight.Medium),
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                    AdvisoryLines(ExerciseAdvisory.reasons(exercise, signals, nowMillis))
                    Caution(exercise)
                }
            }
        }
    }

    Text(
        "Can't find it — add a custom exercise",
        style = text(TextRole.Callout, FontWeight.SemiBold),
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier
            .clickable(onClick = onCustom)
            .padding(vertical = Space.sm),
    )
}

@Composable
private fun CustomForm(
    name: String,
    onName: (String) -> Unit,
    groups: List<MuscleGroup>,
    selected: Set<String>,
    onToggle: (String) -> Unit,
    onNext: () -> Unit,
) {
    Field(name, onName, "Exercise name")
    RuledHeader(title = "Muscle groups")
    groups.forEachIndexed { index, group ->
        if (index > 0) RowRule(inset = 0.dp)
        Row(
            Modifier
                .fillMaxWidth()
                .clickable { onToggle(group.id) }
                .padding(vertical = Space.sm),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                group.name,
                style = text(TextRole.Callout),
                color = MaterialTheme.colorScheme.onSurface,
                modifier = Modifier.weight(1f),
            )
            if (group.id in selected) {
                Text(
                    "✓",
                    style = text(TextRole.Callout, FontWeight.Bold),
                    color = MaterialTheme.colorScheme.primary,
                )
            }
        }
    }
    // A name with no muscles would log sets the body map can never show, so the way forward is
    // closed rather than the omission being corrected later.
    if (name.isNotBlank() && selected.isNotEmpty()) {
        InstrumentButton(title = "Next", onClick = onNext)
    }
}

@Composable
private fun LoggingForm(
    exercise: Exercise,
    slotTitle: String,
    gymOpen: Boolean,
    onLog: (AddExercise.Draft) -> Unit,
    signals: ExerciseAdvisory.DaySignals,
    nowMillis: Long,
) {
    val loadType = exercise.loadType(gymOpen)
    var weight by remember(exercise.id) { mutableStateOf(0.0) }
    var reps by remember(exercise.id) { mutableIntStateOf(8) }
    var tension by remember(exercise.id) { mutableStateOf(BandTension.MEDIUM) }
    var pin by remember(exercise.id) { mutableStateOf(false) }

    Text(
        exercise.name,
        style = text(TextRole.Heading, FontWeight.SemiBold),
        color = MaterialTheme.colorScheme.onSurface,
    )
    if (exercise.muscles.isNotEmpty()) {
        Text(
            exercise.muscles.joinToString(", ") { it.replace('_', ' ') },
            style = text(TextRole.Detail),
            color = MaterialTheme.inkFaint,
        )
    }
    AdvisoryLines(ExerciseAdvisory.reasons(exercise, signals, nowMillis))
    Caution(exercise)

    Row(horizontalArrangement = Arrangement.spacedBy(Space.md)) {
        // The same three-way branch the block below uses: a band set stores a tension and no
        // kilogram, and a bodyweight set stores neither. Logging one as a weight would write a
        // number that reads as a measurement.
        when (loadType) {
            LoadType.BAND -> Stepper2(
                label = "band",
                modifier = Modifier.weight(1f),
                onDown = { tension = BandTension.entries[maxOf(0, tension.ordinal - 1)] },
                onUp = {
                    tension = BandTension.entries[
                        minOf(BandTension.entries.lastIndex, tension.ordinal + 1),
                    ]
                },
            ) {
                Text(
                    tension.short,
                    style = figure(TextRole.Title, FontWeight.SemiBold),
                    color = MaterialTheme.colorScheme.onSurface,
                )
            }
            LoadType.BODYWEIGHT -> Stepper2(
                label = "load",
                modifier = Modifier.weight(1f),
                onDown = {},
                onUp = {},
            ) {
                Text(
                    "BW",
                    style = figure(TextRole.Title, FontWeight.SemiBold),
                    color = MaterialTheme.inkFaint,
                )
            }
            LoadType.WEIGHT -> Stepper2(
                label = "kg",
                modifier = Modifier.weight(1f),
                onDown = { weight = maxOf(0.0, weight - OverloadSuggestion.STEP) },
                onUp = { weight += OverloadSuggestion.STEP },
            ) {
                Text(
                    if (weight > 0) OverloadSuggestion.formatWeight(weight) else "BW",
                    style = figure(TextRole.Title, FontWeight.SemiBold),
                    color = MaterialTheme.colorScheme.onSurface,
                )
            }
        }
        Stepper2(
            label = "reps",
            modifier = Modifier.weight(1f),
            onDown = { reps = maxOf(1, reps - 1) },
            onUp = { reps += 1 },
        ) {
            Text(
                "$reps",
                style = figure(TextRole.Title, FontWeight.SemiBold),
                color = MaterialTheme.colorScheme.onSurface,
            )
        }
    }

    // Off by default: today's addition is a one-off until the user says otherwise. Pinning is theirs to
    // give, which is why `plannable` has no say here — the engine may not pick this movement and
    // that has never been a statement about what the user may keep.
    Row(
        Modifier
            .fillMaxWidth()
            .clickable { pin = !pin }
            .padding(vertical = Space.sm),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            "Pin to $slotTitle",
            style = text(TextRole.Callout, FontWeight.Medium),
            color = MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.weight(1f),
        )
        Text(
            if (pin) "ON" else "OFF",
            style = figure(TextRole.Tick, FontWeight.Bold),
            color = if (pin) MaterialTheme.colorScheme.primary else MaterialTheme.inkFaint,
        )
    }

    InstrumentButton(title = "Log") {
        onLog(
            AddExercise.Draft(
                exercise = exercise,
                custom = CustomExercise.isCustom(exercise.id),
                weightKg = weight.takeIf { it > 0 && loadType == LoadType.WEIGHT },
                reps = reps,
                loadType = loadType,
                tension = tension.takeIf { loadType == LoadType.BAND },
                pin = pin,
            ),
        )
    }
}

/**
 * The authored advisory, wherever the movement is shown.
 *
 * Full ink rather than the faint grey, and deliberately **not** the oxide accent: that colour
 * means heat or deficit, and a second meaning would break what the body map reads as. Same
 * treatment as `ExerciseLibrary`'s, because a picker that offers an excluded movement without
 * its reason is worse than one that omits the movement.
 */

/**
 * The live counterpart to the `Caution —` line, and deliberately the same ink.
 *
 * **Not the oxide accent**, though it is the obvious choice for something heat-driven: that
 * colour means heat or deficit and nothing else, and an advisory also fires on pain, phase and
 * ladder state. The label and the position carry the distinction instead — this sits above the
 * permanent caution, because "not today" is the more perishable of the two facts.
 *
 * Renders nothing at all when nothing fires, which is the common case.
 *
 * Twin of `AdvisoryLines` in the iOS app's `Views/MoreView.swift`.
 */
@Composable
fun AdvisoryLines(reasons: List<String>) {
    reasons.forEach {
        Text(
            "Not today — ${it.trim()}",
            style = text(TextRole.Detail),
            color = MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.padding(vertical = 2.dp),
        )
    }
}

@Composable
private fun Caution(exercise: Exercise) {
    exercise.caution.takeIf { it.isNotBlank() }?.let {
        Text(
            "Caution — ${it.trim()}",
            style = text(TextRole.Detail),
            color = MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.padding(vertical = 2.dp),
        )
    }
}

/** A text field without Material's chrome, matching the library's search box. */
@Composable
private fun Field(value: String, onChange: (String) -> Unit, hint: String) {
    Column {
        BasicTextField(
            value = value,
            onValueChange = onChange,
            singleLine = true,
            modifier = Modifier
                .fillMaxWidth()
                .background(MaterialTheme.colorScheme.surface, Shape.control)
                .padding(Space.md),
            textStyle = text(TextRole.Body).copy(color = MaterialTheme.colorScheme.onSurface),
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
