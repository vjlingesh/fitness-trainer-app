package com.fitnesstrainer.droid.ui.theme

import androidx.compose.ui.graphics.toArgb
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The heat ramp's behaviour, as opposed to the palette's constants.
 *
 * `PaletteTest` asserts the tokens; this asserts the one function that turns a number into a
 * colour, which is where every decision the ramp encodes actually lives. Without these the
 * squared exponent could be flattened to linear and every other test would still pass.
 */
class HeatRampTest {
    private fun saturationOf(argb: Int): Float {
        val r = ((argb shr 16) and 0xFF) / 255f
        val g = ((argb shr 8) and 0xFF) / 255f
        val b = (argb and 0xFF) / 255f
        val max = maxOf(r, g, b)
        val min = minOf(r, g, b)
        return if (max == 0f) 0f else (max - min) / max
    }

    @Test
    fun `cold is continuous with inert, so nothing jumps as a group finishes recovering`() {
        assertEquals(Palette.inert.toArgb(), heat(0f, dark = true).toArgb())
        assertEquals(Palette.inertLight.toArgb(), heat(0f, dark = false).toArgb())
        // Just above the cutoff the ramp is computed rather than short-circuited, and it has
        // to land in the same place or a barely-warm group flickers.
        assertEquals(Palette.inert.toArgb(), heat(0.0011f, dark = true).toArgb())
    }

    @Test
    fun `saturation rises with t squared, so a nearly-recovered group reads cold`() {
        // The decision this ramp exists for. Under a linear ramp a group at 0.3 heat would sit
        // near a third of full chroma and read as orange against the warm canvas; squared, it
        // is under a sixth. Asserting concavity rather than exact values so a retune of the
        // endpoints doesn't fail this, but a flattening does.
        val third = saturationOf(heat(0.3f, dark = true).toArgb())
        val full = saturationOf(heat(1f, dark = true).toArgb())
        assertTrue(
            "saturation at t=0.3 was $third against $full at t=1; the ramp has gone linear",
            third < 0.20f * full,
        )
        assertTrue("the ramp must still be monotonic", third > 0f)
    }

    /**
     * Brightness is strictly monotonic; saturation is monotonic only within the tolerance that
     * 8-bit quantisation allows.
     *
     * At the cold end the ramp is deliberately almost neutral, and a colour that near-neutral
     * has only a handful of levels between its channels — nominal saturation rises from 0.085
     * to 0.092 across the first tenth of the ramp while the rounded channels move it from
     * 0.089 to 0.086. That dip is the 8-bit grid, not the curve, and asserting strict
     * monotonicity on the measured value tests the rounding rather than the design.
     */
    @Test
    fun `brightness rises strictly and saturation never falls beyond rounding`() {
        val quantisation = 1f / 56f // one level at the ramp's darkest computed value
        var previousSat = -1f
        var previousValue = -1f
        for (step in 0..10) {
            val t = step / 10f
            val argb = heat(t, dark = true).toArgb()
            val sat = saturationOf(argb)
            val value = maxOf(
                ((argb shr 16) and 0xFF),
                ((argb shr 8) and 0xFF),
                (argb and 0xFF),
            ) / 255f
            assertTrue(
                "saturation fell from $previousSat to $sat at t=$t, beyond rounding",
                sat >= previousSat - quantisation,
            )
            assertTrue("brightness dipped at t=$t", value >= previousValue)
            previousSat = sat
            previousValue = value
        }
    }

    @Test
    fun `the cold end is near-neutral, so a recovered group is not a dim brick`() {
        // The invariant the squared exponent buys, stated directly: the bottom of the ramp
        // carries essentially no chroma.
        assertTrue(saturationOf(heat(0.1f, dark = true).toArgb()) < 0.12f)
        assertTrue(saturationOf(heat(0.1f, dark = false).toArgb()) < 0.08f)
    }

    @Test
    fun `the hot end is pinned, including the places it does not match the accent`() {
        // Both ramps are ported from iOS, where they were tuned by eye against the dark canvas
        // rather than solved to land on the accent. Dark ends a few percent over-saturated;
        // light ends materially darker. Pinned so that changing either is a decision someone
        // makes, rather than a drift nobody notices.
        assertEquals(0xFFC74C2B.toInt(), heat(1f, dark = true).toArgb())
        assertEquals(0xFFAD4326.toInt(), heat(1f, dark = false).toArgb())
    }

    @Test
    fun `out-of-range and NaN inputs are clamped rather than thrown`() {
        // heat is public, takes a Float, and its callers convert from Double. Color.hsv throws
        // on NaN, and coerceIn passes NaN straight through.
        assertEquals(Palette.inert.toArgb(), heat(Float.NaN, dark = true).toArgb())
        assertEquals(Palette.inert.toArgb(), heat(-1f, dark = true).toArgb())
        assertEquals(heat(1f, dark = true).toArgb(), heat(4f, dark = true).toArgb())
    }
}
