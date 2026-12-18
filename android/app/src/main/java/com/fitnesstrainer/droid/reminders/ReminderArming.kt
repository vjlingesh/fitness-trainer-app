package com.fitnesstrainer.droid.reminders

import com.fitnesstrainer.droid.engine.DayPlanner
import com.fitnesstrainer.droid.plan.PlanDates
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.ZoneId

/**
 * One reminder, finished. Title and body are baked here rather than at fire time so the
 * receiver stays plumbing — everything about *what a reminder says and when* is decided in
 * this file, which is the half a JVM test can see.
 *
 * [atMillis] is epoch millis because that is what `AlarmManager` takes.
 */
data class ReminderRequest(
    /** `yyyy-MM-dd.eventId` — the same scheme ios uses, so the day reads straight off it. */
    val id: String,
    val title: String,
    val body: String,
    val atMillis: Long,
    val channelId: String,
)

/**
 * The day's reminders, built from [DayPlanner]'s own output.
 *
 * Port of the pure half of ios `ReminderScheduler.swift`. Everything here takes plain values
 * and returns plain values — no `Context`, no `AlarmManager`, no Room, no clock of its own —
 * which is what makes the port checkable without a device. The platform half (arming the
 * alarms, posting the notification, surviving a reboot) lives beside this file and is verified
 * on the emulator instead.
 *
 * Requests are armed in advance but stay rewritable until they fire: every rebuild cancels the
 * armed set and re-adds it, so ticking a dose at 10:30 takes back the afternoon's banners for
 * it. On droid a rebuild happens on every foreground and on the four events that empty the
 * queue — not at the tap — so a tick made while the app stays open is honoured from the next
 * foreground on. The one thing that can't be undone is a notification already delivered:
 * [staleIdentifiers] is how those get cleared instead.
 */
object ReminderArming {
    /**
     * Supplements, meals, sessions, routines, the wind-down. High importance: these are the
     * ones worth breaking through for.
     */
    const val CHANNEL_REMINDERS = "reminders"

    /**
     * The morning nudge, on its own channel at ordinary importance on purpose. It fires while
     * the user may still be asleep, and a reminder that punches through Do Not Disturb to ask
     * whether you're awake is a reminder that decides the answer.
     */
    const val CHANNEL_WAKE = "wake_prompt"

    /**
     * The reminders for one day.
     *
     * @param events what [DayPlanner.plan] produced for [date]. Nothing is re-planned here.
     * @param completed session titles, supplement ids and meal slots already logged — anything
     *   already done is not worth asking for again.
     * @param wakeLogged today's wake stamp if the morning has been tapped. Non-null suppresses
     *   the morning nudge, which exists to produce that stamp.
     * @param wakeDefault when the morning nudge fires, from the catalog's `wake_default`.
     *   **Required, and that is the point**: a default here would be a second copy of a number
     *   the catalog already owns, and catalogs differ (06:30 here, 07:00 on ios) — a caller that omitted
     *   it would get a silently wrong nudge. Same required-argument device as
     *   `SessionResolver.exercises` and `heat(t, dark)`.
     * @param zone required for the same reason: it is the one ambient value this file would
     *   otherwise read, and a default is how a caller reaches the environment without saying so.
     * @param fullDay false to arm only the morning nudge, for days far enough out that their
     *   times are guesses — `Rotation` picks the session from recovery debt and debt decays by
     *   the hour, so what a day three out *contains* is not knowable tonight. How far ahead the
     *   queue runs, and how much of that is full, belongs to the scheduler that loops over days.
     */
    fun requests(
        date: LocalDate,
        events: List<DayPlanner.PlannedEvent>,
        wakeDefault: LocalTime,
        zone: ZoneId,
        completed: Set<String> = emptySet(),
        wakeLogged: LocalDateTime? = null,
        fullDay: Boolean = true,
    ): List<ReminderRequest> {
        val dayStamp = PlanDates.key(date)
        val out = mutableListOf<ReminderRequest>()

        if (fullDay) {
            for (event in events) {
                // Nothing already done needs asking for again.
                if (isFullyDone(event, completed)) continue
                // A deferred dose is one the day had no clean slot for. It stays visible on
                // Today with its reason, but nudging toward a dose the planner just decided to
                // skip would be worse than silence. `packed` is the other half of `missable`
                // and is deliberately *not* skipped — a dose that travels is still worth
                // reminding about, it just happens away from home.
                if (event.deferred) continue

                val request = when (event.kind) {
                    // The morning nudge is scheduled below; sleep is the wind-down.
                    DayPlanner.PlannedEvent.Kind.WAKE, DayPlanner.PlannedEvent.Kind.SLEEP -> null

                    DayPlanner.PlannedEvent.Kind.WINDDOWN -> make(
                        id = "$dayStamp.${event.id}",
                        title = "Wind down",
                        body = event.detail.ifEmpty { "Tap when you actually go to sleep." },
                        at = event.time,
                        zone = zone,
                    )

                    DayPlanner.PlannedEvent.Kind.SESSION -> make(
                        id = "$dayStamp.${event.id}",
                        title = event.title,
                        body = event.detail.ifEmpty { "Tap to open today's session." },
                        at = event.time,
                        zone = zone,
                    )

                    // Fires on rest days too — that's the point of a daily block, and the hour
                    // after waking is the one part of its timing that isn't negotiable.
                    DayPlanner.PlannedEvent.Kind.ROUTINE -> make(
                        id = "$dayStamp.${event.id}",
                        title = event.title,
                        body = event.detail.ifEmpty { "About ten minutes." },
                        at = event.time,
                        zone = zone,
                    )

                    DayPlanner.PlannedEvent.Kind.SUPPLEMENT, DayPlanner.PlannedEvent.Kind.MEAL -> make(
                        id = "$dayStamp.${event.id}",
                        title = event.title,
                        body = event.detail,
                        at = event.time,
                        zone = zone,
                    )
                }
                if (request != null) out += request
            }
        }

        // The morning nudge can't be wake-anchored — it's what produces the anchor — so it
        // stays on a clock, and is skipped once the morning is already logged.
        if (wakeLogged == null) {
            out += make(
                id = "$dayStamp.prompt.wake",
                title = "Morning",
                body = "Tap when you're up, and the day gets timed around it.",
                at = date.atTime(wakeDefault),
                zone = zone,
                channelId = CHANNEL_WAKE,
            )
        }

        return out
    }

