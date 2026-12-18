package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.Phase
import com.fitnesstrainer.droid.plan.PlanDates
import java.time.LocalDate

/**
 * How far behind the template this week is, muscle by muscle.
 *
 * Weekly targets are counted in **slot exposures**, never in sets — the set/rep schemes in the
 * catalog are prose and must not be parsed. This is half of what `Rotation` scores on; the
 * other half is recovery debt.
 *
 * Pure: no database, no clock of its own. Everything it needs is an argument.
 */
object WeeklyDeficit {
    /**
     * How many exposures the template expected of each muscle by [date], counting the days
     * *before* today — today has not happened yet, so owing today's work is not being behind.
     *
     * [includingToday] is for the rotation only: when choosing which session to run, today's
     * own session is owed as much as a missed one. Leaving it out made every earlier session
     * outscore it after a gap, and the template order handed every return to Monday. Mirrors
     * `AdaptiveEngine.expected(by:phase:includingToday:)` in ios.
     */
    fun expected(date: LocalDate, phase: Phase, includingToday: Boolean = false): Map<String, Int> {
        val todayIndex = PlanDates.weekOrder.indexOf(PlanDates.dayKey(date))
        if (todayIndex < 0) return emptyMap()
        val counts = mutableMapOf<String, Int>()
        for (key in PlanDates.weekOrder.take(if (includingToday) todayIndex + 1 else todayIndex)) {
            val day = phase.day(key) ?: continue
            for (slot in day.slots) {
                if (!slot.creditsExposure) continue
                for (muscle in slot.muscles) counts[muscle] = (counts[muscle] ?: 0) + 1
            }
        }
        return counts
    }

    /** muscle -> how many exposures behind the template we are, this week so far. */
    fun deficits(
        date: LocalDate,
        phase: Phase,
        history: List<TrainingRecord>,
        includingToday: Boolean = false,
    ): Map<String, Int> {
        val weekStart = PlanDates.startOfWeek(date)
        val actual = mutableMapOf<String, Int>()
        for (record in history) {
            val day = record.at.toLocalDate()
            if (day < weekStart || !day.isBefore(date)) continue
            for (muscle in record.muscles.toSet()) actual[muscle] = (actual[muscle] ?: 0) + 1
        }
        val out = mutableMapOf<String, Int>()
        for ((muscle, target) in expected(date, phase, includingToday)) {
            val behind = target - (actual[muscle] ?: 0)
            if (behind > 0) out[muscle] = behind
        }
        return out
    }
}
