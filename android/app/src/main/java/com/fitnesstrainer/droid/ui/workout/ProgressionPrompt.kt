package com.fitnesstrainer.droid.ui.workout

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import com.fitnesstrainer.droid.data.PainLog
import com.fitnesstrainer.droid.engine.ExerciseProgression
import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.ui.components.InstrumentButton
import com.fitnesstrainer.droid.ui.components.Panel
import com.fitnesstrainer.droid.ui.components.RuledHeader
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.text

/**
 * One pending rung change, offered rather than applied.
 *
 * Both directions are a question, and that is deliberate in both. The catalog's own monthly
 * checklist warns that advancing early costs a re-injury, and a wrong "you're getting worse"
 * is demoralising enough to be its own harm. Declining leaves the state untouched and the
 * verdict simply re-appears next time it re-qualifies — it does not nag every session.
 */
@Composable
fun ProgressionPromptCard(
    exercise: Exercise,
    nextRung: Exercise?,
    verdict: ExerciseProgression.Verdict,
    onAccept: () -> Unit,
    onDismiss: () -> Unit,
) {
    val advancing = verdict.action == ExerciseProgression.Action.ADVANCE
    Panel {
        RuledHeader(title = if (advancing) "Ready to progress" else "Ease off")
        Text(
            nextRung?.name?.let { if (advancing) "Move up to $it?" else "Drop back to $it?" }
                ?: exercise.name,
            style = text(TextRole.Body),
        )
        Text(
            verdict.reason,
            style = text(TextRole.Detail),
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Row(
            Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(Space.sm),
        ) {
            InstrumentButton(
                title = if (advancing) "Not yet" else "Keep going",
                modifier = Modifier.weight(1f),
                filled = false,
                onClick = onDismiss,
            )
            InstrumentButton(
                title = if (advancing) "Move up" else "Step back",
                modifier = Modifier.weight(1f),
                onClick = onAccept,
            )
        }
    }
}

/**
 * How did that feel? Asked only when something already looked wrong — a set under its
 * target, or a tap on the exercise itself.
 *
 * Three answers rather than a slider, because the pattern thresholds are three-valued and a
 * number would imply a precision the decision doesn't use. Dismissing writes nothing: an
 * absent row means the user was never asked, which the engine must not read as "it was fine".
 */
@Composable
fun PainPromptCard(
    exercise: Exercise,
    onAnswer: (String) -> Unit,
) {
    Panel {
        RuledHeader(title = "How did that feel?")
        Text(exercise.name, style = text(TextRole.Body))
        Row(
            Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(Space.sm),
        ) {
            InstrumentButton(
                title = "Fine",
                modifier = Modifier.weight(1f),
                filled = false,
                onClick = { onAnswer(PainLog.NONE) },
            )
            InstrumentButton(
                title = "Mild",
                modifier = Modifier.weight(1f),
                filled = false,
                onClick = { onAnswer(PainLog.MILD) },
            )
            InstrumentButton(
                title = "Sharp",
                modifier = Modifier.weight(1f),
                filled = false,
                onClick = { onAnswer(PainLog.SHARP) },
            )
        }
    }
}
