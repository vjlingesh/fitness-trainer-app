package com.fitnesstrainer.droid.ui.theme

import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.InfiniteRepeatableSpec
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.SpringSpec
import androidx.compose.animation.core.TweenSpec
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween

/**
 * The four named animations, ported from the iOS `Theme`. They are tokens rather than
 * arbitrary springs because each encodes a decision: [sweep] is deliberately slower and looser
 * than [settle], [breath] is long enough to be felt rather than watched, and nothing that has
 * finished recovering ever uses [breath] at all.
 *
 * Material's own [androidx.compose.material3.MotionScheme] handles stock components; these
 * cover the app's own vocabulary, where the two apps have to agree.
 */
object Motion {
    /**
     * SwiftUI's `spring(response:dampingFraction:)` states the period; Compose states the
     * rate. For an undamped oscillator `response = 2*pi / sqrt(stiffness)`, so inverting gives
     * `stiffness = (2*pi / response)^2`. Pinned by `MotionTest` because getting it wrong
     * produces motion with the right feel and the wrong speed.
     */
    fun stiffnessFor(response: Float): Float {
        val omega = (2.0 * Math.PI) / response
        return (omega * omega).toFloat()
    }

    // The iOS values, kept as constants so the relationships between them stay assertable.
    const val SETTLE_RESPONSE = 0.32f
    const val SETTLE_DAMPING = 0.86f
    const val SWEEP_RESPONSE = 0.55f
    const val SWEEP_DAMPING = 0.82f

    const val DRAW_MILLIS = 650
    const val BREATH_MILLIS = 2600

    /** A control resolving after a tap. iOS: `spring(response: 0.32, dampingFraction: 0.86)`. */
    val settle: SpringSpec<Float> = spring(
        dampingRatio = SETTLE_DAMPING,
        stiffness = stiffnessFor(SETTLE_RESPONSE),
    )

    /** The colour equivalent of [settle], for `animateColorAsState`. */
    val settleColor: SpringSpec<androidx.compose.ui.graphics.Color> = spring(
        dampingRatio = SETTLE_DAMPING,
        stiffness = stiffnessFor(SETTLE_RESPONSE),
    )

    /**
     * A muscle filling to its heat on entry. Slower and looser than [settle] because it runs
     * staggered down the figure and wants to read as a sweep rather than a snap.
     * iOS: `spring(response: 0.55, dampingFraction: 0.82)`.
     */
    val sweep: SpringSpec<Float> = spring(
        dampingRatio = SWEEP_DAMPING,
        stiffness = stiffnessFor(SWEEP_RESPONSE),
    )

    /**
     * The body map's outline drawing itself on entry — an instrument tracing its scale before
     * it reports a reading. iOS: `easeOut(duration: 0.65)`.
     */
    val draw: TweenSpec<Float> = tween(
        durationMillis = DRAW_MILLIS,
        easing = LinearOutSlowInEasing,
    )

    /**
     * The breath under a group that still owes recovery. Long enough to be felt rather than
     * watched; nothing recovered ever uses it. iOS: `easeInOut(duration: 2.6)`.
     */
    val breath: InfiniteRepeatableSpec<Float> = infiniteRepeatable(
        animation = tween(durationMillis = BREATH_MILLIS, easing = FastOutSlowInEasing),
        repeatMode = RepeatMode.Reverse,
    )
}
