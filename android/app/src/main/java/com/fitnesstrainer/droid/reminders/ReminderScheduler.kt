package com.fitnesstrainer.droid.reminders

import com.fitnesstrainer.droid.engine.DayPlanner
import com.fitnesstrainer.droid.plan.PlanDates
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.ZoneId

/**
 * The rebuild pass: wipe what is armed, arm the next week, remember both.
 *
 * Everything here runs against [AlarmGateway] and [ReminderState] rather than `AlarmManager` and
 * `SharedPreferences` directly, so the decisions — cancel before arm, exact against inexact, when
 * a rebuild is owed at all — are checkable on the JVM. The Android implementations of those two
 * interfaces are the only part that needs a phone.
 *
 * Nothing in this file reads a clock or a plan: `now` and `plan` are arguments, the same rule
 * `DayPlanner` and the rest of `engine/` already follow.
 */
object ReminderScheduler {
    /**
     * Rebuild unconditionally.
     *
     * Order matters and is the whole point of holding [ReminderState.armedIds]: every id armed
     * by the previous pass is cancelled *before* the new set goes on. Skipping that leaves
     * yesterday's alarms live under ids the new pass never reuses — reminders for a dose already
     * taken, which no later rebuild would ever clear.
     *
     * @return the ids now armed, which is also what was written to [state].
     */
    fun reschedule(
        gateway: AlarmGateway,
        state: ReminderState,
        from: LocalDate,
        now: LocalDateTime,
        wakeDefault: LocalTime,
        zone: ZoneId,
        wakeLogged: LocalDateTime? = null,
        completed: Set<String> = emptySet(),
        plan: (LocalDate) -> List<DayPlanner.PlannedEvent>,
    ): Set<String> {
        for (id in state.armedIds) gateway.cancel(id)

        val requests = ReminderArming.window(
            from = from,
            now = now,
            wakeDefault = wakeDefault,
            zone = zone,
            wakeLogged = wakeLogged,
            completed = completed,
            plan = plan,
        )

        // Read once per rebuild, not once per request: it cannot change mid-pass, and asking the
        // system 40 times to get the same answer is the kind of thing that shows up in a trace.
        val exact = gateway.canScheduleExact
        for (request in requests) gateway.arm(request, exact)

        // Stamped even when the day armed nothing — an empty day is still a day that was built
        // for, and re-running the pass every foreground because it produced no alarms would be
        // a loop with no exit.
        state.armedIds = requests.map { it.id }.toSet()
        state.lastBuildDay = PlanDates.key(from)
        return state.armedIds
    }

    /**
     * Rebuild only if the day has turned over since the queue was armed.
     *
     * This is the nightly refresh, and it is deliberately lazy rather than a background job:
     * `WorkManager` and foreground services are as undependable here as `BGAppRefreshTask` was
     * on ios — Doze, App Standby, and OEM battery managers on a sideloaded build. The morning
     * nudge fires on a clock rather than on the rotation, so it lands before anything
     * rotation-dependent, and this check runs between that tap and the first session reminder.
     *
     * @return true if a rebuild happened.
     */
    fun rescheduleIfDayChanged(
        gateway: AlarmGateway,
        state: ReminderState,
        from: LocalDate,
        now: LocalDateTime,
        wakeDefault: LocalTime,
        zone: ZoneId,
        wakeLogged: LocalDateTime? = null,
        completed: Set<String> = emptySet(),
        plan: (LocalDate) -> List<DayPlanner.PlannedEvent>,
    ): Boolean {
        if (!ReminderArming.isStale(state.lastBuildDay, from)) return false
        reschedule(
            gateway = gateway,
            state = state,
            from = from,
            now = now,
            wakeDefault = wakeDefault,
            zone = zone,
            wakeLogged = wakeLogged,
            completed = completed,
            plan = plan,
        )
        return true
    }
}
