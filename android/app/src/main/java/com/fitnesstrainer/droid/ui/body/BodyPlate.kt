package com.fitnesstrainer.droid.ui.body

import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathMeasure
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.fitnesstrainer.droid.ui.theme.LocalIsDark
import com.fitnesstrainer.droid.ui.theme.Motion
import com.fitnesstrainer.droid.ui.theme.Palette
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.heat
import com.fitnesstrainer.droid.ui.theme.labelStyle
import kotlin.math.roundToInt

/**
 * One anatomy plate — front or back — with its muscles filled to their heat.
 *
 * The entry is a single gesture: the silhouette traces itself, then the muscles fill head to
 * foot. That is why the outline is drawn rather than stamped, and why the delays come from
 * where a muscle sits on the figure rather than from its position in the layout array.
 *
 * Fill is outstanding recovery, so a hot muscle is one to leave alone and a cold one is ready.
 */
@Composable
fun ColumnScope.BodyPlate(
    regions: List<BodyRegion>,
    heatByGroup: Map<String, Double>,
    caption: String,
    revealed: Boolean,
    reduceMotion: Boolean,
    selectedId: String?,
    onSelect: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val delays = remember(regions) { sweepDelays(regions) }
    val haptics = LocalHapticFeedback.current
    // Read here rather than inside drawBehind: a draw lambda is not a composable scope, which
    // is why `heat` takes the flag explicitly instead of asking the theme itself.
    val dark = LocalIsDark.current

    // The outline's trace, and the clock the muscle fills run against. One float; PathMeasure
    // turns it into a partial path each frame, which is what Compose has instead of SwiftUI's
    // Shape.trim.
    val progress by animateFloatAsState(
        targetValue = if (revealed || reduceMotion) 1f else 0f,
        animationSpec = if (reduceMotion) tween(0) else tween(durationMillis = 1400),
        label = "plateReveal",
    )

    // One breath phase shared by every muscle on the plate, so they rise and fall together
    // rather than shimmering independently. Amplitude is per-muscle and comes from its heat,
    // so a recovered group multiplies this by zero and is genuinely still.
    val breathPhase = if (reduceMotion) {
        1f
    } else {
        val transition = rememberInfiniteTransition(label = "breath")
        val phase by transition.animateFloat(
            initialValue = 1f,
            targetValue = 0f,
            animationSpec = Motion.breath,
            label = "breathPhase",
        )
        phase
    }

    val description = remember(regions, heatByGroup) {
        regions.joinToString(". ") { region ->
            val percent = ((1.0 - (heatByGroup[region.id] ?: 0.0)) * 100).roundToInt()
            "${region.id.replace('_', ' ')}, $percent per cent recovered"
        }
    }

    Column(
        modifier,
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(Space.sm),
    ) {
        Box(
            Modifier
                .weight(1f)
                .fillMaxWidth()
                .semantics { contentDescription = "$caption view. $description" }
                .pointerInput(regions) {
                    detectTapGestures { tap ->
                        val nx = tap.x / size.width
                        val ny = tap.y / size.height
                        val hit = regions.firstOrNull { region ->
                            pointInPolygon(nx, ny, region.points) ||
                                (region.mirrored && pointInPolygon(1f - nx, ny, region.points))
                        }
                        if (hit != null) {
                            haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                            onSelect(hit.id)
                        }
                    }
                }
                .drawBehind {
                    // Captured, because inside the buildList below `size` would resolve to the
                    // list's own count rather than to the DrawScope's canvas.
                    val w = size.width
                    val h = size.height
                    val outline = BodyLayout.silhouette(w, h)

                    // The body sits back; the muscles are the figure's detail.
                    drawPath(outline, Palette.inert, alpha = 0.30f * progress)

                    // Traced rather than stamped, so the entry reads as one gesture. The
                    // outline finishes drawing in the first third, which is what the muscle
                    // delays are measured against.
                    val traced = (progress / 0.34f).coerceIn(0f, 1f)
                    if (traced > 0.001f) {
                        val measure = PathMeasure()
                        measure.setPath(outline, forceClosed = true)
                        val segment = Path()
                        measure.getSegment(0f, measure.length * traced, segment, true)
                        drawPath(segment, Palette.rule, style = Stroke(width = 1.dp.toPx()))
                    }

                    for (region in regions) {
                        val value = (heatByGroup[region.id] ?: 0.0).toFloat()
                        val delay = (delays[region.id] ?: 0.0).toFloat()
                        // Each muscle's own share of the sweep: nothing until its delay has
                        // passed, then a fifth of the timeline to fill.
                        val fill = ((progress - delay) / 0.20f).coerceIn(0f, 1f)
                        val shown = value * fill
                        val amplitude = breath(shown.toDouble()).toFloat()
                        val alpha = 1f - amplitude * (1f - breathPhase)
                        val selected = region.id == selectedId
                        val stroke = Stroke(width = (if (selected) 1.6f else 0.8f).dp.toPx())
                        val edge = if (selected) Palette.ink else Palette.rule

                        val paths = if (region.mirrored) {
                            listOf(
                                BodyLayout.regionPath(region, false, w, h),
                                BodyLayout.regionPath(region, true, w, h),
                            )
                        } else {
                            listOf(BodyLayout.regionPath(region, false, w, h))
                        }
                        for (path in paths) {
                            drawPath(path, heat(shown, dark), alpha = alpha)
                            drawPath(path, edge, style = stroke, alpha = traced)
                        }
                    }
                },
        )

        Text(caption.uppercase(), style = labelStyle())
    }
}
