package com.fitnesstrainer.droid.ui

import androidx.compose.runtime.Composable
import com.fitnesstrainer.droid.data.ExerciseProgressState
import com.fitnesstrainer.droid.engine.CycleSymptoms
import com.fitnesstrainer.droid.engine.ExerciseAdvisory
import com.fitnesstrainer.droid.engine.MuscleHeat
import com.fitnesstrainer.droid.engine.SessionResolver
import com.fitnesstrainer.droid.plan.Plan
import com.fitnesstrainer.droid.plan.PlanDates
import java.time.LocalDate
import java.time.LocalDateTime

/**
 * The day's advisory signals, gathered once per screen rather than once per movement.
 *
 * One helper rather than the same five reads in three screens: a screen that assembled its own
 * would eventually disagree with another about what today looks like, and the advisory would
 * then appear on Workout and not in the library for the same movement on the same morning.
 *
 * The recovery figure is [MuscleHeat.debtByMuscle]'s clamped 0..1 output and deliberately not
 * the body map's graded value — a `muscle_hot` threshold is authored against "fraction of the
 * recovery window still owed", which is what the engine's number has always meant.
 */
@Composable
fun rememberDaySignals(
    today: LocalDate,
    now: LocalDateTime,
    plan: Plan,
): ExerciseAdvisory.DaySignals {
    val windowStart = today.minusDays(MuscleHeat.lookbackHours(plan.body) / 24 + 1)
    val logs = rememberLogs(windowStart, today)
    val history = rememberProgressionHistory(today)
    val catalog = rememberResolvedCatalog(plan)
    val cycle = rememberCycle(today)

    return ExerciseAdvisory.DaySignals(
        recovery = MuscleHeat.debtByMuscle(
            SessionResolver.loadHistory(logs.sessions, logs.sets, catalog, logs.customExercises, windowStart),
            plan.body,
            now,
        ),
        phaseId = plan.phase(PlanDates.key(today))?.id.orEmpty(),
        pain = ExerciseAdvisory.worstPain(history.pain),
        held = history.states
            .filter { it.status == ExerciseProgressState.HELD }
            .map { it.exerciseId }
            .toSet(),
        // The one intentional divergence from ios, which has no cycle signal and passes null.
        cycle = CycleSymptoms.of(cycle?.symptoms),
    )
}
