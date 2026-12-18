package com.fitnesstrainer.droid.ui.components

import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import com.fitnesstrainer.droid.ui.theme.Motion
import com.fitnesstrainer.droid.ui.theme.Shape
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.accent
import com.fitnesstrainer.droid.ui.theme.figure
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.text

/**
 * The tick box used for supplements, meals and sessions. Square, because a checkmark in a
 * circle is every other app.
 */
@Composable
fun TickBox(isOn: Boolean, modifier: Modifier = Modifier) {
    val fill by animateColorAsState(
        targetValue = if (isOn) MaterialTheme.colorScheme.primary else Color.Transparent,
        animationSpec = Motion.settleColor,
        label = "tickFill",
    )
    val stroke by animateColorAsState(
        targetValue = if (isOn) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline,
        animationSpec = Motion.settleColor,
        label = "tickStroke",
    )
    Box(
        modifier
            .size(22.dp)
            .background(fill, Shape.tick)
            .border(1.5.dp, stroke, Shape.tick),
        contentAlignment = Alignment.Center,
    ) {
        if (isOn) {
            Icon(
                Icons.Filled.Check,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onPrimary,
                modifier = Modifier.size(14.dp),
            )
        }
    }
}

/**
 * One tickable line: box, title, a quiet detail line, and an optional right-aligned figure.
 *
 * [note] is the one place a row may show the oxide, because a note here reports a deficit —
 * work owed, a dose missed. Anything else belongs in [detail].
 *
 * [fitNote] is the quiet twin of [note], separate for the same reason `Session.fitNote` is
 * separate from `Session.reason`: "Pack it — you leave at 09:00" is a fact about the calendar
 * with nothing owed and nothing hot behind it. Merging the two puts the accent on a clock.
 *
 * `toggleable` rather than `clickable`, because the tick is carried by fill and strikethrough
 * alone — without the role and the value, TalkBack reads a done row and an undone one
 * identically.
 */
@Composable
fun TickRow(
    isOn: Boolean,
    title: String,
    modifier: Modifier = Modifier,
    detail: String? = null,
    note: String? = null,
    fitNote: String? = null,
    figureText: String? = null,
    onClick: () -> Unit,
) {
    Row(
        modifier
            .fillMaxWidth()
            .toggleable(value = isOn, role = Role.Checkbox, onValueChange = { onClick() })
            .padding(vertical = Space.md),
        horizontalArrangement = Arrangement.spacedBy(Space.md),
        verticalAlignment = Alignment.Top,
    ) {
        TickBox(isOn)
        Column(
            Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                title,
                style = text(TextRole.RowTitle, FontWeight.Medium),
                color = if (isOn) {
                    MaterialTheme.colorScheme.onSurfaceVariant
                } else {
                    MaterialTheme.colorScheme.onSurface
                },
                textDecoration = if (isOn) TextDecoration.LineThrough else null,
            )
            if (!detail.isNullOrBlank()) {
                Text(detail, style = text(TextRole.Detail), color = MaterialTheme.inkFaint)
            }
            if (!fitNote.isNullOrBlank()) {
                Text(
                    fitNote,
                    style = text(TextRole.Caption),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (!note.isNullOrBlank()) {
                Text(note, style = text(TextRole.Caption), color = MaterialTheme.accent)
            }
        }
        if (figureText != null) {
            Spacer(Modifier.width(Space.sm))
            Text(figureText, style = figure(TextRole.Detail), color = MaterialTheme.inkFaint)
        }
    }
}
