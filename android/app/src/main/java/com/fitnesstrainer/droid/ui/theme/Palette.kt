package com.fitnesstrainer.droid.ui.theme

import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.ui.graphics.Color

/**
 * Colour. One chromatic value in the whole app — [accent], the oxide — and it means exactly
 * two things: **heat** (a muscle group trained hard and recently) and **deficit** (work owed).
 * Nothing else may reach for it: not chrome, not selection, not primary actions, not errors.
 * Every one of those turns a signal colour into decoration, at which point the body map stops
 * carrying information. Use [done] for actions and affirmation, [ink] for emphasis.
 *
 * Every neutral is derived from the accent's own hue rather than being flat grey, so light and
 * dark stay related and the oxide reads as the warmest thing in a warm room rather than as a
 * foreign object on a cold one. Rounding to 8-bit channels lands them between 0 and 18 degrees
 * — a near-grey has almost no chroma for a hue to live in — and the invariant `PaletteTest`
 * actually holds is that band, not the exact 12.6. The palette this replaced put every neutral
 * at hue 210 while documenting itself as mirroring iOS; it did not.
 *
 * Hexes are `const` so `PaletteTest` can assert the rules on readable numbers.
 */
object Palette {
    /** Oxide red. Heat and deficit. Nothing else, ever. */
    const val ACCENT = 0xFFC75638L

    const val CANVAS_DARK = 0xFF161414L
    const val CANVAS_LIGHT = 0xFFF9F5F4L

    const val SURFACE_DARK = 0xFF252323L
    const val SURFACE_LIGHT = 0xFFFFFFFFL

    /**
     * The 3D body map's ground, in both themes — the two ends of a vignette rather than one flat
     * fill. See `BodyMeshView`: the map renders its dark treatment in light mode too, and a single
     * dark rectangle on a pale canvas reads as a hole punched in the screen. Lit from behind the
     * figure and falling off to the corners, it reads as a plate the body sits on, which is what
     * the light itself does — [STAGE_LIT] sits where the headlight is.
     *
     * Both are on the accent hue under the saturation ceiling like every other neutral, and
     * [STAGE_EDGE] is deliberately below [CANVAS_DARK]: in dark mode the plate has to stay
     * distinguishable from the screen it sits on without gaining an outline.
     */
    const val STAGE_LIT = 0xFF2B2624L
    const val STAGE_EDGE = 0xFF120F0EL

    /** Hairline rules and tick marks. */
    const val RULE_DARK = 0xFF474240L
    const val RULE_LIGHT = 0xFFDBD3D0L

    /** The empty half of a meter, and a fully recovered muscle. */
    const val INERT_DARK = 0xFF383433L
    const val INERT_LIGHT = 0xFFE8E2E0L

    const val INK_DARK = 0xFFF7F0EDL
    const val INK_LIGHT = 0xFF1F1B1AL

    /**
     * The two quiet weights, re-spaced together in one pass rather than nudged one at a time.
     * `inkFaint` measured 2.39:1 in light and 3.71:1 in dark — under AA on both grounds, while
     * carrying `RetimeSheet`'s explanatory paragraph, `PlanError`'s cause line and every
     * `TickRow` detail line, none of which is decorative. The smallest light value that clears
     * 4.5:1 is `0xFF756E6C`, which is `inkMuted`'s *old* value to within a channel: fixing
     * faint alone would have collapsed two weights of quiet into one, so muted moved down to
     * make room. Light now reads 15.8 / 7.9 / 4.6 on the canvas where it read 15.8 / 4.7 / 2.4.
     *
     * All four still sit on the accent hue under the 0.35 saturation ceiling, so the rules
     * `PaletteTest` holds are untouched. `ContrastTest` is what pins the luminance, and it
     * checks the surface as well as the canvas — the two grounds are far enough apart that
     * clearing one says nothing about the other, and which of them is the hostile one flips
     * with the theme.
     */
    const val INK_MUTED_DARK = 0xFFA8A09EL
    const val INK_MUTED_LIGHT = 0xFF524B49L

    const val INK_FAINT_DARK = 0xFF948D8BL
    const val INK_FAINT_LIGHT = 0xFF756E6CL

