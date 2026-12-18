package com.fitnesstrainer.droid.ui.components

import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.fitnesstrainer.droid.ui.TimeBoxPreference
import com.fitnesstrainer.droid.ui.theme.Motion
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.text

/**
 * "I have N minutes today" — Full / 45 / 30 / 20.
 *
 * Built as a segmented switch beside [LocationSwitch] rather than a new vocabulary item because
 * it answers the same shape of question: one of a short fixed set, changing how the day's
 * session is built rather than what is recorded about it.
 *
 * The selected segment is the graphite `primary`, never the oxide — the accent means heat or
 * deficit, and the minutes available are neither. Colours come from the scheme rather than from
 * `Palette` directly, which is what makes the control follow light and dark.
 *
 * Mirrors `TimeBoxSwitch` in the iOS app's `Design/Components.swift`.
 */
@Composable
fun TimeBoxSwitch(
    minutes: Int,
    onSelect: (Int) -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(11.dp))
            .background(MaterialTheme.colorScheme.surface)
            .padding(3.dp),
        horizontalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        TimeBoxPreference.OPTIONS.forEach { option ->
            val isOn = option == minutes
            val fill by animateColorAsState(
                targetValue = if (isOn) {
                    MaterialTheme.colorScheme.primary
                } else {
                    Color.Transparent
                },
                animationSpec = Motion.settleColor,
                label = "timeBoxFill",
            )
            Text(
                TimeBoxPreference.label(option),
                style = text(TextRole.Callout, FontWeight.SemiBold),
                color = if (isOn) {
                    MaterialTheme.colorScheme.onPrimary
                } else {
                    MaterialTheme.colorScheme.onSurfaceVariant
                },
                textAlign = TextAlign.Center,
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(8.dp))
                    .background(fill)
                    .selectable(
                        selected = isOn,
                        role = Role.RadioButton,
                        onClick = { onSelect(option) },
                    )
                    .padding(vertical = 10.dp),
            )
        }
    }
}
