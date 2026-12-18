package com.fitnesstrainer.droid.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.fitnesstrainer.droid.data.AppDatabase
import com.fitnesstrainer.droid.data.CycleLog
import com.fitnesstrainer.droid.data.DayShapeOverride
import com.fitnesstrainer.droid.data.LogDao
import com.fitnesstrainer.droid.data.MealLog
import com.fitnesstrainer.droid.data.MealTick
import com.fitnesstrainer.droid.data.SessionLog
import com.fitnesstrainer.droid.data.SleepLog
import com.fitnesstrainer.droid.data.SupplementTick
import com.fitnesstrainer.droid.engine.CycleSymptoms
import com.fitnesstrainer.droid.plan.PlanDates
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId

/** Everything the Today timeline reads for one day. */
data class DayLog(
    val sleep: SleepLog? = null,
    val mealTicks: List<MealTick> = emptyList(),
    val supplementTicks: List<SupplementTick> = emptyList(),
    val overrides: List<DayShapeOverride> = emptyList(),
    /**
     * Tomorrow's row, which is where *tonight's* bedtime is written.
     *
     * A night is keyed by the morning it ends on, so "going to sleep" tonight belongs to
     * tomorrow's record. Two rows are needed on one screen because Today shows last night's
     * length (this morning's row) and tonight's bedtime (tomorrow's) at the same time.
     */
    val tonight: SleepLog? = null,
) {
    private val zone: ZoneId get() = ZoneId.systemDefault()

    /** The morning's stamp, or null while the day hasn't been started. */
    val wakeAt: LocalDateTime?
        get() = sleep?.wakeAt?.let { Instant.ofEpochMilli(it).atZone(zone).toLocalDateTime() }

    /** When the user said they were going to bed tonight. Lives on tomorrow's row. */
    val sleptAt: LocalDateTime?
        get() = tonight?.sleptAt?.let { Instant.ofEpochMilli(it).atZone(zone).toLocalDateTime() }

    /** Last night's length — this morning's row, once both of its ends are stamped. */
    val sleepHours: Double? get() = sleep?.hours

    /** When each supplement was actually taken. What the planner spaces gaps against. */
    val takenAt: Map<String, LocalDateTime>
        get() = supplementTicks.associate {
            it.supplementId to Instant.ofEpochMilli(it.takenAt).atZone(zone).toLocalDateTime()
        }

    val overrideTimes: Map<String, LocalDateTime>
        get() = overrides.associate {
            it.eventId to Instant.ofEpochMilli(it.at).atZone(zone).toLocalDateTime()
        }

    fun isMealTicked(slot: String): Boolean = mealTicks.any { it.slot == slot }

    fun isSupplementTicked(id: String): Boolean = supplementTicks.any { it.supplementId == id }
}

@Composable
fun rememberDayLog(date: LocalDate): DayLog {
    val context = LocalContext.current
    val dao = remember { AppDatabase.get(context).logs() }
    val dayKey = PlanDates.key(date)
    val sleep by remember(dayKey) { dao.sleep(dayKey) }.collectAsStateWithLifecycle(null)
    val meals by remember(dayKey) { dao.mealTicks(dayKey) }.collectAsStateWithLifecycle(emptyList())
    val supps by remember(dayKey) { dao.supplementTicks(dayKey) }.collectAsStateWithLifecycle(emptyList())
    val overrides by remember(dayKey) { dao.overrides(dayKey) }.collectAsStateWithLifecycle(emptyList())
    // Tonight's bedtime is filed under tomorrow, so the screen needs both rows.
    val tomorrowKey = PlanDates.key(date.plusDays(1))
    val tonight by remember(tomorrowKey) { dao.sleep(tomorrowKey) }.collectAsStateWithLifecycle(null)
    return DayLog(sleep, meals, supps, overrides, tonight)
}

/**
 * Which days each supplement was ticked on this week, keyed `supplementId -> {dayKey}`.
 *
 * Separate from [rememberDayLog] because it answers a different question over a different window:
 * that one is today's facts, this is the week `WeeklyQuota` spreads a `per_week` dose across. An
 * empty map is what a caller with no history passes, and it means "ignore quotas".
 */
@Composable
fun rememberWeekSupplementTicks(date: LocalDate): Map<String, Set<String>> {
    val context = LocalContext.current
    val dao = remember { AppDatabase.get(context).logs() }
    val weekStart = PlanDates.startOfWeek(date)
    val fromKey = PlanDates.key(weekStart)
    val toKey = PlanDates.key(weekStart.plusDays(6))
    val ticks by remember(fromKey, toKey) { dao.supplementTicksBetween(fromKey, toKey) }
        .collectAsStateWithLifecycle(emptyList())
    return remember(ticks) {
        ticks.groupBy { it.supplementId }.mapValues { (_, rows) -> rows.map { it.dayKey }.toSet() }
    }
}

