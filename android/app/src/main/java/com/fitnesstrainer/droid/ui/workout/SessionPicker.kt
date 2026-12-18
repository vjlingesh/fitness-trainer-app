package com.fitnesstrainer.droid.ui.workout

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.Slot
import com.fitnesstrainer.droid.ui.components.RowRule
import com.fitnesstrainer.droid.ui.components.RuledHeader
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.figure
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.text

/**
 * "I did a different session today."
 *
 * Picking one marks it done with no sets — the same rule as "Did this already", and for the
 * same reason: half-remembered weights would poison the progression targets, which read the
 * same history. It also marks the planned session as swapped rather than missed, which is a
 * distinction the Week grid has been able to draw since Room v4 and has never had any data
 * for.
 */
@Composable
fun SessionPicker(
    options: List<Slot>,
    exercises: Map<String, Exercise>,
    plannedTitle: String?,
    onPick: (Slot) -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier
            .fillMaxWidth()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = Space.xl)
            .padding(bottom = Space.xxl),
        verticalArrangement = Arrangement.spacedBy(Space.sm),
    ) {
        Text(
            "Log another session",
            style = text(TextRole.Title, FontWeight.Bold),
            color = MaterialTheme.colorScheme.onBackground,
        )
        Text(
            plannedTitle?.let { "Instead of $it. It'll show as swapped, not missed." }
                ?: "Marked done with no sets — weights you half-remember are worse than none.",
            style = text(TextRole.Detail),
            color = MaterialTheme.inkFaint,
        )

        if (options.isEmpty()) {
            Text(
                "Nothing else in this phase has exercises to log.",
                style = text(TextRole.Body),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            return@Column
        }

        RuledHeader(title = "Sessions", trailing = "${options.size}")
        options.forEachIndexed { index, slot ->
            if (index > 0) RowRule(inset = 0.dp)
            Column(
                Modifier
                    .fillMaxWidth()
                    .clickable { onPick(slot) }
                    .padding(vertical = Space.md),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        slot.title,
                        style = text(TextRole.RowTitle, FontWeight.Medium),
                        color = MaterialTheme.colorScheme.onSurface,
                        modifier = Modifier.weight(1f),
                    )
                    Text(
                        "${slot.resolvedExercises(exercises).size} movements",
                        style = figure(TextRole.Caption),
                        color = MaterialTheme.inkFaint,
                    )
                }
                val muscles = slot.trainedMuscles(exercises)
                if (muscles.isNotEmpty()) {
                    Text(
                        muscles.joinToString(", ") { it.replace('_', ' ') },
                        style = text(TextRole.Caption),
                        color = MaterialTheme.inkFaint,
                    )
                }
            }
        }
    }
}