    /**
     * How far ahead the queue is armed, and how much of that is armed in full.
     *
     * Beyond [FULLY_PLANNED_DAYS] only the morning nudge goes out — it is the one thing that
     * doesn't need a wake stamp to be timed, and what a further-out day *contains* is a guess
     * anyway: `Rotation` picks the session from recovery debt, and debt decays by the hour.
     * Each morning's tap rebuilds the window.
     */
    const val DAYS_AHEAD = 7
    const val FULLY_PLANNED_DAYS = 3

    /**
     * Every request the next [daysAhead] days should have armed, in fire order.
     *
     * Port of the loop in ios `ReminderScheduler.rebuild` — the half that decides *which* days
     * get what, as opposed to [requests], which decides what one day holds. It is separated from
     * the platform work for the same reason [requests] is: this is where the rules live, and the
     * `AlarmManager` call that follows is four lines with no decision in it.
     *
     * @param plan how to get a day's events. The caller closes over the plan and the log rows;
     *   this function never fetches, so a test hands it a lambda.
     * @param now anything already past is dropped — a rebuild mid-morning must not re-arm what
     *   has already fired. Taken as an argument, never read from the clock.
     *
     * Android has no analog to ios's 64-pending cap, so there is no arming budget here.
     */
    fun window(
        from: LocalDate,
        now: LocalDateTime,
        wakeDefault: LocalTime,
        zone: ZoneId,
        wakeLogged: LocalDateTime? = null,
        completed: Set<String> = emptySet(),
        daysAhead: Int = DAYS_AHEAD,
        fullyPlannedDays: Int = FULLY_PLANNED_DAYS,
        plan: (LocalDate) -> List<DayPlanner.PlannedEvent>,
    ): List<ReminderRequest> {
        val nowMillis = now.atZone(zone).toInstant().toEpochMilli()
        val out = mutableListOf<ReminderRequest>()

        for (offset in 0 until daysAhead) {
            val date = from.plusDays(offset.toLong())
            val today = offset == 0
            val fullDay = offset < fullyPlannedDays
            out += requests(
                date = date,
                // Not asked for at all on a wake-nudge-only day: `requests` would drop every
                // event unread, and planning one day runs the rotation and the heat model over
                // the whole log. On the boot path those are four passes inside a broadcast's
                // timeout. ios computes them and throws them away — droid takes `events` as an
                // argument, which is what makes skipping possible here and not there.
                events = if (fullDay) plan(date) else emptyList(),
                wakeDefault = wakeDefault,
                zone = zone,
                // What is ticked today says nothing about tomorrow, and a wake stamp belongs to
                // the morning it was tapped in. Carrying either forward would arm a future day
                // as already half-done, and the ticks would contradict it the moment they land.
                completed = if (today) completed else emptySet(),
                wakeLogged = if (today) wakeLogged else null,
                fullDay = fullDay,
            )
        }

        return out.filter { it.atMillis > nowMillis }
    }

    /**
     * Whether an event's completion is already covered by what's been logged.
     *
     * A routine ticks a session row keyed by its *title*, the same way a session does — not by
     * the exercise ids [DayPlanner.PlannedEvent.refs] carries for the Today list. Matching a
     * routine on `refs` against [completed], which holds supplement ids, meal slots and session
     * titles, can never succeed: the identity spaces don't overlap. The title match also covers
     * a note-only routine, whose `refs` is empty and so would never satisfy the general check.
     */
    fun isFullyDone(event: DayPlanner.PlannedEvent, completed: Set<String>): Boolean {
        if (event.kind == DayPlanner.PlannedEvent.Kind.ROUTINE) return event.title in completed
        return event.refs.isNotEmpty() && event.refs.all { it in completed }
    }

    /**
     * Delivered notifications belonging to a day other than [today].
     *
     * Yesterday's reminders have no value the moment the day turns over — they're asking for
     * doses that are either taken or missed, and neither is actionable now.
     *
     * The trailing dot is load-bearing: without it `2026-07-3` reads as today's prefix.
     */
    fun staleIdentifiers(delivered: List<String>, today: String): List<String> =
        delivered.filterNot { it.startsWith("$today.") }

    /**
     * Whether the armed queue was built for a day other than [now]'s.
     *
     * Reminders are armed a week ahead, but what a future day *contains* is not fixed: the
     * session comes from recovery debt and debt decays hourly, so a queue built on Monday
     * evening can name the wrong session by Tuesday morning with no user action involved.
     * Nothing else would trigger a rebuild, which is why the first foreground of a new day asks
     * this question.
     */
    fun isStale(lastBuilt: String?, now: LocalDate): Boolean = lastBuilt != PlanDates.key(now)

    private fun make(
        id: String,
        title: String,
        body: String,
        at: LocalDateTime,
        zone: ZoneId,
        channelId: String = CHANNEL_REMINDERS,
    ) = ReminderRequest(
        id = id,
        title = title,
        body = body,
        atMillis = at.atZone(zone).toInstant().toEpochMilli(),
        channelId = channelId,
    )
}
