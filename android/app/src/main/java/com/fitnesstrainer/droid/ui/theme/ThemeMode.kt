package com.fitnesstrainer.droid.ui.theme

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.platform.LocalContext

/**
 * Which colour scheme the app is in, as a choice rather than a mirror of the device.
 *
 * Three cases rather than a dark on/off switch: [SYSTEM] has to stay something someone can pick
 * *back*, not a state only a fresh install can reach. It is also the default, so nothing changes
 * for anyone who never opens the control — the same reasoning `TrainingLocation.AUTO` gives.
 *
 * This lives in `ui/theme/` rather than beside `TrainingLocation` in `ui/` because it is a
 * property of the theme seam itself: it decides what [TrainerTheme] is handed, and therefore what
 * [LocalIsDark] says, for the whole app at once.
 */
enum class ThemeMode(val key: String, val label: String) {
    LIGHT("light", "Light"),
    DARK("dark", "Dark"),

    /** Follow the phone, which is what the app did before this control existed. */
    SYSTEM("system", "System");

    /**
     * The single seam, and it is pure for the same reason `heat(t, dark)` is — it can be asserted
     * without a composition or a `Context`. `systemDark` is a required argument, never a default:
     * a default here would be exactly the `isSystemInDarkTheme()` read this override exists to
     * stop being the only answer.
     */
    fun resolveDark(systemDark: Boolean): Boolean = when (this) {
        LIGHT -> false
        DARK -> true
        SYSTEM -> systemDark
    }

    /**
     * What the screen says, so a scheme disagreeing with the phone is never a mystery.
     *
     * `isDark` is the scheme in force — [LocalIsDark], not a fresh system read. Under [SYSTEM]
     * the two are the same number by construction, which is the only case that prints it.
     */
    fun caption(isDark: Boolean): String = when (this) {
        LIGHT -> "Light, whatever the phone is set to"
        DARK -> "Dark, whatever the phone is set to"
        SYSTEM -> if (isDark) "Following the phone — dark" else "Following the phone — light"
    }

    companion object {
        const val PREFS = "fitness_trainer_theme"
        const val STORAGE_KEY = "themeMode"

        fun from(key: String?): ThemeMode = entries.firstOrNull { it.key == key } ?: SYSTEM
    }
}

/**
 * The one state object the whole app shares.
 *
 * Not a second `rememberThemeMode()` per call site, which is the shape [rememberTrainingLocation]
 * can afford: that preference is read and written on the same screen, so each screen owning its
 * own state is harmless. This one is *written* from `MoreScreen`, deep under the nav graph, and
 * *read* in `MainActivity`'s `setContent` above the single [TrainerTheme] call. A second instance
 * would write the same prefs key and never invalidate the composition that computed `darkTheme`,
 * so the new scheme would only appear on the next cold start.
 *
 * `staticCompositionLocalOf` because the provided *instance* never changes; what changes is the
 * snapshot state inside it, which propagates through Compose's snapshot system rather than
 * through the local. No default — a writer outside the provider would silently move nothing.
 */
val LocalThemeMode = staticCompositionLocalOf<MutableState<ThemeMode>> {
    error("LocalThemeMode was read outside the provider in MainActivity's setContent")
}

/**
 * Reads the stored choice once and writes it back whenever it changes.
 *
 * SharedPreferences rather than Room, deliberately: this is a per-device display preference, not
 * training data. The log export walks the database and is read as a record of what the user did — a
 * colour scheme is neither a fact about their body nor something the coach should ever see. It is
 * also synchronous, so the first composition already has the right answer and the app never
 * paints one scheme for a frame before a `Flow` delivers the other, which is a worse flash here
 * than anywhere else in the app.
 *
 * Called exactly once, in `MainActivity`. See [LocalThemeMode] for why.
 */
@Composable
fun rememberThemeMode(): MutableState<ThemeMode> {
    val context = LocalContext.current
    val prefs = remember(context) {
        context.getSharedPreferences(ThemeMode.PREFS, Context.MODE_PRIVATE)
    }
    val state = remember {
        mutableStateOf(ThemeMode.from(prefs.getString(ThemeMode.STORAGE_KEY, null)))
    }
    val current by state
    LaunchedEffect(current) {
        prefs.edit().putString(ThemeMode.STORAGE_KEY, current.key).apply()
    }
    return state
}
