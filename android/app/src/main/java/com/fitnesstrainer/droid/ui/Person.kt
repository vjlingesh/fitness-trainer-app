package com.fitnesstrainer.droid.ui

import java.time.LocalDateTime

/**
 * Who the app is talking to.
 *
 * One app, one person — the name is a constant rather than a setting because there is nothing
 * to configure and a settings row for it would be a lie. It stays out of `plan.json`: the
 * exported plan is shared shape between the two apps, and the name is not part of the plan.
 *
 * Kept out of `engine/` on purpose. The planner decides *what* is owed and when; the greeting
 * only decides how to say it, and that split is why the engine files still mirror iOS's.
 */
object Person {
    // Change to your own first name.
    const val NAME = "Friend"

    /**
     * The header line, by hour.
     *
     * The small hours get their own line rather than rolling into "Good morning": someone
     * opening this at 02:00 is still on yesterday, and telling them it's morning reads wrong.
     */
    fun greeting(at: LocalDateTime): String = when (at.hour) {
        in 0..3 -> "Still up, $NAME"
        in 4..11 -> "Good morning, $NAME"
        in 12..16 -> "Good afternoon, $NAME"
        in 17..21 -> "Good evening, $NAME"
        else -> "Night, $NAME"
    }

    /**
     * A reminder from the planner, said to the user by name.
     *
     * Only used for rows that can still be acted on — packing something before leaving. A
     * missed row keeps the planner's own flat wording; putting a name on "Missed" makes it
     * read like an accusation.
     */
    fun nudge(reason: String): String =
        if (reason.isBlank()) {
            reason
        } else {
            "$NAME, " + reason.replaceFirstChar { it.lowercase() }
        }
}
