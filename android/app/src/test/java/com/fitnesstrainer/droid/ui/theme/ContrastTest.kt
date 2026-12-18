package com.fitnesstrainer.droid.ui.theme

import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * WCAG 2.1 contrast, which is the one property of this palette no other test can see.
 * `PaletteTest` pins hue and saturation — both orthogonal to luminance — so a token could
 * satisfy the accent rule perfectly and still be invisible. `inkFaint` did: 2.39:1 in light,
 * carrying `RetimeSheet`'s explanatory paragraph and every `TickRow` detail line.
 *
 * **Every token is checked against both grounds, not just the canvas.** A screen paints
 * `background` and a sheet or card paints `surface`, and in dark the two are far enough apart
 * (0x161414 against 0x252323) that clearing one says nothing about the other — the light
 * canvas is the *dimmer* ground and the dark surface is the *brighter* one, so which ground is
 * hostile flips with the theme. A value tuned against the canvas alone lands short on the
 * surface by a tenth or so, which is exactly close enough to look fine and still fail.
 */
class ContrastTest {
    /** sRGB relative luminance, WCAG 2.1 § 1.4.3, from a 0xAARRGGBB literal. */
    private fun luminance(argb: Long): Double {
        fun channel(c: Long): Double {
            val v = c.toDouble() / 255.0
            return if (v <= 0.03928) v / 12.92 else Math.pow((v + 0.055) / 1.055, 2.4)
        }
        val r = channel((argb shr 16) and 0xFF)
        val g = channel((argb shr 8) and 0xFF)
        val b = channel(argb and 0xFF)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    private fun ratio(foreground: Long, background: Long): Double {
        val a = luminance(foreground)
        val b = luminance(background)
        return (maxOf(a, b) + 0.05) / (minOf(a, b) + 0.05)
    }

    private fun assertReadable(name: String, token: Long, ground: Long, groundName: String, floor: Double) {
        val measured = ratio(token, ground)
        assertTrue(
            "$name on $groundName measures %.2f:1, under the %.1f:1 floor".format(measured, floor),
            measured >= floor,
        )
    }

    /** Text tokens, against the canvas and the surface of their own theme. AA normal text. */
    @Test
    fun `every ink weight clears AA on both grounds, in both themes`() {
        val dark = listOf(
            "inkDark" to Palette.INK_DARK,
            "inkMutedDark" to Palette.INK_MUTED_DARK,
            "inkFaintDark" to Palette.INK_FAINT_DARK,
        )
        val light = listOf(
            "inkLight" to Palette.INK_LIGHT,
            "inkMutedLight" to Palette.INK_MUTED_LIGHT,
            "inkFaintLight" to Palette.INK_FAINT_LIGHT,
        )
        for ((name, token) in dark) {
            assertReadable(name, token, Palette.CANVAS_DARK, "the dark canvas", 4.5)
            assertReadable(name, token, Palette.SURFACE_DARK, "the dark surface", 4.5)
        }
        for ((name, token) in light) {
            assertReadable(name, token, Palette.CANVAS_LIGHT, "the light canvas", 4.5)
            assertReadable(name, token, Palette.SURFACE_LIGHT, "the light surface", 4.5)
        }
    }

    /** `done` is the primary action's fill and carries text as `onPrimary`'s counterpart. */
    @Test
    fun `done clears AA on both grounds, in both themes`() {
        assertReadable("doneDark", Palette.DONE_DARK, Palette.CANVAS_DARK, "the dark canvas", 4.5)
        assertReadable("doneDark", Palette.DONE_DARK, Palette.SURFACE_DARK, "the dark surface", 4.5)
        assertReadable("doneLight", Palette.DONE_LIGHT, Palette.CANVAS_LIGHT, "the light canvas", 4.5)
        assertReadable("doneLight", Palette.DONE_LIGHT, Palette.SURFACE_LIGHT, "the light surface", 4.5)
    }

    /**
     * The accent gets the 3:1 large-text floor and nothing more, because it is the heat ramp's
     * endpoint before it is a text colour — moving it to clear 4.5 would retune the map. The
     * only prose it is allowed to carry is a note or a figure at Caption weight or heavier, and
     * the accent rule keeps that to deficit. Anything smaller belongs on ink.
     */
    @Test
    fun `the accent clears the large-text floor on both grounds`() {
        assertReadable("accent", Palette.ACCENT, Palette.CANVAS_DARK, "the dark canvas", 3.0)
        assertReadable("accent", Palette.ACCENT, Palette.SURFACE_DARK, "the dark surface", 3.0)
        assertReadable("accent", Palette.ACCENT, Palette.CANVAS_LIGHT, "the light canvas", 3.0)
        assertReadable("accent", Palette.ACCENT, Palette.SURFACE_LIGHT, "the light surface", 3.0)
    }

    /**
     * Three weights of quiet only work if they are still three. The smallest change that
     * clears 4.5 for `inkFaintLight` lands on `inkMutedLight`'s old value, which would collapse
     * two roles into one — so the ladder was re-spaced rather than nudged, and this is what
     * says so.
     */
    @Test
    fun `the ink ladder stays three separable weights`() {
        val darkStep = ratio(Palette.INK_DARK, Palette.CANVAS_DARK) / ratio(Palette.INK_MUTED_DARK, Palette.CANVAS_DARK)
        val darkStep2 =
            ratio(Palette.INK_MUTED_DARK, Palette.CANVAS_DARK) / ratio(Palette.INK_FAINT_DARK, Palette.CANVAS_DARK)
        val lightStep =
            ratio(Palette.INK_LIGHT, Palette.CANVAS_LIGHT) / ratio(Palette.INK_MUTED_LIGHT, Palette.CANVAS_LIGHT)
        val lightStep2 =
            ratio(Palette.INK_MUTED_LIGHT, Palette.CANVAS_LIGHT) / ratio(Palette.INK_FAINT_LIGHT, Palette.CANVAS_LIGHT)
        val steps = mapOf(
            "ink→muted dark" to darkStep,
            "muted→faint dark" to darkStep2,
            "ink→muted light" to lightStep,
            "muted→faint light" to lightStep2,
        )
        for ((name, step) in steps) {
            assertTrue("$name is a step of %.2f; the weights have collapsed".format(step), step > 1.2)
        }
    }
}
