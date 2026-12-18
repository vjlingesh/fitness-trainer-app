package com.fitnesstrainer.droid.ui.body

import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.background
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
import com.fitnesstrainer.droid.ui.theme.Motion
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.text

/**
 * Surface / Deep, for the 3D body map.
 *
 * Two states rather than a stack of layers: the map answers "was this trained", and the only
 * structures it cannot answer that for on a skin-level view are the deep ones (spec decision D1).
 *
 * Built as a segmented switch for the same reason `LocationSwitch` is — one of a short fixed set,
 * changing what the screen shows. `colorScheme.primary` for the selected state and **never the
 * oxide accent**: the accent means heat, and a chrome control wearing it would be the second
 * meaning the rule forbids.
 */
@Composable
fun LayerSwitch(
    deepShown: Boolean,
    onChange: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(11.dp))
            .background(MaterialTheme.colorScheme.surface)
            .padding(3.dp),
    ) {
        listOf(false, true).forEach { deep ->
            val isOn = deep == deepShown
            val fill by animateColorAsState(
                targetValue = if (isOn) MaterialTheme.colorScheme.primary else Color.Transparent,
                animationSpec = Motion.settleColor,
                label = "layerFill",
            )
            Text(
                if (deep) "Deep" else "Surface",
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
                        onClick = { onChange(deep) },
                    )
                    .padding(vertical = 10.dp),
            )
        }
    }
}
