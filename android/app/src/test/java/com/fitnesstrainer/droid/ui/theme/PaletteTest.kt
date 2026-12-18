package com.fitnesstrainer.droid.ui.theme

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The palette's rules, not its taste. Each of these encodes a decision from
 * `2026-08-28-android-design-system-design.md` that a later edit could quietly undo.
 */
class PaletteTest {
    /** Hue in degrees, saturation and value in 0..1, from a 0xAARRGGBB literal. */
    private fun hsv(argb: Long): Triple<Float, Float, Float> {
        val r = ((argb shr 16) and 0xFF).toFloat() / 255f
        val g = ((argb shr 8) and 0xFF).toFloat() / 255f
        val b = (argb and 0xFF).toFloat() / 255f
        val max = maxOf(r, g, b)
        val min = minOf(r, g, b)
        val delta = max - min
        val hue = when {
            delta == 0f -> 0f
            max == r -> 60f * (((g - b) / delta) % 6f)
            max == g -> 60f * (((b - r) / delta) + 2f)
            else -> 60f * (((r - g) / delta) + 4f)
        }.let { if (it < 0f) it + 360f else it }
        val sat = if (max == 0f) 0f else delta / max
        return Triple(hue, sat, max)
    }

    /**
     * Enumerated reflectively rather than listed by hand. A hand-maintained list can only fail
     * for tokens somebody remembered to add to it, which means a new saturated token would
     * sail through the very tests written to forbid one.
     */
    private val neutrals: Map<String, Long> =
        Palette::class.java.declaredFields
            .filter { it.type == java.lang.Long.TYPE && it.name != "ACCENT" }
            .associate { field ->
                field.isAccessible = true
                field.name to field.getLong(Palette)
            }

    @Test
    fun `the reflective sweep actually finds the tokens`() {
        // If this ever collapses to zero — a refactor to non-const vals, say — every invariant
        // below would pass vacuously.
        assertTrue("expected the palette's hex constants, found ${neutrals.keys}", neutrals.size >= 14)
        assertTrue("CANVAS_DARK" in neutrals.keys)
        assertTrue("DONE_LIGHT" in neutrals.keys)
    }

    @Test
    fun `every neutral sits on the accent hue, never blue`() {
        for ((name, value) in neutrals) {
            val (hue, sat, _) = hsv(value)
            // A near-grey's hue is numerically unstable, so only judge it once there is
            // enough chroma for the hue to mean anything.
            if (sat < 0.02f) continue
            assertTrue(
                "$name has hue $hue; every neutral must sit near the accent's 12.6 degrees",
                hue in 0f..30f,
            )
        }
    }

    @Test
    fun `the accent is the only saturated colour`() {
        val (_, accentSat, _) = hsv(Palette.ACCENT)
        assertTrue("the accent should be strongly chromatic", accentSat > 0.6f)
        for ((name, value) in neutrals) {
            val (_, sat, _) = hsv(value)
            assertTrue("$name at saturation $sat rivals the accent", sat < 0.35f)
        }
    }

    @Test
    fun `done is warm graphite, under the ceiling that keeps it from rivalling the accent`() {
        val (darkHue, darkSat, _) = hsv(Palette.DONE_DARK)
        val (lightHue, lightSat, _) = hsv(Palette.DONE_LIGHT)
        // Warmer than the iOS token (0.05 / 0.10) on purpose, but nowhere near the oxide.
        assertTrue("done dark saturation $darkSat should be warm", darkSat > 0.08f)
        assertTrue("done dark saturation $darkSat exceeds the 0.35 ceiling", darkSat < 0.35f)
        assertTrue("done light saturation $lightSat should be warm", lightSat > 0.08f)
        assertTrue("done light saturation $lightSat exceeds the 0.35 ceiling", lightSat < 0.35f)
        assertTrue(darkHue in 0f..30f)
        assertTrue(lightHue in 0f..30f)
    }

    @Test
    fun `the exact tokens the spec fixed`() {
        assertEquals(0xFFC75638L, Palette.ACCENT)
        assertEquals(0xFF161414L, Palette.CANVAS_DARK)
        assertEquals(0xFFE0C8C1L, Palette.DONE_DARK)
        assertEquals(0xFF4C3F3CL, Palette.DONE_LIGHT)
    }
}
