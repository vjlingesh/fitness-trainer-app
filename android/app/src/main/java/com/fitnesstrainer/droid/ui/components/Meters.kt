package com.fitnesstrainer.droid.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.layout
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.fitnesstrainer.droid.ui.theme.accent

/**
 * A segmented bar: filled blocks for what's done, hollow for what's owed. Used for muscle
 * coverage and for macro targets — the same shape means the same kind of quantity.
 *
 * Countable quantities only. Grams and calories get [RatioMeter], because thirty-one hollow
 * blocks is not a reading.
 *
 * The oxide by default, and that is not an exception to the accent rule: a hollow segment is
 * work owed, which is exactly what the accent means.
 */
@Composable
fun SegmentMeter(
    done: Int,
    total: Int,
    modifier: Modifier = Modifier,
    height: Dp = 6.dp,
    tint: Color = MaterialTheme.accent,
) {
    val segments = maxOf(total, 1)
    Row(
        modifier
            .fillMaxWidth()
            .height(height),
        horizontalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        repeat(segments) { index ->
            Box(
                Modifier
                    .weight(1f)
                    .fillMaxHeight()
                    .background(
                        if (index < done) tint else MaterialTheme.colorScheme.surfaceVariant,
                        RoundedCornerShape(1.5.dp),
                    ),
            )
        }
    }
}

/** A continuous bar for quantities that aren't countable — grams, calories. */
@Composable
fun RatioMeter(
    value: Double,
    target: Double,
    modifier: Modifier = Modifier,
    tint: Color = MaterialTheme.accent,
) {
    val fraction = if (target > 0) (value / target).coerceIn(0.0, 1.0).toFloat() else 0f
    Box(
        modifier
            .fillMaxWidth()
            .height(4.dp)
            .background(MaterialTheme.colorScheme.surfaceVariant, CircleShape),
    ) {
        Box(
            Modifier
                .fillMaxHeight()
                // A zero-width capsule renders as nothing; a 2dp stub reads as "none yet",
                // which is a different and truer statement.
                .layout { measurable, constraints ->
                    val width = maxOf((constraints.maxWidth * fraction).toInt(), 2)
                    val placeable = measurable.measure(
                        constraints.copy(minWidth = width, maxWidth = width),
                    )
                    layout(placeable.width, placeable.height) { placeable.place(0, 0) }
                }
                .background(tint, CircleShape),
        )
    }
}
