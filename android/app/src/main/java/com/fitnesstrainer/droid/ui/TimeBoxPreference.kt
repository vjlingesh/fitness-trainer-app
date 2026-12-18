package com.fitnesstrainer.droid.ui

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import java.time.LocalDate

/**
 * "I have N minutes today", stored for today only.
 *
 * Two SharedPreferences keys rather than a Room entity: the minute count, and the day it was set
 * on. A count whose day is not today is ignored, which gives per-day behaviour with no new table
 * and no migration — the same reasoning as [TrainingLocation].
 *
 * Zero means no box. A zero-minute session is not a thing anyone asks for, so reserving the value
 * costs nothing and saves storing an optional.
 *
 * Mirrors `TimeBoxPreference` in the iOS app's `Model/TimeBoxPreference.swift`.
 */
object TimeBoxPreference {
    const val PREFS = "time_box"
    const val MINUTES_KEY = "minutes"
    const val DAY_KEY = "day"

    /** What the switch offers. `Full` is 0. */
    val OPTIONS = listOf(0, 45, 30, 20)

    /** A stable day identity for comparison — not for display. */
    fun dayKey(date: LocalDate): String = date.toString()

    /**
     * The box in force right now, or null for a full session.
     *
     * Yesterday's thirty minutes must not silently shorten today: "a meeting ran long" is a
     * statement about one day, and the control that sets it is the one on that day's screen.
     */
    fun active(minutes: Int, storedDay: String, today: LocalDate): Int? =
        if (minutes > 0 && storedDay == dayKey(today)) minutes else null

    fun label(minutes: Int): String = if (minutes == 0) "Full" else "$minutes"
}

/**
 * Reads the stored count once and writes it back, stamped with today, whenever it changes.
 *
 * SharedPreferences rather than DataStore for the same reason [rememberTrainingLocation] uses it:
 * it is synchronous, so the first composition already has the right answer and the screen never
 * flashes a full session before shortening it.
 */
@Composable
fun rememberTimeBoxMinutes(today: LocalDate): MutableState<Int> {
    val context = LocalContext.current
    val prefs = remember(context) {
        context.getSharedPreferences(TimeBoxPreference.PREFS, Context.MODE_PRIVATE)
    }
    val state = remember(today) {
        val stored = prefs.getString(TimeBoxPreference.DAY_KEY, "").orEmpty()
        mutableIntStateOf(
            TimeBoxPreference.active(
                prefs.getInt(TimeBoxPreference.MINUTES_KEY, 0),
                stored,
                today,
            ) ?: 0,
        )
    }
    val current by state
    androidx.compose.runtime.LaunchedEffect(current) {
        prefs.edit()
            .putInt(TimeBoxPreference.MINUTES_KEY, current)
            .putString(TimeBoxPreference.DAY_KEY, TimeBoxPreference.dayKey(today))
            .apply()
    }
    return state
}
