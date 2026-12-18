package com.fitnesstrainer.droid.ui

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext

/**
 * Where today's session is actually being done, which decides whether a screen shows an
 * exercise's `gym` or its `home` instructions. The Kotlin twin of the iOS `TrainingLocation`
 * — same three cases, same default, same resolution rule, deliberately file-for-file.
 *
 * The plan already carries an answer in [com.fitnesstrainer.droid.plan.Phase.gymOpen], but it
 * answers a different question: whether a gym is *available* in this phase. It cannot know the
 * gym is available and the user trained at home, which for a catalog with no studio
 * classes is the ordinary case — `classes.yaml` is empty, so every session is gym-or-home.
 *
 * [AUTO] is the default so nothing changes for anyone who never touches the control.
 */
enum class TrainingLocation(val key: String, val label: String) {
    /** Follow the phase, which is what the app did before this control existed. */
    AUTO("auto", "Auto"),
    GYM("gym", "Gym"),
    HOME("home", "Home");

    /**
     * The single seam. Every caller that would read `phase.gymOpen` passes it through here
     * instead, so two screens can never disagree about which variant is being described.
     */
    fun gymOpen(phaseGymOpen: Boolean): Boolean = when (this) {
        AUTO -> phaseGymOpen
        GYM -> true
        HOME -> false
    }

    /** What the screen says, so a home variant showing is never a mystery. */
    fun caption(phaseGymOpen: Boolean): String = when (this) {
        AUTO -> if (phaseGymOpen) "Gym variants (from the phase)" else "Home variants (from the phase)"
        GYM -> "Gym variants"
        HOME -> "Home variants"
    }

    companion object {
        const val PREFS = "fitness_trainer_prefs"
        const val STORAGE_KEY = "trainingLocation"

        fun from(key: String?): TrainingLocation =
            entries.firstOrNull { it.key == key } ?: AUTO
    }
}

/**
 * Reads the stored choice once and writes it back whenever it changes.
 *
 * SharedPreferences rather than DataStore on purpose: this is a UI preference, not a record.
 * It is synchronous, so the first composition already has the right answer and the screen
 * never flashes the wrong variant — which a Flow-backed default would do. Nothing here ever
 * reaches Room, and nothing here belongs in a log export.
 */
@Composable
fun rememberTrainingLocation(): MutableState<TrainingLocation> {
    val context = LocalContext.current
    val prefs = remember(context) {
        context.getSharedPreferences(TrainingLocation.PREFS, Context.MODE_PRIVATE)
    }
    val state = remember {
        mutableStateOf(TrainingLocation.from(prefs.getString(TrainingLocation.STORAGE_KEY, null)))
    }
    val current by state
    LaunchedEffect(current) {
        prefs.edit().putString(TrainingLocation.STORAGE_KEY, current.key).apply()
    }
    return state
}