private fun LocalDateTime.epochMillis(): Long =
    atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()

/**
 * Stamp the morning.
 *
 * Never overwrites an existing stamp. There is no field distinguishing an explicit tap from an
 * implied one, and the rule is that only the first of the morning counts either way.
 */
suspend fun LogDao.markWake(date: LocalDate, at: LocalDateTime) {
    val dayKey = PlanDates.key(date)
    val existing = sleepRow(dayKey)
    if (existing?.wakeAt != null) return
    put(
        (existing ?: SleepLog(dayKey = dayKey, sleptAt = null, wakeAt = null))
            .copy(wakeAt = at.epochMillis())
    )
}

/**
 * Stamp going to bed.
 *
 * **Writes tomorrow's row, not tonight's.** A `SleepLog` is keyed by the morning a night ends
 * on, so that one row holds one whole night — going to bed on Tuesday and waking on Wednesday
 * are the two ends of Wednesday's record. Writing it under tonight's key would split every
 * night across two rows and make [SleepLog.hours] unanswerable.
 *
 * Unlike [markWake] this *does* overwrite. Wake has a first-of-the-morning rule because a tick
 * can imply one and only the earliest is meaningful; going to bed is always an explicit tap,
 * and tapping it again means the first one was premature.
 */
suspend fun LogDao.markSleep(date: LocalDate, at: LocalDateTime) {
    val dayKey = PlanDates.key(date.plusDays(1))
    val existing = sleepRow(dayKey)
    put(
        (existing ?: SleepLog(dayKey = dayKey, sleptAt = null, wakeAt = null))
            .copy(sleptAt = at.epochMillis())
    )
}

/**
 * Ticking anything wake-anchored before 11:00 implies a wake stamp at the tick time.
 *
 * A deliberate product choice, accepted as systematically late — you were up before you took
 * the vitamin. The 11:00 cutoff protects `SleepLog.hours`, which would otherwise report a
 * 21-hour night from an evening tick, and it is derived from breakfast's own `latest:` cap.
 * Only wake-anchored events imply it: a bed-anchored tick says nothing about the morning.
 */
const val IMPLIED_WAKE_CUTOFF_HOUR = 11

fun impliesWake(at: LocalDateTime, wakeAnchored: Boolean, existingWake: LocalDateTime?): Boolean =
    wakeAnchored && existingWake == null && at.hour < IMPLIED_WAKE_CUTOFF_HOUR

suspend fun LogDao.tickSupplement(
    date: LocalDate,
    supplementId: String,
    at: LocalDateTime,
    on: Boolean,
) {
    val dayKey = PlanDates.key(date)
    if (on) {
        put(SupplementTick(dayKey = dayKey, supplementId = supplementId, takenAt = at.epochMillis()))
    } else {
        clearSupplementTick(dayKey, supplementId)
    }
}

suspend fun LogDao.tickMeal(date: LocalDate, slot: String, at: LocalDateTime, on: Boolean) {
    val dayKey = PlanDates.key(date)
    if (on) {
        put(MealTick(dayKey = dayKey, slot = slot, stampedAt = at.epochMillis()))
    } else {
        clearMealTick(dayKey, slot)
    }
}

/**
 * Move a planned event to a chosen time for today only.
 *
 * Passing null clears it, which is how a row goes back to where the arithmetic puts it.
 */
suspend fun LogDao.retime(date: LocalDate, eventId: String, at: LocalDateTime?) {
    val dayKey = PlanDates.key(date)
    if (at == null) {
        clearOverride(dayKey, eventId)
    } else {
        put(DayShapeOverride(dayKey = dayKey, eventId = eventId, at = at.epochMillis()))
    }
}

/**
 * Correct when a row *actually happened* — the past-time branch of the retime sheet.
 *
 * Each takes the row it is correcting rather than re-deriving it: `TodayScreen` already did
 * that lookup once to build the [RetimeTarget], and a second one is a second place to get a
 * supplement group or a routine's title wrong. Every one is an in-place update — the entity's
 * `id` is carried through `copy`, so the `@Upsert` resolves to an UPDATE and the unique
 * `(dayKey, …)` index is never in play.
 *
 * The plan-move branch (a future time) is [retime] above: it writes a [DayShapeOverride] and
 * needs only the event id and the day.
 */
suspend fun LogDao.retimeSupplementTick(tick: SupplementTick, to: LocalDateTime) {
    put(tick.copy(takenAt = to.epochMillis()))
}

