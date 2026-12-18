package com.fitnesstrainer.droid.reminders

import android.content.Context
import com.fitnesstrainer.droid.data.AppDatabase
import com.fitnesstrainer.droid.engine.DayPlanner
import com.fitnesstrainer.droid.engine.LadderResolution
import com.fitnesstrainer.droid.engine.SessionResolver
import com.fitnesstrainer.droid.plan.PlanDates
import com.fitnesstrainer.droid.plan.PlanRepository
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.plus
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId

/**
 * The one place the rebuild pass is handed real data.
 *
 * [ReminderScheduler] takes a `plan: (LocalDate) -> List<PlannedEvent>` and never fetches
 * anything itself, which is what makes it testable — so somebody has to do the fetching, and
 * doing it in a screen would mean the boot receiver could not. This file is that somebody: it
 * assembles the plan, the catalog and the log rows exactly the way `TodayScreen` does for its
 * own composition, and hands the result over as a lambda.
 *
 * Room is read through the one-shot `all*` queries rather than the `Flow`s the screens collect.
 * A rebuild is a snapshot, not a subscription, and the log is a few thousand rows on a phone.
 */
object ReminderSync {
    /**
     * One rebuild at a time.
     *
     * A boot broadcast and a foreground can land together, and two rebuilds interleaving
     * converge only by accident — the ids are deterministic per day, so the second pass happens
     * to overwrite the first with the same answer. Serialising them makes that deliberate, and
     * saves a second full Room + planner pass.
     */
    private val lock = Mutex()

    /**
     * Process-scoped on purpose. A re-arm asked for by a tick has to outlive the screen that
     * asked: tapping a dose and immediately switching tabs cancels a `rememberCoroutineScope`,
     * and the alarm it was going to take back would stay armed with nothing left to cancel it.
     */
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /** The debounce in flight, replaced rather than queued — see [requestRebuild]. */
    private var pending: Job? = null

    /**
     * How long a tick waits before the queue is rewritten.
     *
     * Long enough to collapse the writes one tap makes — a supplement tick and the implied wake
     * stamp beside it are two Room writes and one rebuild — and short enough that putting the
     * phone down after ticking still re-arms before anything can fire.
     */
    const val REARM_DEBOUNCE_MS = 400L

    /**
     * Rewrite the queue because something was logged.
     *
     * Armed requests stay rewritable until they fire, and this is what makes that true for a
     * tick rather than only for a foreground: ticking a dose at 10:30 takes back its own
     * afternoon banner, and tapping the morning cancels the nudge that exists to ask for it.
     * Port of ios `TodayView.rearm()`, which runs on the same taps.
     *
     * Debounced, where ios re-arms per tap: droid's pass plans seven days off Room where ios
     * hands its scheduler an already-resolved slot list, so a run of quick ticks would otherwise
     * queue a full pass each behind [lock]. Only the last one is kept, which is also the only
     * one that would have read the finished state.
     */
    fun requestRebuild(context: Context) {
        val app = context.applicationContext
        synchronized(this) {
            pending?.cancel()
            pending = scope.launch {
                delay(REARM_DEBOUNCE_MS)
                rebuild(app)
            }
        }
    }

    /**
     * Rebuild the armed queue.
     *
     * @param dayGated return without rebuilding unless the day has turned over since the queue
     *   was armed. Only the [MainActivity][com.fitnesstrainer.droid.MainActivity] foreground
     *   path has any use for this, and it does not use it either — see the KDoc there. The boot
     *   and permission paths must never gate: the day has not changed, what changed is that
     *   every alarm the stored state describes is gone.
     * @return true if the queue was rebuilt.
     */
    suspend fun rebuild(
        context: Context,
        dayGated: Boolean = false,
        now: LocalDateTime = LocalDateTime.now(),
        zone: ZoneId = ZoneId.systemDefault(),
    ): Boolean = lock.withLock {
        // Everything past the plan load is unguarded work against Room, the planner and
        // AlarmManager, and two of the three callers are broadcasts with no UI to fail into. A
        // reminder queue that could not be rebuilt is worth one silent no-op; it is not worth a
        // crash dialog on a phone nobody is holding.
        runCatching { rebuildOrThrow(context, dayGated, now, zone) }.getOrDefault(false)
    }

