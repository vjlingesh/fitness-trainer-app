package com.fitnesstrainer.droid.ui.theme

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

/**
 * The type scale. Eleven steps, because a screen that needs a twelfth is a screen doing too
 * much — and because sizes scattered through the screens drift into each other until nothing
 * means anything. `TypeTest` keeps them distinct and descending.
 *
 * Compose scales `sp` with the reader's chosen font size on its own, so unlike the iOS twin
 * this needs no metrics plumbing. What it does need is discipline: a raw `14.sp` at a call
 * site is invisible to the scale and to the test.
 */
enum class TextRole(val size: Int) {
    /** Screen title. */
    Display(30),

    /** A one-word readout sized to sit beside a large figure. */
    Verdict(26),

    /** The headline inside a panel. */
    Title(22),

    /** Exercise name. */
    Heading(18),

    /** The first line of a tickable row. */
    RowTitle(16),

    /** Sentences. */
    Body(15),

    /** Secondary sentences, buttons. */
    Callout(14),

    /** The quiet line under a title. */
    Detail(13),

    /** Notes, hints. */
    Caption(12),

    /** Labels, units. */
    Micro(11),

    /** The smallest thing that still has to be legible. */
    Tick(10),
}

object Type {
    /**
     * What `MaterialTheme` is handed. The M3 slots are mapped onto the roles that mean the
     * same thing, so a stock Material component picks up the right size without being told.
     *
     * **All fifteen slots are set.** Leaving the three `display*` and `titleSmall` unset kept
     * Material's baseline 57, 45, 36 and 14 sp — three sizes outside the eleven-step scale,
     * live in the typography this file exists to constrain. `TypeTest` now walks every slot.
     *
     * `lineHeight` is deliberately left unspecified throughout, so text sets at the font's
     * intrinsic spacing rather than M3's baseline (64sp on `headlineLarge`, 24sp on
     * `bodyLarge`). These screens are dense and stack many short lines; the looser Material
     * rhythm pushed a slot card past a screen for no gain in readability.
     */
    val material = Typography(
        displayLarge = TextStyle(fontSize = TextRole.Display.size.sp, fontWeight = FontWeight.Bold),
        displayMedium = TextStyle(fontSize = TextRole.Verdict.size.sp, fontWeight = FontWeight.Bold),
        displaySmall = TextStyle(fontSize = TextRole.Title.size.sp, fontWeight = FontWeight.SemiBold),
        headlineLarge = TextStyle(fontSize = TextRole.Display.size.sp, fontWeight = FontWeight.Bold),
        headlineMedium = TextStyle(fontSize = TextRole.Verdict.size.sp, fontWeight = FontWeight.SemiBold),
        headlineSmall = TextStyle(fontSize = TextRole.Title.size.sp, fontWeight = FontWeight.SemiBold),
        titleLarge = TextStyle(fontSize = TextRole.Heading.size.sp, fontWeight = FontWeight.SemiBold),
        titleMedium = TextStyle(fontSize = TextRole.RowTitle.size.sp, fontWeight = FontWeight.Medium),
        titleSmall = TextStyle(fontSize = TextRole.Detail.size.sp, fontWeight = FontWeight.Medium),
        bodyLarge = TextStyle(fontSize = TextRole.Body.size.sp),
        bodyMedium = TextStyle(fontSize = TextRole.Callout.size.sp),
        bodySmall = TextStyle(fontSize = TextRole.Detail.size.sp),
        labelLarge = TextStyle(fontSize = TextRole.Callout.size.sp, fontWeight = FontWeight.SemiBold),
        labelMedium = TextStyle(fontSize = TextRole.Caption.size.sp, fontWeight = FontWeight.Medium),
        labelSmall = TextStyle(fontSize = TextRole.Micro.size.sp, fontWeight = FontWeight.Medium),
    )
}

/** Prose, at one of the eleven steps. */
@Composable
@ReadOnlyComposable
fun text(role: TextRole, weight: FontWeight = FontWeight.Normal): TextStyle =
    TextStyle(fontSize = role.size.sp, fontWeight = weight)

/**
 * Data. Tabular monospace, so a column of weights lines up and a changing number doesn't
 * shuffle the characters beside it. The app's whole reason for a second type family.
 *
 * Takes a role rather than a size, for the same reason [text] does: `figure(37)` would have
 * been exactly the escape from the scale that a raw `.sp` is, and nothing could have seen it.
 */
@Composable
@ReadOnlyComposable
fun figure(role: TextRole, weight: FontWeight = FontWeight.Medium): TextStyle =
    TextStyle(fontSize = role.size.sp, fontWeight = weight, fontFamily = FontFamily.Monospace)

/**
 * A small all-caps label. Used sparingly, and never for anything longer than three words.
 * The caller uppercases the string; this only carries the size, weight, tracking and colour.
 */
@Composable
@ReadOnlyComposable
fun labelStyle(): TextStyle = TextStyle(
    fontSize = TextRole.Micro.size.sp,
    fontWeight = FontWeight.SemiBold,
    letterSpacing = 0.9.sp,
    color = MaterialTheme.colorScheme.onSurfaceVariant,
)
