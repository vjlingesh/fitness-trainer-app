package com.fitnesstrainer.droid.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.fitnesstrainer.droid.ui.theme.Shape
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.text

/**
 * Primary action. One per screen, full width, unmistakable at arm's length.
 *
 * Graphite by default — the oxide belongs to heat and deficit, not to every button.
 */
@Composable
fun InstrumentButton(
    title: String,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    tint: Color = MaterialTheme.colorScheme.primary,
    filled: Boolean = true,
    onClick: () -> Unit,
) {
    val content = if (filled) MaterialTheme.colorScheme.onPrimary else tint
    Row(
        modifier
            .fillMaxWidth()
            .background(if (filled) tint else Color.Transparent, Shape.control)
            .then(
                if (filled) {
                    Modifier
                } else {
                    Modifier.border(1.5.dp, tint.copy(alpha = 0.5f), Shape.control)
                },
            )
            .clickable(onClick = onClick, role = Role.Button)
            .padding(vertical = 14.dp),
        horizontalArrangement = Arrangement.spacedBy(Space.sm, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) {
            Icon(icon, contentDescription = null, tint = content, modifier = Modifier.size(18.dp))
        }
        Text(
            title,
            style = text(TextRole.Body, FontWeight.SemiBold).copy(letterSpacing = 0.3.sp),
            color = content,
        )
    }
}

/**
 * A two-button stepper sized for a thumb, with the value between the buttons. Read at arm's
 * length and operated without looking, which is why the targets are 34x44 rather than the
 * smallest thing that fits an icon.
 *
 * **34dp wide is a ceiling here, not a preference.** Three of these sit across one row in
 * `ExerciseBlock`, inside the screen's 24dp gutter and the block's own 16dp padding: on a
 * 360dp phone each column measures ~85dp, so two buttons at Android's 48dp guidance would
 * leave the weight figure a negative width and two at 44 would leave it 8dp. The target size
 * this can actually buy is the one WCAG 2.2 AA asks for (24x24), and it has that; the naming
 * below is the part that was genuinely missing. Widening needs the row to stop being three
 * across, which is a layout decision rather than an accessibility one.
 */
@Composable
fun Stepper2(
    label: String,
    modifier: Modifier = Modifier,
    onDown: () -> Unit,
    onUp: () -> Unit,
    value: @Composable () -> Unit,
) {
    Column(
        modifier
            .defaultMinSize(minHeight = 58.dp)
            .border(1.dp, MaterialTheme.colorScheme.outline, Shape.control),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        Row(
            // A minimum, not a height. The value slot is a 22sp figure and sp scales with the
            // user's font setting, so at 200% the line box wants ~53dp and a hard 44 crops the
            // weight. The enclosing Column already got this right one line up; the 44dp touch
            // floor survives because StepperButton sets its own height.
            Modifier
                .fillMaxWidth()
                .defaultMinSize(minHeight = 44.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            StepperButton(Icons.Filled.Remove, "decrease $label", onDown)
            Box(Modifier.weight(1f), contentAlignment = Alignment.Center) { value() }
            StepperButton(Icons.Filled.Add, "increase $label", onUp)
        }
        Text(
            label,
            style = text(TextRole.Tick, FontWeight.SemiBold),
            color = MaterialTheme.inkFaint,
            modifier = Modifier.padding(bottom = Space.xs),
        )
    }
}

/**
 * [label] is what TalkBack says. These are the only genuinely icon-only controls in the app —
 * every other `contentDescription = null` in the tree sits beside text that names it — and they
 * are the ones operated mid-set with twenty seconds of attention, so being skipped entirely is
 * the worst place for it to happen.
 */
@Composable
private fun StepperButton(icon: ImageVector, label: String, onClick: () -> Unit) {
    Box(
        Modifier
            .width(34.dp)
            .height(44.dp)
            .clickable(onClick = onClick, role = Role.Button, onClickLabel = label),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            icon,
            contentDescription = label,
            tint = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.size(16.dp),
        )
    }
}
