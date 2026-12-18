package com.fitnesstrainer.droid.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color

/**
 * Whether the dark palette is in force.
 *
 * [isSystemInDarkTheme] answers a different question — what the *device* is set to — and the
 * two diverge the moment anything passes `TrainerTheme(darkTheme = …)` explicitly, which a
 * preview does by definition. Reading the system directly gave a light scheme with dark-mode
 * faint ink: near-invisible text, and invisible in review because the only caller today uses
 * the default.
 */
val LocalIsDark = staticCompositionLocalOf { true }

/**
 * Material 3 Expressive, with the colour scheme fixed rather than derived from the wallpaper.
 *
 * **No dynamic colour, deliberately.** The oxide accent means heat and deficit; that is what
 * makes the body map legible, since a group still owing recovery is the only warm thing on
 * the screen. Wallpaper-derived chroma puts an arbitrary hue at arbitrary saturation next to
 * that map every time the user changes their background — the numbers would stay correct and
 * the map would stop communicating. Expressiveness comes from motion, shape and type instead,
 * which is the part that read as dated anyway.
 *
 * **`MotionScheme` is not wired in, because it cannot be.** `androidx.compose.material3`
 * 1.4.0 ships the type and the `MaterialTheme` overload that takes it, but both are `internal`
 * — present in the artifact, absent from the public API, and slated to open up in 1.5.0. It
 * would only have restyled stock Material components anyway, of which this app draws very few;
 * the vocabulary in `ui/components/` animates with the tokens in [Motion], which are the ported
 * iOS decisions and are not going to change when the Material one lands.
 *
 * **Every slot is set, including the ones nothing reads yet.** An unset slot keeps Material's
 * stock value, which is purple — and the `*Fixed` family and `surfaceDim`/`surfaceBright` are
 * saturated purples and pinks sitting in a scheme whose entire rule is that the only saturated
 * colour is the oxide. Nothing in 1.4.0 reaches for them today, so this is latent rather than
 * visible, but "no component currently reads it" is a fact about this version of Material, not
 * a property of the design.
 *
 * `error` carries the accent because it is the only slot M3 offers for a warning colour, and
 * nothing in this app renders a Material error surface. If something ever does, give it `ink`
 * rather than letting the oxide leak into chrome.
 */
private val Dark = darkColorScheme(
    primary = Palette.done,
    onPrimary = Palette.canvas,
    primaryContainer = Palette.inert,
    onPrimaryContainer = Palette.ink,
    inversePrimary = Palette.doneLight,
    secondary = Palette.inkMuted,
    onSecondary = Palette.canvas,
    secondaryContainer = Palette.inert,
    onSecondaryContainer = Palette.ink,
    tertiary = Palette.inkMuted,
    onTertiary = Palette.canvas,
    tertiaryContainer = Palette.inert,
    onTertiaryContainer = Palette.ink,
    background = Palette.canvas,
    onBackground = Palette.ink,
    surface = Palette.surface,
    onSurface = Palette.ink,
    surfaceVariant = Palette.inert,
    onSurfaceVariant = Palette.inkMuted,
    surfaceTint = Color.Transparent,
    inverseSurface = Palette.inkLight,
    inverseOnSurface = Palette.canvasLight,
    error = Palette.accent,
    onError = Palette.canvas,
    errorContainer = Palette.inert,
    onErrorContainer = Palette.ink,
    outline = Palette.rule,
    outlineVariant = Palette.rule,
    surfaceBright = Palette.inert,
    surfaceDim = Palette.canvas,
    surfaceContainerLowest = Palette.canvas,
    surfaceContainerLow = Palette.canvas,
    surfaceContainer = Palette.surface,
    surfaceContainerHigh = Palette.surface,
    surfaceContainerHighest = Palette.inert,
    primaryFixed = Palette.inert,
    primaryFixedDim = Palette.inert,
    onPrimaryFixed = Palette.ink,
    onPrimaryFixedVariant = Palette.inkMuted,
    secondaryFixed = Palette.inert,
    secondaryFixedDim = Palette.inert,
    onSecondaryFixed = Palette.ink,
    onSecondaryFixedVariant = Palette.inkMuted,
    tertiaryFixed = Palette.inert,
    tertiaryFixedDim = Palette.inert,
    onTertiaryFixed = Palette.ink,
    onTertiaryFixedVariant = Palette.inkMuted,
)

