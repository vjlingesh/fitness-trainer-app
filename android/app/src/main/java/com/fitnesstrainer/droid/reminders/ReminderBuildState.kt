package com.fitnesstrainer.droid.reminders

import android.content.Context

/**
 * [ReminderState] on `SharedPreferences`.
 *
 * Same call as `TimeBoxPreference` and the theme mode, for the same reason those give: this is
 * scheduling state, not a record of their body, so it does not belong in Room and does not need a
 * migration when it changes shape.
 *
 * Both properties are read straight through rather than cached in the object. A rebuild reads
 * each once and writes each once, and the boot receiver builds a fresh instance anyway — a
 * cache here would only be a second copy able to disagree with the file.
 */
class ReminderBuildState(context: Context) : ReminderState {
    private val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    override var lastBuildDay: String?
        get() = prefs.getString(DAY_KEY, null)
        set(value) = prefs.edit().putString(DAY_KEY, value).apply()

    /**
     * The ids currently armed, which is the only way back to the `PendingIntent`s that hold
     * them: `AlarmManager` has no "cancel everything this app scheduled", so an id lost here is
     * an alarm that fires forever with no way to take it back short of a reinstall.
     *
     * The set is copied on the way in: `getStringSet` hands back a live set the framework may
     * reuse, and storing the same instance it returned is documented as undefined.
     */
    override var armedIds: Set<String>
        get() = prefs.getStringSet(ARMED_KEY, emptySet()).orEmpty()
        set(value) = prefs.edit().putStringSet(ARMED_KEY, value.toSet()).apply()

    companion object {
        const val PREFS = "reminders"
        const val DAY_KEY = "last_build_day"
        const val ARMED_KEY = "armed_ids"
    }
}
