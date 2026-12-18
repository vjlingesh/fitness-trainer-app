package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.data.CustomExercise
import com.fitnesstrainer.droid.data.SessionLog
import com.fitnesstrainer.droid.data.SetLog
import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.Plan
import com.fitnesstrainer.droid.plan.PlanDates
import com.fitnesstrainer.droid.plan.Slot
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.temporal.ChronoUnit

/**
 * Bridges the pure engine to the screens: turns logged rows into the history the engine wants,
 * and asks it the question.
 *
 * Takes the rows as arguments rather than querying for them, so a Compose screen collecting a
 * Room `Flow` recomposes because the rows changed — a query hidden in here would only redraw
 * by luck.
 */
object SessionResolver {
    private fun at(log: SessionLog, zone: ZoneId): LocalDateTime =
        Instant.ofEpochMilli(log.stampedAt).atZone(zone).toLocalDateTime()

    /**
     * Completed training within a window, for the weekly deficit.
     *
     * Filters on `countsAsTraining` — the question is whether a dose was delivered. A yin class
     * heats hips without crediting one, which is why [loadHistory] is a sibling rather than a
     * flag on this.
     */
    fun history(
        logs: List<SessionLog>,
        since: LocalDate,
        zone: ZoneId = ZoneId.systemDefault(),
    ): List<TrainingRecord> =
        logs.filter { it.countsAsTraining && PlanDates.date(it.dayKey) >= since }
            .map { TrainingRecord(at(it, zone), it.muscleList) }

    /**
     * Completed work that put load through a muscle, for recovery debt.
     *
     * **Sets win over the session's own muscle list where sets exist.** A row's stored
     * `muscles` is the plan's claim, fixed when the row was created; the sets are what was
     * actually performed — skipping the tibialis raises should leave the tibialis cold, and a
     * rest day interrupted with real lifting should heat what it worked even though the rest
     * slot names nothing. Rows that log no sets (every class, every ticked mobility slot) fall
     * back to the stored list, which is all they have.
     */
    fun loadHistory(
        logs: List<SessionLog>,
        sets: List<SetLog>,
        exercises: Map<String, Exercise>,
        customExercises: List<CustomExercise> = emptyList(),
        since: LocalDate,
        zone: ZoneId = ZoneId.systemDefault(),
    ): List<TrainingRecord> {
        val performed = performedBySession(sets, exercises, customExercises)
        return logs.mapNotNull { log ->
            if (PlanDates.date(log.dayKey) < since) return@mapNotNull null
            val muscles = musclesLoaded(log, performed)
            if (muscles.isEmpty()) return@mapNotNull null
            TrainingRecord(at(log, zone), muscles.toList(), TrainingRecord.intensity(log.kind))
        }
    }

    /**
     * Which muscles each session actually loaded, keyed by session id.
     *
     * Shared by [loadHistory] and [lastTrained] on purpose: they ask different questions about
     * the same fact, and two copies of this rule would drift apart.
     *
     * Hand-typed movements are merged into the lookup here rather than by the callers, for the
     * same reason: a session made entirely of them otherwise resolves to nothing and falls back
     * to the session's stored muscle list, which is the plan's claim rather than what was done.
     */
    private fun performedBySession(
        sets: List<SetLog>,
        exercises: Map<String, Exercise>,
        customExercises: List<CustomExercise> = emptyList(),
    ): Map<Long, Set<String>> {
        // The catalog spread second so its entries win a collision — Kotlin's `Map + Map` gives
        // the right-hand keys, which is what iOS states as `uniquingKeysWith: { catalog, _ in
        // catalog }`. The other order lets a stale hand-typed row shadow a real movement.
        val resolved = customExercises.associate { it.exerciseId to it.asExercise() } + exercises
        val performed = mutableMapOf<Long, MutableSet<String>>()
        for (set in sets) {
            val exercise = resolved[set.exerciseId] ?: continue
            if (exercise.muscles.isEmpty()) continue
            performed.getOrPut(set.sessionId) { mutableSetOf() }.addAll(exercise.muscles)
        }
        return performed
    }

    /**
     * The muscles one session loaded, or empty if it loaded nothing.
     *
     * Stands in for `countsAsLoad`, which cannot see the sets: a row naming no muscles and
     * logging no sets is still not load, and the same test drops a rest row that stayed rest.
     * An unknown `exerciseId` contributes nothing and falls through to the stored list — it
     * must never be read as "sets were logged and they worked nothing".
     */
    private fun musclesLoaded(log: SessionLog, performed: Map<Long, Set<String>>): Set<String> {
        if (!log.done) return emptySet()
        return performed[log.id].orEmpty().ifEmpty { log.muscleList.toSet() }
    }

    /**
     * Recovery debt per body-map group, for the figure.
     *
     * A composition of what already exists; it lives here so a screen does not have to work out
     * its own lookback window, which is a property of `body.yaml` rather than of the screen.
     *
     * [exercises] is a required argument and deliberately has no `plan.exercisesById` default:
     * this used to reach for the raw catalog itself while `AdvisoryState` handed `loadHistory`
     * the resolved one, so the map and the `muscle_hot` advisory could disagree about the same
     * muscle on the same morning. A default would let a caller silently go back to that.
     */
    fun heat(
        date: LocalDate,
        now: LocalDateTime,
        plan: Plan,
        logs: List<SessionLog>,
        sets: List<SetLog>,
        exercises: Map<String, Exercise>,
        customExercises: List<CustomExercise> = emptyList(),
        zone: ZoneId = ZoneId.systemDefault(),
    ): Map<String, Double> {
        val since = date.minusDays(MuscleHeat.lookbackHours(plan.body) / 24 + 1)
        // The body map's value, not the engine's: [MuscleHeat.heat] is raw debt, and the plates
        // want it graded. [MuscleHeat.debtByMuscle] is the other path, and it clamps instead.
        return MuscleHeat.heat(
            loadHistory(logs, sets, exercises, customExercises, since, zone),
            plan.body,
            now,
        ).mapValues { MuscleHeat.shown(it.value) }
    }

