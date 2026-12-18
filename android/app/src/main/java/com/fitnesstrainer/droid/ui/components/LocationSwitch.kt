package com.fitnesstrainer.droid.ui.components

import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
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
import com.fitnesstrainer.droid.ui.TrainingLocation
import com.fitnesstrainer.droid.ui.theme.Motion
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.text

/**
 * Gym / Home switch. Three segments rather than two: `Auto` leaves the phase in charge, which
 * is what the app did before this control existed and is still the right default.
 *
 * The selected segment is the graphite `primary`, never the oxide — the accent means heat or
 * deficit, and where someone is training is neither. It used to be a saturated green, which
 * was the same mistake wearing a different hue.
 *
 * Colours come from the scheme rather than from `Palette` directly, which is what makes the
 * control follow light and dark. Reaching for `Palette.done` here painted the dark-mode token
 * onto a light-mode screen.
 */
@Composable
fun LocationSwitch(
    selection: TrainingLocation,
    onSelect: (TrainingLocation) -> Unit,
    phaseGymOpen: Boolean,
    modifier: Modifier = Modifier,
) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(Space.sm)) {
        Row(
            Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(11.dp))
                .background(MaterialTheme.colorScheme.surface)
                .padding(3.dp),
            horizontalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            TrainingLocation.entries.forEach { option ->
                val isOn = option == selection
                val fill by animateColorAsState(
                    targetValue = if (isOn) {
                        MaterialTheme.colorScheme.primary
                    } else {
                        Color.Transparent
                    },
                    animationSpec = Motion.settleColor,
                    label = "segmentFill",
                )
                Text(
                    option.label,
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
        Text(
            selection.caption(phaseGymOpen),
            style = text(TextRole.Detail),
            color = MaterialTheme.inkFaint,
        )
    }
}