    private suspend fun rebuildOrThrow(
        context: Context,
        dayGated: Boolean,
        now: LocalDateTime,
        zone: ZoneId,
    ): Boolean {
        val today = now.toLocalDate()
        val state = ReminderBuildState(context)

        // Asked before any of the loading below, so a gated call on the same day costs one
        // SharedPreferences read. `rescheduleIfDayChanged` asks again on the far side; that is
        // the tested path and this is only the cheap way not to reach it.
        if (dayGated && !ReminderArming.isStale(state.lastBuildDay, today)) return false

        // A missing or unreadable plan.json is a build mistake, and the screens already say so
        // loudly. Reminders have nowhere to say it, so they stay silent rather than crash a
        // boot broadcast.
        val plan = runCatching { PlanRepository.plan(context) }.getOrNull() ?: return false

        val dao = AppDatabase.get(context).logs()
        val sessions = dao.allSessions()
        val sets = dao.allSets()
        val customExercises = dao.allCustomExercises()
        val supplementTicks = dao.allSupplementTicks()
        val mealTicks = dao.allMealTicks()
        val overrides = dao.allOverrides()
        val byId = LadderResolution.resolve(plan.exercisesById, dao.progressStates().first())

        val todayKey = PlanDates.key(today)
        // `per_week` quotas are spread over the week the tick days are counted in, the same map
        // `TodayScreen` builds from `rememberWeekSupplementTicks`.
        val tickDays = supplementTicks
            .groupBy { it.supplementId }
            .mapValues { (_, rows) -> rows.map { it.dayKey }.toSet() }
        val takenAt = supplementTicks.filter { it.dayKey == todayKey }
            .associate { it.supplementId to localTime(it.takenAt, zone) }
        val overrideTimes = overrides.filter { it.dayKey == todayKey }
            .associate { it.eventId to localTime(it.at, zone) }
        val wakeLogged = dao.sleepRow(todayKey)?.wakeAt?.let { localTime(it, zone) }

        // What is already done today, in the three identity spaces `isFullyDone` reads: taken
        // supplement ids, ticked meal slots, and the titles of done session rows — which is
        // what a routine tick writes, and why a routine is matched by title and never by refs.
        val completed = buildSet {
            addAll(supplementTicks.filter { it.dayKey == todayKey }.map { it.supplementId })
            addAll(mealTicks.filter { it.dayKey == todayKey }.map { it.slot })
            addAll(sessions.filter { it.dayKey == todayKey && it.done }.map { it.title })
        }

        val plannedFor: (LocalDate) -> List<DayPlanner.PlannedEvent> = { date ->
            val slots = SessionResolver.effectiveSlots(
                date = date,
                now = now,
                plan = plan,
                logs = sessions,
                sets = sets,
                exercises = byId,
                customExercises = customExercises,
                zone = zone,
            )
            val meals = plan.nutrition.week[PlanDates.dayKey(date)] ?: plan.nutrition.templates
            // Off the rotation's actual answer, not the weekday template: a session rolled onto
            // a light day is what the pre- and post-workout doses hang off.
            val training = slots.any { it.creditsExposure }
            val isToday = date == today
            DayPlanner.plan(
                date = date,
                // A wake stamp belongs to the morning it was tapped in. Every other day falls
                // back to `wake_default`, which is what its times are guesses against anyway.
                wake = if (isToday) wakeLogged else null,
                shape = plan.dayShape,
                slots = slots,
                meals = meals,
                supplements = plan.supplementsDue(date, tickDays, training = training),
                takenAt = if (isToday) takenAt else emptyMap(),
                overrides = if (isToday) overrideTimes else emptyMap(),
                monthly = plan.monthly,
                recovery = plan.recovery,
            )
        }

        // Delivered banners are cleared before the new set goes on: the pass that replaces
        // today's alarms is the same moment yesterday's shade stops being worth reading.
        ReminderNotifier.clearStaleDelivered(context, todayKey)

        val gateway = AndroidAlarmGateway(context)
        val wakeDefault = PlanDates.time(plan.dayShape.wakeDefault)
        return if (dayGated) {
            ReminderScheduler.rescheduleIfDayChanged(
                gateway = gateway,
                state = state,
                from = today,
                now = now,
                wakeDefault = wakeDefault,
                zone = zone,
                wakeLogged = wakeLogged,
                completed = completed,
                plan = plannedFor,
            )
        } else {
            ReminderScheduler.reschedule(
                gateway = gateway,
                state = state,
                from = today,
                now = now,
                wakeDefault = wakeDefault,
                zone = zone,
                wakeLogged = wakeLogged,
                completed = completed,
                plan = plannedFor,
            )
            true
        }
    }

    private fun localTime(epochMillis: Long, zone: ZoneId): LocalDateTime =
        Instant.ofEpochMilli(epochMillis).atZone(zone).toLocalDateTime()
}
