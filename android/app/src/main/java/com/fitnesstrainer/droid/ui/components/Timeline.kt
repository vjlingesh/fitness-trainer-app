package com.fitnesstrainer.droid.ui.components

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.figure
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.text

/**
 * One line of the day: the clock time in a left gutter, the entry beside it.
 *
 * A [pinned] time — a booked class — is set in ink and semibold, since it's the one thing on
 * the screen that can't be moved: the studio decided it. A [moved] time is also fixed, but the
 * user decided it, and the two are opposite claims, so [moved] gets its own mark: still
 * semibold (fixed, not the plan's default placement) but on the muted ink rather than the
 * full-strength one. They read as related — both certain — without reading as the same thing.
 *
 * Neither costs the row anything: same text, same 44dp column, only weight and colour change.
 */
@Composable
fun TimelineEntry(
    time: String,
    modifier: Modifier = Modifier,
    pinned: Boolean = false,
    moved: Boolean = false,
    onTapTime: (() -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    Row(
        modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(Space.sm),
        verticalAlignment = Alignment.Top,
    ) {
        val timeStyle = figure(TextRole.Caption, if (pinned || moved) FontWeight.SemiBold else FontWeight.Normal)
        val timeColor = when {
            pinned -> MaterialTheme.colorScheme.onSurface
            moved -> MaterialTheme.colorScheme.onSurfaceVariant
            else -> MaterialTheme.inkFaint
        }
        // The label is only 44dp wide; when it is tappable the target needs to be at least
        // 44dp tall too, so the min height pads it out below without shifting the top-aligned
        // text that the plain rows also use.
        val gutter = if (onTapTime != null) {
            Modifier
                .width(54.dp)
                .defaultMinSize(minHeight = 44.dp)
                .clickable(onClick = onTapTime)
                .padding(top = Space.md + 2.dp)
        } else {
            Modifier
                .width(54.dp)
                .padding(top = Space.md + 2.dp)
        }
        Column(gutter) {
            // One line, never broken mid-number: "06:30" wrapping to "06:3 / 0" was the
            // 44dp gutter losing to a large system font scale. Clipping the odd wide glyph
            // is the lesser evil.
            Text(time, style = timeStyle, color = timeColor, maxLines = 1, softWrap = false)
        }
        // Stacked, not laid bare into the Row: content is a lambda with receiver, and letting
        // a caller's two composables land as further *horizontal* children beside the time
        // column is exactly how the iOS twin once squeezed a class title to one character per
        // line. Wrapping here means no caller has to remember.
        Column(
            Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(0.dp),
            content = content,
        )
    }
}

/** A line that marks a moment rather than a task — waking, winding down, lights out. */
@Composable
fun MarkerRow(
    title: String,
    icon: ImageVector,
    modifier: Modifier = Modifier,
    detail: String? = null,
) {
    Row(
        modifier
            .fillMaxWidth()
            .padding(vertical = Space.md),
        horizontalArrangement = Arrangement.spacedBy(Space.md),
        verticalAlignment = Alignment.Top,
    ) {
        Icon(
            icon,
            contentDescription = null,
            tint = MaterialTheme.inkFaint,
            modifier = Modifier.size(22.dp),
        )
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                title,
                style = text(TextRole.Body, FontWeight.Medium),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            if (!detail.isNullOrBlank()) {
                Text(detail, style = text(TextRole.Detail), color = MaterialTheme.inkFaint)
            }
        }
    }
}