    /**
     * Completion and primary action. Graphite rather than green: a second signal colour would
     * dilute the accent, and the green this replaced was doing exactly that.
     *
     * Warmer than the iOS token (saturation 0.14 / 0.22 against its 0.05 / 0.10) — the one
     * place the two apps deliberately differ, so a filled button reads warm rather than
     * austere. The ceiling is 0.35; past it this becomes a rival accent and the map stops
     * reading. `PaletteTest` holds that line.
     */
    const val DONE_DARK = 0xFFE0C8C1L
    const val DONE_LIGHT = 0xFF4C3F3CL

    val accent = Color(ACCENT)

    val canvas = Color(CANVAS_DARK)
    val canvasLight = Color(CANVAS_LIGHT)
    val surface = Color(SURFACE_DARK)
    val surfaceLight = Color(SURFACE_LIGHT)
    val stageLit = Color(STAGE_LIT)
    val stageEdge = Color(STAGE_EDGE)
    val rule = Color(RULE_DARK)
    val ruleLight = Color(RULE_LIGHT)
    val inert = Color(INERT_DARK)
    val inertLight = Color(INERT_LIGHT)
    val ink = Color(INK_DARK)
    val inkLight = Color(INK_LIGHT)
    val inkMuted = Color(INK_MUTED_DARK)
    val inkMutedLight = Color(INK_MUTED_LIGHT)
    val inkFaint = Color(INK_FAINT_DARK)
    val inkFaintLight = Color(INK_FAINT_LIGHT)
    val done = Color(DONE_DARK)
    val doneLight = Color(DONE_LIGHT)

    /** The hue every colour above is built from, in degrees. */
    const val HUE = 12.6f
}

/**
 * Recovery debt as colour: full the hour a group was loaded, zero once its own recovery window
 * has passed. Cold means "train this".
 *
 * **Saturation rises with `t` squared, and that exponent is load-bearing.** A linear ramp
 * painted a group at 0.14 heat — all but recovered — in a dim oxide brick, and against a warm
 * near-black canvas a nearly-cold muscle read as orange. The map looked like nothing ever
 * cooled while the numbers underneath were correct. Squared, the bottom third of the ramp is
 * effectively neutral and the oxide only appears when a group genuinely still owes recovery.
 * Keep the cold end at or near zero saturation if these are ever retuned, and keep `heat(0f)`
 * continuous with [Palette.inert].
 *
 * Interpolated in HSV rather than by lerping RGB channels, which is what the previous
 * implementation did and is why its midtones went muddy.
 *
 * [dark] has no default on purpose. A default that is correct half the time is worse than a
 * required argument: the one call site that existed took it and painted dark-mode plates onto
 * a light-mode screen. Composables should call [heatColor], which reads the theme itself; this
 * stays pure so the tests can drive both ramps without a composition.
 *
 * **The hot end is not the accent, and that is inherited rather than chosen.** `heat(1f)` is
 * `0xFFC74C2B` in dark and `0xFFAD4326` in light, against an accent of `0xFFC75638` — the dark
 * end is a few percent over-saturated and the light end is materially darker. Both ramps are
 * faithful ports of the iOS curves, which were tuned by eye against the dark canvas rather
 * than solved for the endpoint. `PaletteTest` pins the current values so a retune is a
 * decision rather than a drift.
 */
fun heat(t: Float, dark: Boolean): Color {
    // coerceIn passes NaN straight through and Color.hsv throws on it. Nothing can reach here
    // with one today, but this is public, takes a Float, and its callers convert from Double.
    val clamped = if (t.isNaN()) 0f else t.coerceIn(0f, 1f)
    if (clamped <= 0.001f) return if (dark) Palette.inert else Palette.inertLight
    val chroma = clamped * clamped
    return if (dark) {
        Color.hsv(Palette.HUE, 0.085f + 0.70f * chroma, 0.22f + 0.56f * clamped)
    } else {
        Color.hsv(Palette.HUE, 0.03f + 0.75f * chroma, 0.91f - 0.23f * clamped)
    }
}

/** [heat] for the theme currently in force. What a screen should call. */
@Composable
@ReadOnlyComposable
fun heatColor(t: Float): Color = heat(t, LocalIsDark.current)
