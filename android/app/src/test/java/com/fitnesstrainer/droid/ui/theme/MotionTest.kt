package com.fitnesstrainer.droid.ui.theme

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The named animations are ported from iOS, where they encode decisions rather than taste.
 * SwiftUI states a spring as a *period* (`response`) and Compose as a *rate* (`stiffness`),
 * so the conversion is the part worth pinning: getting it wrong silently produces motion that
 * is right in feel but wrong in speed, which nobody notices until the two apps sit side by
 * side.
 */
class MotionTest {
    @Test
    fun `response converts to stiffness by the square of two pi over the period`() {
        // stiffness = (2*pi / response)^2
        assertEquals(385.5f, Motion.stiffnessFor(0.32f), 1f)
        assertEquals(130.5f, Motion.stiffnessFor(0.55f), 1f)
    }

    @Test
    fun `a shorter response is a stiffer spring`() {
        assertTrue(Motion.stiffnessFor(0.32f) > Motion.stiffnessFor(0.55f))
    }

    @Test
    fun `sweep is slower and looser than settle`() {
        // It runs staggered down the body figure and has to read as a sweep, not a snap.
        assertTrue(Motion.SWEEP_RESPONSE > Motion.SETTLE_RESPONSE)
        assertTrue(Motion.SWEEP_DAMPING < Motion.SETTLE_DAMPING)
    }

    @Test
    fun `the durations match the iOS ones`() {
        assertEquals(650, Motion.DRAW_MILLIS)
        assertEquals(2600, Motion.BREATH_MILLIS)
    }

    /**
     * The specs must actually be built from the constants above.
     *
     * Without this, `spring(dampingRatio = 0.86f, stiffness = 0.32f)` — passing the *period*
     * where the rate belongs, which is precisely the mistake the conversion exists to prevent
     * — passes every other test in this class green.
     */
    @Test
    fun `settle and sweep are built from the conversion, not from the raw response`() {
        assertEquals(Motion.stiffnessFor(Motion.SETTLE_RESPONSE), Motion.settle.stiffness, 0.01f)
        assertEquals(Motion.SETTLE_DAMPING, Motion.settle.dampingRatio, 0.001f)
        assertEquals(Motion.stiffnessFor(Motion.SWEEP_RESPONSE), Motion.sweep.stiffness, 0.01f)
        assertEquals(Motion.SWEEP_DAMPING, Motion.sweep.dampingRatio, 0.001f)
    }

    /** The copy-paste most likely to drift away from [Motion.settle]. */
    @Test
    fun `the colour spec matches the float one it mirrors`() {
        assertEquals(Motion.settle.stiffness, Motion.settleColor.stiffness, 0.01f)
        assertEquals(Motion.settle.dampingRatio, Motion.settleColor.dampingRatio, 0.001f)
    }

    @Test
    fun `draw carries the duration it documents`() {
        assertEquals(Motion.DRAW_MILLIS, Motion.draw.durationMillis)
    }
}
