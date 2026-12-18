package com.fitnesstrainer.droid.ui

import android.content.Context
import android.content.SharedPreferences

/**
 * Settings that aren't secrets.
 *
 * Deliberately a separate preferences file from the one `AiSettings` uses. That file holds the
 * OpenRouter key and is excluded from backup and device transfer for that reason; a phase
 * override has no such need and should not inherit those rules by sharing a file with a secret.
 * Keeping them apart means the exclusion stays about the key.
 */
class AppSettings(context: Context) {
    private val prefs: SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /**
     * A phase to force, or null to follow the calendar.
     *
     * For testing a phase that hasn't started yet, and for the week the calendar disagrees with
     * reality. Null is the normal state and the picker says "Calendar" rather than naming a
     * phase, because "no override" is not itself a phase.
     */
    var phaseOverride: String?
        get() = prefs.getString(PHASE, null)?.takeIf { it.isNotEmpty() }
        set(value) {
            prefs.edit().apply {
                if (value.isNullOrEmpty()) remove(PHASE) else putString(PHASE, value)
            }.apply()
        }

    private companion object {
        const val PREFS = "fitness_trainer_settings"
        const val PHASE = "phase_override"
    }
}
