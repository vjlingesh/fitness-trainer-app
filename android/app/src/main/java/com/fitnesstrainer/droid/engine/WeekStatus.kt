package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.data.SessionLog
import com.fitnesstrainer.droid.plan.Slot

/**
 * What the Week grid says about a day that has already been and gone.
 *
 * The grid is drawn from the **template**, but a rolled session is filed under the day it
 * actually happened. Every rule here exists to stop the grid lying about a week that went fine:
 * without them, Monday's leg day reads as missed all week because its log row lives on Tuesday.
 *
 * Pure and separate from the screen so the rules are pinned by tests rather than only rendered.
 * `dayKey` is an ISO date, so "earlier in the week" is plain string ordering.
 */
object WeekStatus {
    /** A day counts as done when something on it credited a training dose. */
    fun isDayDone(logs: List<SessionLog>): Boolean =
        logs.any { it.done && it.countsAsTraining }

    /**
     * Whether a training day was skipped outright, as opposed to swapped for something else.
     *
     * A planned slot that was swapped away carries [SessionLog.wasSwapped] even when what
     * replaced it does not itself credit training (a mobility class, say) — that is still not a
     * missed day, just not a credited one either.
     *
     * @param doneElsewhere titles completed on some *other* day this week. A session that rolled
     *   forward and was done on Tuesday leaves Monday with no row of its own, and reading that
     *   as a miss is the grid lying about a week that went fine.
     */
    fun isDayMissed(
        trainingSlots: List<Slot>,
        logs: List<SessionLog>,
        dayKey: String,
        todayKey: String,
        doneElsewhere: Set<String> = emptySet(),
    ): Boolean {
        if (trainingSlots.isEmpty()) return false
        if (trainingSlots.all { it.optional }) return false
        if (dayKey >= todayKey) return false
        if (isDayDone(logs)) return false

        val swapped = trainingSlots.any { slot ->
            logs.firstOrNull { it.title == slot.title }?.wasSwapped == true
        }
        // Every training slot the day planned turned up somewhere else in the week.
        val allMoved = trainingSlots.all { it.title in doneElsewhere }
        return !swapped && !allMoved
    }

    /**
     * Whether one scheduled slot should read as a missed training exposure.
     *
     * A slot deliberately replaced by something else is not a deficit, even though `done` stays
     * false on its own row — which is what distinguishes it from a plain miss.
     *
     * @param doneOn the day this slot's session was actually completed on, when that is not this
     *   day. A rolled session is moved, not missed.
     */
    fun isMissed(
        slot: Slot,
        log: SessionLog?,
        dayKey: String,
        todayKey: String,
        doneOn: String? = null,
    ): Boolean = log?.done != true &&
        log?.wasSwapped != true &&
        doneOn == null &&
        slot.creditsExposure &&
        !slot.optional &&
        dayKey < todayKey

    /**
     * Session titles completed this week, and the day each landed on.
     *
     * This is what lets a planned row say "done Tue" rather than reading as missed.
     */
    fun doneDayByTitle(weekLogs: List<SessionLog>): Map<String, String> =
        weekLogs.filter { it.done }.associate { it.title to it.dayKey }

    /**
     * Rows logged on a day whose template never named them — a rolled session, a swap
     * replacement, something done off plan entirely.
     *
     * Listed under the day they happened so work that was actually done is visible somewhere,
     * rather than falling between the template's cracks.
     */
    fun extras(plannedTitles: Set<String>, logs: List<SessionLog>): List<SessionLog> =
        logs.filter { it.title !in plannedTitles }.sortedBy { it.stampedAt }

    /** Where the template files each session, so a row that moved can say where it came from. */
    fun plannedDayByTitle(week: Map<String, List<Slot>>): Map<String, String> = buildMap {
        for ((dayKey, slots) in week) {
            for (slot in slots.filter { it.creditsExposure }) putIfAbsent(slot.title, dayKey)
        }
    }
}
