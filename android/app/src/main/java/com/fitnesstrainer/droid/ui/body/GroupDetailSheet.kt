package com.fitnesstrainer.droid.ui.body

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
import com.fitnesstrainer.droid.plan.MuscleGroup
import com.fitnesstrainer.droid.ui.components.RowRule
import com.fitnesstrainer.droid.ui.components.RuledHeader
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.figure
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.text

/**
 * What trains a group, and when it was last hit.
 *
 * [exercises] is filtered by the caller so this stays a pure presentation of values — the sheet
 * has no opinion about which exercises reach a muscle.
 */
@Composable
fun GroupDetailSheet(
    group: MuscleGroup,
    days: Int?,
    exercises: List<Exercise>,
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
            group.name,
            style = text(TextRole.Title, FontWeight.Bold),
            color = MaterialTheme.colorScheme.onBackground,
        )
        Text(
            summary(days),
            style = text(TextRole.Callout),
            color = MaterialTheme.inkFaint,
        )

        Column(Modifier.padding(top = Space.lg)) {
            RuledHeader(title = "Trained by", trailing = "${exercises.size}")
            if (exercises.isEmpty()) {
                Text(
                    "Nothing in the catalog reaches this group.",
                    style = text(TextRole.Detail),
                    color = MaterialTheme.inkFaint,
                    modifier = Modifier.padding(top = Space.md),
                )
            }
            exercises.forEachIndexed { index, exercise ->
                if (index > 0) RowRule(inset = 0.dp)
                Row(
                    Modifier
                        .fillMaxWidth()
                        .padding(vertical = Space.md),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        exercise.name,
                        style = text(TextRole.Body),
                        color = MaterialTheme.colorScheme.onSurface,
                        modifier = Modifier.weight(1f),
                    )
                    // Not every exercise declares a movement pattern; an empty column reads
                    // better than the word "null".
                    exercise.pattern?.let {
                        Text(it, style = figure(TextRole.Caption), color = MaterialTheme.inkFaint)
                    }
                }
            }
        }
    }
}

private fun summary(days: Int?): String = when {
    days == null -> "No logged session has hit this group"
    days == 0 -> "Trained today"
    days == 1 -> "Last trained 1 day ago"
    else -> "Last trained $days days ago"
}