private val Light = lightColorScheme(
    primary = Palette.doneLight,
    onPrimary = Palette.canvasLight,
    primaryContainer = Palette.inertLight,
    onPrimaryContainer = Palette.inkLight,
    inversePrimary = Palette.done,
    secondary = Palette.inkMutedLight,
    onSecondary = Palette.canvasLight,
    secondaryContainer = Palette.inertLight,
    onSecondaryContainer = Palette.inkLight,
    tertiary = Palette.inkMutedLight,
    onTertiary = Palette.canvasLight,
    tertiaryContainer = Palette.inertLight,
    onTertiaryContainer = Palette.inkLight,
    background = Palette.canvasLight,
    onBackground = Palette.inkLight,
    surface = Palette.surfaceLight,
    onSurface = Palette.inkLight,
    surfaceVariant = Palette.inertLight,
    onSurfaceVariant = Palette.inkMutedLight,
    surfaceTint = Color.Transparent,
    inverseSurface = Palette.ink,
    inverseOnSurface = Palette.canvas,
    error = Palette.accent,
    onError = Palette.canvasLight,
    errorContainer = Palette.inertLight,
    onErrorContainer = Palette.inkLight,
    outline = Palette.ruleLight,
    outlineVariant = Palette.ruleLight,
    surfaceBright = Palette.surfaceLight,
    surfaceDim = Palette.inertLight,
    surfaceContainerLowest = Palette.canvasLight,
    surfaceContainerLow = Palette.canvasLight,
    surfaceContainer = Palette.surfaceLight,
    surfaceContainerHigh = Palette.surfaceLight,
    surfaceContainerHighest = Palette.inertLight,
    primaryFixed = Palette.inertLight,
    primaryFixedDim = Palette.inertLight,
    onPrimaryFixed = Palette.inkLight,
    onPrimaryFixedVariant = Palette.inkMutedLight,
    secondaryFixed = Palette.inertLight,
    secondaryFixedDim = Palette.inertLight,
    onSecondaryFixed = Palette.inkLight,
    onSecondaryFixedVariant = Palette.inkMutedLight,
    tertiaryFixed = Palette.inertLight,
    tertiaryFixedDim = Palette.inertLight,
    onTertiaryFixed = Palette.inkLight,
    onTertiaryFixedVariant = Palette.inkMutedLight,
)

@Composable
fun TrainerTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    content: @Composable () -> Unit,
) {
    CompositionLocalProvider(LocalIsDark provides darkTheme) {
        MaterialTheme(
            colorScheme = if (darkTheme) Dark else Light,
            shapes = Shape.material,
            typography = Type.material,
            content = content,
        )
    }
}

/**
 * The faint ink, which M3 has no slot for. `onSurfaceVariant` is already spoken for by
 * `inkMuted`, and the two are genuinely different weights of quiet.
 */
val MaterialTheme.inkFaint: Color
    @Composable
    @ReadOnlyComposable
    get() = if (LocalIsDark.current) Palette.inkFaint else Palette.inkFaintLight

/**
 * **Body-composition chart luminance, and nothing else.** The trend line on Body Comp, the fade
 * under it, its motes, the halo on the latest reading and the panel's travelling sheen —
 * confined to `BodyCompScreen.kt`, which `ThemeWiringTest` enforces off the source text the same
 * way it enforces the rest of this file's wiring.
 *
 * It exists because those charts had no colour that could carry light. Everything on them was
 * `colorScheme.primary`, the warm graphite `done`, so a glow was a grey smudge and a mote was
 * dust. Reaching for the accent instead would have been the one thing the accent rule forbids —
 * a trend in body composition is neither heat nor deficit, and a second meaning is what stops
 * the body map communicating.
 *
 * So: a cool cyan at ~188 degrees, half the wheel from the oxide's 12.6, which is what makes it
 * unmistakable for heat at a glance rather than merely by convention. One value cannot do both
 * grounds: against the warm off-white it has to be a deep saturated teal to read at all (4.6:1
 * on the canvas, 5.0:1 on the surface — it would clear AA, though nothing sets text in it, so
 * `ContrastTest` does not carry it), and against the near-black it has to be a bright cyan or it
 * does not glow.
 *
 * **Not in [Palette], and that is deliberate rather than untidy.** `PaletteTest` enumerates that
 * object reflectively and holds every constant in it to the accent's hue under a 0.35 saturation
 * ceiling — the rule that keeps the oxide the only chromatic thing in the app. A cyan at full
 * saturation belongs outside that sweep, behind a rule of its own, which is the confinement test.
 *
 * Twin of ios's `Theme.chartLuminance`.
 */
val MaterialTheme.chartLuminance: Color
    @Composable
    @ReadOnlyComposable
    get() = if (LocalIsDark.current) Color(0xFF47E4FC) else Color(0xFF077A8C)

/**
 * The spread half of the pair: the wide strokes under the line, and the core of the halo on the
 * latest reading. Paired with [chartLuminance] rather than derived from it by alpha, because
 * **a glow always moves away from the ground and the ground flips**.
 *
 * On the near-black, away from the ground is *up*: a near-white cyan, so a wide pass spreads
 * light and the halo has a hot centre. On the warm off-white, away from the ground is *down*:
 * light spread over white is nothing at all, and a lighter cyan over it reads as an
 * out-of-focus edge rather than as luminance — which is exactly what the first pass at this
 * looked like on the iOS simulator. So light gets a deeper, fully saturated teal, and the same
 * wide stroke reads as the colour spilling off the trace.
 *
 * Same one meaning, same confinement, same test.
 */
val MaterialTheme.chartBloom: Color
    @Composable
    @ReadOnlyComposable
    get() = if (LocalIsDark.current) Color(0xFF8CF0FF) else Color(0xFF005D6B)

/**
 * The oxide. Heat and deficit only — see [Palette].
 *
 * Not `@Composable`: it reads nothing from the composition, and a draw lambda — `Canvas { }`,
 * where the body figure will want it — is not a composable scope.
 */
val MaterialTheme.accent: Color
    get() = Palette.accent
