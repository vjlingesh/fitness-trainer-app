package com.fitnesstrainer.droid.ui

import com.fitnesstrainer.droid.data.MealLog
import com.fitnesstrainer.droid.data.MealTick
import com.fitnesstrainer.droid.data.SessionLog
import com.fitnesstrainer.droid.data.SupplementTick
import com.fitnesstrainer.droid.engine.DayPlanner
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId

/**
 * The pure half of editing a timeline row's time — everything `RetimeSheet` and `TodayScreen`
 * need to decide *which* write a row offers and *when* it actually happened, taking the log
 * rows as plain lists so it stays unit-testable and never touches Room.
 *
 * The Kotlin twin of the `RetimeTarget` / `recordedTime` / `overrideID` helpers that live as
 * `static` methods on `ios/FitnessTrainer/Views/TodayView.swift`.
 *
 * **Two writes, told apart on purpose.** A past time corrects a fact — the reason this exists
 * is forgetting to tick a box, and the tick, the sleep figure and the coach all read these
 * times as fact. A future time moves today's plan and marks nothing done. Collapsing them
 * would let a ticked box claim a time it has not reached.
 */

/** Which row is being retimed, and which writes are legal for it. Plain values, so the sheet
 *  needs no knowledge of the planner. */
data class RetimeTarget(
    /** The [DayPlanner.PlannedEvent] id, and the sheet's identity. */
    val id: String,
    val title: String,
    /** Where the row currently sits — the recorded time if it happened, else the plan's. */
    val at: LocalDateTime,
    /** A booked class: the plan-move is refused; a correction is still allowed once done. */
    val pinned: Boolean,
    /** Already ticked or logged, so a past time corrects a fact. */
    val done: Boolean,
    /** The `day.yaml` event id an override write/clear must use, or null when no plan-move
     *  is possible for this row. */
    val overrideId: String?,
)

/**
 * The markers — waking, wind-down, lights out — have no plan event to move and no tick to
 * correct, so they stay plain rows rather than gaining an affordance that does nothing.
 */
fun DayPlanner.PlannedEvent.isRetimable(): Boolean = when (kind) {
    DayPlanner.PlannedEvent.Kind.WAKE,
    DayPlanner.PlannedEvent.Kind.WINDDOWN,
    DayPlanner.PlannedEvent.Kind.SLEEP -> false

    else -> true
}

/**
 * The `day.yaml` event id an override write/clear must use, or null when this row offers no
 * plan-move.
 *
 * - A `monthly.*` row is placed at wake+4h and never consults `overrides`, so a move here
 *   would write a key `DayPlanner` never reads. (Not produced on Android's timeline today,
 *   carried for parity with iOS.)
 * - A `session.*` id is a floating slot with no event id of its own — it shares `day.yaml`'s
 *   single `session`-kind event, `home_session`. Moving one moves every floating slot for the
 *   day, which is coherent with `DayPlanner` already spacing them off one placement.
 */
fun overrideIdFor(event: DayPlanner.PlannedEvent): String? = when {
    event.id.startsWith("monthly.") -> null
    event.id.startsWith("session.") -> "home_session"
    else -> event.id
}

/**
 * Whether this row already happened, in the terms `RetimeSheet` needs: a tick or a done
 * session log, not just [DayPlanner.PlannedEvent.settled] — a supplement group is settled
 * only when every dose in it was taken. A meal counts as done from either record: a logged
 * meal stands in for a ticked one everywhere else on Today, and still has a real time to
 * correct.
 */
fun isEventDone(
    event: DayPlanner.PlannedEvent,
    todayKey: String,
    mealTicks: List<MealTick>,
    mealLogs: List<MealLog>,
    supplementTicks: List<SupplementTick>,
    sessions: List<SessionLog>,
): Boolean = when (event.kind) {
    DayPlanner.PlannedEvent.Kind.SUPPLEMENT ->
        event.refs.isNotEmpty() &&
            event.refs.all { id ->
                supplementTicks.any { it.supplementId == id && it.dayKey == todayKey }
            }

    DayPlanner.PlannedEvent.Kind.MEAL -> {
        val slot = event.refs.firstOrNull()
        slot != null &&
            (
                mealTicks.any { it.slot == slot && it.dayKey == todayKey } ||
                    mealLogs.any { it.slot == slot && it.dayKey == todayKey }
            )
    }

    DayPlanner.PlannedEvent.Kind.SESSION ->
        doneSession(event.refs.firstOrNull() ?: event.title, todayKey, sessions) != null

    DayPlanner.PlannedEvent.Kind.ROUTINE ->
        doneSession(event.title, todayKey, sessions) != null

    else -> false
}

/**
 * When [event] actually happened, from the tick or log [isEventDone] found true — not
 * `event.time`, which for anything but a settled supplement group is the plan's arithmetic.
 * Seeding the picker from that would let "Correct" rewrite a real tick to the planned time
 * whenever the wheel wasn't touched.
 */
fun recordedTimeForEvent(
    event: DayPlanner.PlannedEvent,
    todayKey: String,
    mealTicks: List<MealTick>,
    mealLogs: List<MealLog>,
    supplementTicks: List<SupplementTick>,
    sessions: List<SessionLog>,
    zone: ZoneId = ZoneId.systemDefault(),
): LocalDateTime? {
    fun at(epoch: Long) = Instant.ofEpochMilli(epoch).atZone(zone).toLocalDateTime()
    return when (event.kind) {
        DayPlanner.PlannedEvent.Kind.SUPPLEMENT ->
            supplementTicks
                .filter { it.supplementId in event.refs && it.dayKey == todayKey }
                .maxOfOrNull { it.takenAt }
                ?.let(::at)

        DayPlanner.PlannedEvent.Kind.MEAL -> {
            val slot = event.refs.firstOrNull() ?: return null
            val log = mealLogs.firstOrNull { it.slot == slot && it.dayKey == todayKey }
            if (log != null) return at(log.stampedAt)
            mealTicks.firstOrNull { it.slot == slot && it.dayKey == todayKey }?.let { at(it.stampedAt) }
        }

        DayPlanner.PlannedEvent.Kind.SESSION ->
            doneSession(event.refs.firstOrNull() ?: event.title, todayKey, sessions)?.let { at(it.stampedAt) }

        DayPlanner.PlannedEvent.Kind.ROUTINE ->
            doneSession(event.title, todayKey, sessions)?.let { at(it.stampedAt) }

        else -> null
    }
}

private fun doneSession(title: String, todayKey: String, sessions: List<SessionLog>): SessionLog? =
    sessions.firstOrNull { it.done && it.title == title && it.dayKey == todayKey }
