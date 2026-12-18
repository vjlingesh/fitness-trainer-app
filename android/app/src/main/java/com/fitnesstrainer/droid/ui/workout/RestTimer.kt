package com.fitnesstrainer.droid.ui.workout

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.layout
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.fitnesstrainer.droid.ui.theme.Shape
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.figure
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.text
import kotlinx.coroutines.delay

/**
 * Counts down the rest between sets. Started by logging a set.
 *
 * Hoisted state rather than a ViewModel: the whole thing is one integer and a running flag, and
 * the screen that owns it is the only thing that ever reads it.
 */
class RestTimerState(val length: Int = 90) {
    var remaining by mutableIntStateOf(0)
        private set
    var isRunning by mutableStateOf(false)
        private set

    fun start(seconds: Int = length) {
        remaining = seconds
        isRunning = true
    }

    fun stop() {
        isRunning = false
        remaining = 0
    }

    fun add(seconds: Int) {
        remaining = maxOf(0, remaining + seconds)
    }

    internal fun tick() {
        if (remaining <= 0) stop() else remaining -= 1
    }
}

@Composable
fun rememberRestTimer(length: Int = 90): RestTimerState {
    val timer = remember { RestTimerState(length) }
    // One coroutine for the life of the screen rather than one per start: a timer restarted
    // mid-countdown — which is what logging two sets quickly does — would otherwise leave the
    // first one ticking and the clock would run at double speed.
    LaunchedEffect(timer.isRunning) {
        while (timer.isRunning) {
            delay(1000)
            timer.tick()
        }
    }
    return timer
}

/** Floating rest clock. Big enough to read from the floor between sets. */
@Composable
fun RestTimerBar(timer: RestTimerState, modifier: Modifier = Modifier) {
    val nearlyDone = timer.remaining <= 10
    val fraction = if (timer.length > 0) timer.remaining.toFloat() / timer.length else 0f

    Row(
        modifier
            .fillMaxWidth()
            .padding(Space.lg)
            .background(MaterialTheme.colorScheme.surface, Shape.panel)
            .padding(horizontal = Space.lg, vertical = Space.md),
        horizontalArrangement = Arrangement.spacedBy(Space.lg),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            format(timer.remaining),
            style = figure(TextRole.Verdict, FontWeight.SemiBold),
            color = if (nearlyDone) {
                MaterialTheme.colorScheme.onSurface
            } else {
                MaterialTheme.colorScheme.onSurfaceVariant
            },
        )

        Box(
            Modifier
                .weight(1f)
                .height(6.dp)
                .clip(CircleShape)
                .background(MaterialTheme.colorScheme.surfaceVariant),
        ) {
            Box(
                Modifier
                    .fillMaxHeight()
                    .layout { measurable, constraints ->
                        val width = (constraints.maxWidth * fraction).toInt().coerceAtLeast(0)
                        val placeable = measurable.measure(
                            constraints.copy(minWidth = width, maxWidth = width),
                        )
                        layout(placeable.width, placeable.height) { placeable.place(0, 0) }
                    }
                    .background(MaterialTheme.colorScheme.primary, CircleShape),
            )
        }

        Text(
            "+30",
            style = text(TextRole.Callout, FontWeight.SemiBold),
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier
                .clip(Shape.control)
                .clickable { timer.add(30) }
                .padding(horizontal = Space.sm, vertical = Space.xs),
        )
        Text(
            "SKIP",
            style = text(TextRole.Tick, FontWeight.SemiBold),
            color = MaterialTheme.inkFaint,
            modifier = Modifier
                .clip(Shape.control)
                .clickable { timer.stop() }
                .padding(horizontal = Space.sm, vertical = Space.xs),
        )
    }
}

internal fun format(seconds: Int): String = "%d:%02d".format(seconds / 60, seconds % 60)