suspend fun LogDao.retimeMealTick(tick: MealTick, to: LocalDateTime) {
    put(tick.copy(stampedAt = to.epochMillis()))
}

suspend fun LogDao.retimeMealLog(log: MealLog, to: LocalDateTime) {
    put(log.copy(stampedAt = to.epochMillis()))
}

suspend fun LogDao.retimeSession(log: SessionLog, to: LocalDateTime) {
    put(log.copy(stampedAt = to.epochMillis()))
}

/**
 * Whether [time] is a legitimate correction for something that already happened.
 *
 * Two rules, both load-bearing. It cannot be in the future, because a ticked box is a claim of
 * fact and both the sleep figure and the coach read these times as one. And it cannot leave its
 * own day: the day key decides which screen a row appears on, so a cross-midnight correction
 * would make the row vanish from the day being looked at.
 */
fun isCorrectable(time: LocalDateTime, original: LocalDateTime, now: LocalDateTime): Boolean =
    time <= now && time.toLocalDate() == original.toLocalDate()

/**
 * Tick or un-tick a daily routine — the morning mobility block, the shoulder work, a walk.
 *
 * Deliberately the simplest possible record: it happened, or it didn't. No sets, no reps, no
 * duration. The question this answers is "did I do it today", and anything more would be
 * bookkeeping for work that takes ten minutes.
 *
 * **Un-ticking is a first-class action, not an undo.** These rows are tapped in passing on a
 * phone, so a mis-tap is ordinary rather than exceptional, and the row toggles rather than
 * latching. The stored row is deleted rather than set `done = false`: a routine that was never
 * ticked and one that was ticked and un-ticked are the same fact, and leaving a not-done row
 * behind would put a permanent "missed" mark on every day someone fat-fingered.
 *
 * The log is written with `kind = "mobility"`, which is what makes this warm rather than train:
 * `SessionLog.countsAsTraining` is false for mobility so no weekly exposure is credited, while
 * `TrainingRecord.intensity` scales its recovery debt to 0.35 for the body map.
 */
suspend fun LogDao.tickRoutine(
    date: LocalDate,
    title: String,
    muscles: List<String>,
    at: LocalDateTime,
    on: Boolean,
) {
    val dayKey = PlanDates.key(date)
    val existing = session(dayKey, title)
    if (!on) {
        existing?.let { delete(it) }
        return
    }
    put(
        (
            existing ?: SessionLog(
                dayKey = dayKey,
                kind = ROUTINE_LOG_KIND,
                title = title,
                muscles = muscles.joinToString(","),
                done = false,
                stampedAt = at.epochMillis(),
            )
        ).copy(done = true, muscles = muscles.joinToString(",")),
    )
}

/**
 * Routine ticks are logged as mobility.
 *
 * Not an arbitrary label — it is read by two different rules that must both be right. The
 * weekly deficit asks `countsAsTraining`, which is false here, so ten minutes of ankle rocks
 * never credits a training session. Recovery asks `TrainingRecord.intensity`, which is 0.35
 * here, so the same tick still warms the map. Changing this string changes both.
 */
const val ROUTINE_LOG_KIND = "mobility"

/**
 * Today's cycle record, if there is one.
 *
 * Separate from [rememberDayLog] rather than folded into it: [DayLog] is what the timeline
 * reads on every recomposition, and most days have no cycle row at all.
 */
@Composable
fun rememberCycle(date: LocalDate): CycleLog? {
    val context = LocalContext.current
    val dao = remember { AppDatabase.get(context).logs() }
    val dayKey = PlanDates.key(date)
    val row by remember(dayKey) { dao.cycle(dayKey) }.collectAsStateWithLifecycle(null)
    return row
}

/**
 * Record how a day feels, and whether it is day one.
 *
 * Writing NONE with no period start **deletes** the row rather than storing an empty one. A day
 * that was never marked and a day that was marked and then cleared are the same fact, and a
 * left-behind row would put them on a permanent record of a symptom the user does not have.
 */
suspend fun LogDao.markCycle(
    date: LocalDate,
    symptoms: CycleSymptoms,
    isPeriodStart: Boolean,
    at: LocalDateTime,
) {
    val dayKey = PlanDates.key(date)
    val existing = cycleRow(dayKey)
    if (symptoms == CycleSymptoms.NONE && !isPeriodStart) {
        existing?.let { delete(it) }
        return
    }
    put(
        (existing ?: CycleLog(dayKey = dayKey, stampedAt = at.epochMillis())).copy(
            symptoms = symptoms.name,
            isPeriodStart = isPeriodStart,
        ),
    )
}
