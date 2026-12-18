package com.fitnesstrainer.droid.ui.theme

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The three-way theme override's resolution table.
 *
 * [ThemeMode.resolveDark] is the one place the stored choice becomes the boolean `TrainerTheme`
 * takes, so it is pure for the same reason `heat(t, dark)` is: it can be asserted without a
 * composition or a `Context`. The half that needs a device — that the resolved boolean actually
 * reaches `LocalIsDark` — is pinned by `ThemeWiringTest` instead.
 */
class ThemeModeTest {
    @Test
    fun `light and dark ignore what the phone is set to`() {
        // The whole point of an override: a picked scheme survives the device disagreeing.
        assertFalse(ThemeMode.LIGHT.resolveDark(systemDark = true))
        assertFalse(ThemeMode.LIGHT.resolveDark(systemDark = false))
        assertTrue(ThemeMode.DARK.resolveDark(systemDark = true))
        assertTrue(ThemeMode.DARK.resolveDark(systemDark = false))
    }

    @Test
    fun `system passes the phone's answer through unchanged`() {
        // Three-way rather than an on/off switch so "follow the phone" stays a choice someone
        // can make back, rather than a state only a fresh install can reach.
        assertTrue(ThemeMode.SYSTEM.resolveDark(systemDark = true))
        assertFalse(ThemeMode.SYSTEM.resolveDark(systemDark = false))
    }

    @Test
    fun `an absent or unreadable stored key falls back to SYSTEM`() {
        // SYSTEM, not LIGHT or DARK: it is what the app did before this control existed, so
        // nothing changes for anyone who never touches it. Same reasoning as TrainingLocation.AUTO.
        assertEquals(ThemeMode.SYSTEM, ThemeMode.from(null))
        assertEquals(ThemeMode.SYSTEM, ThemeMode.from(""))
        assertEquals(ThemeMode.SYSTEM, ThemeMode.from("Dark"))
        assertEquals(ThemeMode.SYSTEM, ThemeMode.from("garbage"))
    }

    @Test
    fun `every mode round-trips through its stored key`() {
        // The keys are the on-disk format, so renaming one silently resets everybody's choice.
        ThemeMode.entries.forEach { mode ->
            assertEquals(mode, ThemeMode.from(mode.key))
        }
        assertEquals(ThemeMode.LIGHT, ThemeMode.from("light"))
        assertEquals(ThemeMode.DARK, ThemeMode.from("dark"))
        assertEquals(ThemeMode.SYSTEM, ThemeMode.from("system"))
    }
}
