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
import com.fitnesstrainer.droid.ui.theme.LocalIsDark
import com.fitnesstrainer.droid.ui.theme.Motion
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.ThemeMode
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.text

/**
 * Light / Dark / System.
 *
 * Built as a segmented switch beside [LocationSwitch] and [TimeBoxSwitch] rather than reaching
 * for Material's `SingleChoiceSegmentedButtonRow`: it answers the same shape of question — one of
 * a short fixed set — and the stock control brings its own selection colours, which is the one
 * thing this design system does not hand out.
 *
 * The selected segment is the graphite `primary`, never the oxide. A theme picker is chrome; the
 * accent means heat or deficit and nothing else. Colours come from the scheme rather than from
 * `Palette`, which is what makes the control repaint along with the choice it just made.
 */
@Composable
fun ThemeSwitch(
    selection: ThemeMode,
    onSelect: (ThemeMode) -> Unit,
    modifier: Modifier = Modifier,
) {
    // Ask the composition, never the system. Under SYSTEM the two agree by construction — that
    // is what resolveDark passes through — and under LIGHT/DARK the caption ignores it anyway.
    // A direct isSystemInDarkTheme() read here would be a second answer to the same question.
    val isDark = LocalIsDark.current
    Column(modifier, verticalArrangement = Arrangement.spacedBy(Space.sm)) {
        Row(
            Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(11.dp))
                .background(MaterialTheme.colorScheme.surface)
                .padding(3.dp),
            horizontalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            ThemeMode.entries.forEach { option ->
                val isOn = option == selection
                val fill by animateColorAsState(
                    targetValue = if (isOn) {
                        MaterialTheme.colorScheme.primary
                    } else {
                        Color.Transparent
                    },
                    animationSpec = Motion.settleColor,
                    label = "themeFill",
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
            selection.caption(isDark),
            style = text(TextRole.Detail),
            color = MaterialTheme.inkFaint,
        )
    }
}
