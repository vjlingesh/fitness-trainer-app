package com.fitnesstrainer.droid.ui.workout

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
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
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.fitnesstrainer.droid.data.ExerciseNote
import com.fitnesstrainer.droid.data.SetLog
import com.fitnesstrainer.droid.engine.OverloadSuggestion
import com.fitnesstrainer.droid.plan.BandTension
import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.LoadType
import com.fitnesstrainer.droid.ui.components.RowRule
import com.fitnesstrainer.droid.ui.components.Stepper2
import com.fitnesstrainer.droid.ui.theme.Shape
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.figure
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.text

/**
 * Whether an ad-hoc addition recurs on this slot, and how to change that.
 *
 * Only an addition carries one: a movement the plan scheduled is not something a pin can add or
 * remove, and offering the control there would say otherwise.
 */
data class PinAffordance(val pinned: Boolean, val slotTitle: String, val onToggle: () -> Unit)

/**
 * One movement: instructions, last session's numbers, this session's sets, and the entry
 * steppers.
 *
 * Read at arm's length and operated with a thumb — no keyboard for the common path, big
 * steppers, and last session's numbers sitting right above today's so the target is obvious.
 */
@Composable
fun ExerciseBlock(
    index: Int,
    exercise: Exercise,
    gymOpen: Boolean,
    sets: List<SetLog>,
    previous: List<SetLog>,
    personalRecord: SetLog?,
    notes: List<ExerciseNote>,
    recovery: Map<String, Double>,
    /**
     * Today's authored reasons this movement might be the wrong one, from `ExerciseAdvisory`.
     * Empty for almost every row. Never gates logging — the steppers and the LOG button behave
     * exactly the same with one showing.
     */
    advisories: List<String> = emptyList(),
    onLog: (weightKg: Double?, reps: Int, loadType: LoadType, tension: BandTension?) -> Unit,
    onCorrect: (SetLog, Double?, Int) -> Unit,
    onNote: (String) -> Unit,
    modifier: Modifier = Modifier,
    pin: PinAffordance? = null,
) {
    // Primed from last session so the common case is "tap LOG" rather than "dial in the number
    // you already know".
    val loadType = exercise.loadType(gymOpen)
    var weight by remember(exercise.id) { mutableStateOf(previous.lastOrNull()?.weightKg ?: 0.0) }
    // Primed from last session the same way the weight is, so the common case stays "tap LOG".
    var tension by remember(exercise.id, loadType) {
        mutableStateOf(
            previous.lastOrNull { LoadType.of(it.loadType) == LoadType.BAND }
                ?.let { BandTension.of(it.bandTension) }
                ?: BandTension.MEDIUM,
        )
    }
    var reps by remember(exercise.id) { mutableIntStateOf(previous.lastOrNull()?.reps ?: 8) }
    var editing by remember(exercise.id) { mutableStateOf<Long?>(null) }
    var noteDraft by remember(exercise.id) { mutableStateOf("") }
    var writingNote by remember(exercise.id) { mutableStateOf(false) }

    Column(
        modifier
            .fillMaxWidth()
            .background(MaterialTheme.colorScheme.surface, Shape.panel)
            .padding(Space.lg),
        verticalArrangement = Arrangement.spacedBy(Space.md),
    ) {
        Row(
            horizontalArrangement = Arrangement.spacedBy(Space.md),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                "%02d".format(index),
                style = figure(TextRole.Caption, FontWeight.Bold),
                color = MaterialTheme.inkFaint,
            )
            Text(
                exercise.name,
                style = text(TextRole.Heading, FontWeight.SemiBold),
                color = MaterialTheme.colorScheme.onSurface,
                modifier = Modifier.weight(1f),
            )
            exercise.pattern?.let {
                Text(it, style = figure(TextRole.Micro), color = MaterialTheme.inkFaint)
            }
        }

        exercise.instructions(gymOpen)?.let {
            Text(it, style = text(TextRole.Detail), color = MaterialTheme.inkFaint)
        }

        AdvisoryLines(advisories)

        // How often it was prescribed, when something prescribed it. A different question from
        // the instruction above — that says how to do a set, this says how often the person who
        // prescribed the movement wanted it done, which the weekly template cannot state.
        exercise.prescribedDose()?.let {
            Text(
                it,
                style = figure(TextRole.Caption, FontWeight.Medium),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }

        if (previous.isNotEmpty()) {
            Row(horizontalArrangement = Arrangement.spacedBy(Space.sm)) {
                Text("LAST", style = figure(TextRole.Tick, FontWeight.Bold), color = MaterialTheme.inkFaint)
                Text(
                    previous.joinToString("   ", transform = OverloadSuggestion::formatSet),
                    style = figure(TextRole.Caption),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }

        if (personalRecord != null) {
            Row(horizontalArrangement = Arrangement.spacedBy(Space.sm)) {
                Text("PR", style = figure(TextRole.Tick, FontWeight.Bold), color = MaterialTheme.inkFaint)
                Text(
                    OverloadSuggestion.formatSet(personalRecord),
                    style = figure(TextRole.Caption, FontWeight.SemiBold),
                    color = MaterialTheme.colorScheme.onSurface,
                )
            }
        }

        Text(
            if (loadType ==
                LoadType.BAND
            ) {
                OverloadSuggestion.suggestBand(personalRecord, exercise.muscles, recovery)
            } else {
                OverloadSuggestion.suggest(personalRecord, exercise.muscles, recovery)
            },
            style = text(TextRole.Detail),
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )

        if (sets.isNotEmpty()) {
            Column {
                sets.forEachIndexed { position, set ->
                    if (position > 0) RowRule(inset = 0.dp)
                    if (editing == set.id) {
                        SetEditRow(
                            set = set,
                            onCommit = { w, r ->
                                onCorrect(set, w, r)
                                editing = null
                            },
                        )
                    } else {
                        SetRow(set, previous) { editing = set.id }
                    }
                }
            }
        }

        Row(
            horizontalArrangement = Arrangement.spacedBy(Space.md),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            when (loadType) {
                // A band has no kilogram, so it gets a picker rather than a stepper. Stepping
                // through five named tensions is the same gesture as stepping through weight,
                // which is why this is a Stepper2 and not a segmented control: the thumb does
                // not have to learn a second control for the same job.
                LoadType.BAND -> Stepper2(
                    label = "band",
                    modifier = Modifier.weight(1f),
                    onDown = {
                        tension = BandTension.entries[maxOf(0, tension.ordinal - 1)]
                    },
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
                // Nothing to dial: the load is the body. Shown rather than hidden so the row
                // still reads as a set being logged.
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
                        OverloadSuggestion.formatWeight(weight),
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
            Box(
                Modifier
                    .weight(1f)
                    .height(58.dp)
                    .background(MaterialTheme.colorScheme.primary, Shape.control)
                    .clickable {
                        onLog(
                            weight.takeIf { it > 0 && loadType == LoadType.WEIGHT },
                            reps,
                            loadType,
                            tension.takeIf {
                                loadType ==
                                    LoadType.BAND
                            }
                        )
                    },
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    "LOG",
                    style = text(TextRole.Detail, FontWeight.Bold),
                    color = MaterialTheme.colorScheme.onPrimary,
                )
            }
        }

        notes.forEach { note ->
            Row(horizontalArrangement = Arrangement.spacedBy(Space.sm)) {
                Box(
                    Modifier
                        .width(1.dp)
                        .height(16.dp)
                        .background(MaterialTheme.colorScheme.outline),
                )
                Text(
                    note.text,
                    style = text(TextRole.Detail),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }

        if (writingNote) {
            Row(
                horizontalArrangement = Arrangement.spacedBy(Space.sm),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                PlainField(
                    value = noteDraft,
                    onValueChange = { noteDraft = it },
                    modifier = Modifier.weight(1f),
                    style = text(TextRole.Callout),
                )
                Text(
                    "SAVE",
                    style = text(TextRole.Tick, FontWeight.Bold),
                    color = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.clickable {
                        onNote(noteDraft)
                        noteDraft = ""
                        writingNote = false
                    },
                )
            }
        } else {
            Row(
                Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(Space.md),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    "+ Note",
                    style = text(TextRole.Detail, FontWeight.Medium),
                    color = MaterialTheme.inkFaint,
                    modifier = Modifier.clickable { writingNote = true },
                )
                if (pin != null) {
                    Spacer(Modifier.weight(1f))
                    // Graphite when pinned, not the oxide accent: a movement recurring is not
                    // heat. Un-pinning drops the row and leaves every set already logged under
                    // this exercise alone — history does not care whether it still recurs.
                    Text(
                        if (pin.pinned) "PINNED TO ${pin.slotTitle.uppercase()}" else "+ PIN",
                        style = text(TextRole.Tick, FontWeight.Bold),
                        color = if (pin.pinned) {
                            MaterialTheme.colorScheme.primary
                        } else {
                            MaterialTheme.inkFaint
                        },
                        modifier = Modifier.clickable(onClick = pin.onToggle),
                    )
                }
            }
        }
    }
}

@Composable
private fun SetRow(set: SetLog, previous: List<SetLog>, onEdit: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(onClick = onEdit)
            .padding(vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            "SET ${set.setIndex}",
            style = figure(TextRole.Micro, FontWeight.SemiBold),
            color = MaterialTheme.inkFaint,
        )
        Spacer(Modifier.weight(1f))
        Text(
            OverloadSuggestion.formatSet(set),
            style = figure(TextRole.RowTitle, FontWeight.SemiBold),
            color = MaterialTheme.colorScheme.onSurface,
        )
        // Only shown when today beats the matching set from last time, so it reads as a result
        // rather than as decoration.
        val delta = delta(set, previous)
        Box(Modifier.width(40.dp), contentAlignment = Alignment.CenterEnd) {
            if (delta != null) {
                Text(
                    delta,
                    style = figure(TextRole.Micro, FontWeight.Bold),
                    color = MaterialTheme.colorScheme.primary,
                )
            }
        }
    }
}

@Composable
private fun SetEditRow(set: SetLog, onCommit: (Double?, Int) -> Unit) {
    // Corrected in place with the same controls that logged it, not in a separate sheet.
    var weight by remember(set.id) { mutableStateOf(OverloadSuggestion.formatWeight(set.weightKg)) }
    var reps by remember(set.id) { mutableStateOf(set.reps.toString()) }

    Row(
        Modifier
            .fillMaxWidth()
            .padding(vertical = 7.dp),
        horizontalArrangement = Arrangement.spacedBy(Space.sm),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            "SET ${set.setIndex}",
            style = figure(TextRole.Micro, FontWeight.SemiBold),
            color = MaterialTheme.inkFaint,
        )
        Spacer(Modifier.weight(1f))
        PlainField(
            value = weight,
            onValueChange = { weight = it },
            modifier = Modifier.width(64.dp),
            style = figure(TextRole.RowTitle, FontWeight.SemiBold).copy(textAlign = TextAlign.End),
            numeric = true,
        )
        Text("×", style = figure(TextRole.RowTitle), color = MaterialTheme.inkFaint)
        PlainField(
            value = reps,
            onValueChange = { reps = it },
            modifier = Modifier.width(40.dp),
            style = figure(TextRole.RowTitle, FontWeight.SemiBold).copy(textAlign = TextAlign.End),
            numeric = true,
        )
        Text(
            "OK",
            style = text(TextRole.Tick, FontWeight.Bold),
            color = MaterialTheme.colorScheme.primary,
            modifier = Modifier
                .clickable {
                    onCommit(weight.toDoubleOrNull()?.takeIf { it > 0 }, reps.toIntOrNull() ?: set.reps)
                }
                .padding(start = Space.sm),
        )
    }
}

/** A text field without Material's chrome, so it sits inside a row rather than dominating it. */
@Composable
private fun PlainField(
    value: String,
    onValueChange: (String) -> Unit,
    modifier: Modifier = Modifier,
    style: TextStyle,
    numeric: Boolean = false,
) {
    BasicTextField(
        value = value,
        onValueChange = onValueChange,
        modifier = modifier
            .background(MaterialTheme.colorScheme.background, Shape.tick)
            .padding(horizontal = Space.sm, vertical = Space.xs),
        textStyle = style.copy(color = MaterialTheme.colorScheme.onSurface),
        singleLine = !numeric || true,
        cursorBrush = androidx.compose.ui.graphics.SolidColor(MaterialTheme.colorScheme.primary),
        keyboardOptions = if (numeric) {
            KeyboardOptions(keyboardType = KeyboardType.Decimal)
        } else {
            KeyboardOptions.Default
        },
    )
}

/** Shown when today's set beats the matching set from last time. */
private fun delta(set: SetLog, previous: List<SetLog>): String? {
    val match = previous.firstOrNull { it.setIndex == set.setIndex } ?: return null
    val now = set.weightKg ?: 0.0
    val then = match.weightKg ?: 0.0
    if (now > then) return "+${OverloadSuggestion.formatWeight(now - then)}"
    if (now == then && set.reps > match.reps) return "+${set.reps - match.reps}r"
    return null
}