    /**
     * Whole days since each group was last loaded. **A group never hit is absent, not zero.**
     *
     * Those are different facts and the readiness ordering depends on telling them apart: a
     * group that recovered yesterday and one never trained at all both read as zero heat, and
     * only the second is actually neglected.
     */
    fun lastTrained(
        date: LocalDate,
        plan: Plan,
        logs: List<SessionLog>,
        sets: List<SetLog>,
        exercises: Map<String, Exercise>,
        customExercises: List<CustomExercise> = emptyList(),
    ): Map<String, Int> {
        val performed = performedBySession(sets, exercises, customExercises)
        val groupForMuscle = plan.body.groupForMuscle
        val out = mutableMapOf<String, Int>()
        for (log in logs) {
            val muscles = musclesLoaded(log, performed)
            if (muscles.isEmpty()) continue
            val days = ChronoUnit.DAYS.between(PlanDates.date(log.dayKey), date).toInt()
            // A future stamp owes nothing yet and is not a negative age.
            if (days < 0) continue
            for (group in muscles.mapNotNull { groupForMuscle[it] }.toSet()) {
                val existing = out[group]
                if (existing == null || days < existing) out[group] = days
            }
        }
        return out
    }

    /**
     * Which of the phase's movable sessions have already been done this week, by title.
     *
     * The question is "did I do this session", not "did it credit a training dose", so this
     * filters on `done` rather than on `countsAsTraining`: a movable slot naming exercise ids
     * can be `kind: mobility` (the shoulder prehab day) and its log row is mobility too.
     * Filtering on the training predicate would leave that session forever pending and the
     * rotation would offer it every day of the week.
     *
     * Titles, because that is the only identity a `SessionLog` and a `Slot` share.
     */
    fun completedRotationTitles(
        date: LocalDate,
        plan: Plan,
        logs: List<SessionLog>,
    ): Set<String> {
        val phase = plan.phase(PlanDates.key(date)) ?: return emptySet()
        val titles = Rotation.movable(phase).map { it.slot.title }.toSet()
        val weekStart = PlanDates.startOfWeek(date)
        return logs.filter {
            it.done && PlanDates.date(it.dayKey) >= weekStart && it.title in titles
        }.map { it.title }.toSet()
    }

    /**
     * The rotation's answer for [date], or null when the day plans no movable session and
     * nothing is owed — or when everything owed is still recovering.
     */
    fun recommendation(
        date: LocalDate,
        now: LocalDateTime,
        plan: Plan,
        logs: List<SessionLog>,
        sets: List<SetLog>,
        exercises: Map<String, Exercise>,
        customExercises: List<CustomExercise> = emptyList(),
        zone: ZoneId = ZoneId.systemDefault(),
    ): Rotation.Pick? {
        val phase = plan.phase(PlanDates.key(date)) ?: return null
        val weekStart = PlanDates.startOfWeek(date)
        val recoveryStart = date.minusDays(MuscleHeat.lookbackHours(plan.body) / 24 + 1)
        return Rotation.pick(
            phase = phase,
            exercises = exercises,
            completed = completedRotationTitles(date, plan, logs),
            deficit = WeeklyDeficit.deficits(
                date,
                phase,
                history(logs, weekStart, zone),
                includingToday = true,
            ),
            recovery = MuscleHeat.debtByMuscle(
                loadHistory(logs, sets, exercises, customExercises, recoveryStart, zone),
                plan.body,
                now,
            ),
            todayKey = PlanDates.dayKey(date),
        )
    }

    /**
     * The day's slots as they actually stand, with the rotation's answer folded in.
     *
     * One seam, so anything describing the day describes the same day. A rolled session
     * replaces the day's own movable slot where there is one, and is appended as an offer
     * where there isn't.
     */
    fun effectiveSlots(
        date: LocalDate,
        now: LocalDateTime,
        plan: Plan,
        logs: List<SessionLog>,
        sets: List<SetLog>,
        exercises: Map<String, Exercise>,
        customExercises: List<CustomExercise> = emptyList(),
        zone: ZoneId = ZoneId.systemDefault(),
    ): List<Slot> {
        val phase = plan.phase(PlanDates.key(date))
        val slots = phase?.day(PlanDates.dayKey(date))?.slots.orEmpty()
        val pick = recommendation(date, now, plan, logs, sets, exercises, customExercises, zone) ?: return slots
        if (!pick.isRolled) return slots
        if (slots.any { it.title == pick.slot.title }) return slots
        val index = slots.indexOfFirst { it.creditsExposure && it.isMovable }
        val offer = pick.slot.asOptionalOffer()
        if (index < 0) return slots + offer
        return slots.toMutableList().also { it[index] = offer }
    }
}
