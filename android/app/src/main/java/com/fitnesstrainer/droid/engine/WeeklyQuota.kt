package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.PlanDates
import java.time.LocalDate
import kotlin.math.roundToInt

/**
 * Spreads a "three days a week" supplement across the week, and catches up when one is missed.
 *
 * A fixed set of days would make every miss permanent: skip Wednesday's iron and the week ends at
 * two doses with nothing having noticed. The target is weekly, so the question each morning is not
 * "is today an iron day" but "given what has been taken and how many days are left, is one due
 * today".
 *
 * Pure, like the other engines: it takes the week's ticks and the date, and returns an answer. No
 * Room, no clock of its own.
 *
 * The Kotlin twin of `ios/FitnessTrainer/Engine/WeeklyQuota.swift`.
 */
object WeeklyQuota {
    data class Status(
        /** Whether a dose is due today. */
        val due: Boolean,
        /** Doses taken so far this week, including today if it is ticked. */
        val taken: Int,
        /** Doses wanted across the week. */
        val target: Int,
        /**
         * True when the remaining days exactly equal the remaining doses — miss today and the week
         * cannot be recovered.
         */
        val mustCatchUp: Boolean,
    ) {
        /** "2 of 4 this week", for the row under the name. */
        val summary: String get() = "$taken of $target this week"
    }

    /**
     * Whether a quota supplement is due on [on].
     *
     * @param target doses wanted per week. 0 means "no quota — every day".
     * @param on the day being asked about.
     * @param takenDays `yyyy-MM-dd` keys this supplement was ticked on, any week.
     */
    fun status(target: Int, on: LocalDate, takenDays: Set<String>): Status {
        if (target <= 0) return Status(due = true, taken = 0, target = 0, mustCatchUp = false)

        val keys = PlanDates.week(on).map { PlanDates.key(it) }
        val todayKey = PlanDates.key(on)
        val todayIndex = keys.indexOf(todayKey).takeIf { it >= 0 } ?: 0

        val taken = keys.count { it in takenDays }
        val alreadyTakenToday = todayKey in takenDays
        val outstanding = target - taken

        // Done for the week, or already taken today: nothing more owed.
        if (outstanding <= 0 || alreadyTakenToday) {
            return Status(due = false, taken = taken, target = target, mustCatchUp = false)
        }

        // Days left including today. When the doses owed equal the days remaining, every remaining
        // day is mandatory — that is the catch-up the fixed schedule never did.
        val daysLeft = keys.size - todayIndex
        if (outstanding >= daysLeft) {
            return Status(due = true, taken = taken, target = target, mustCatchUp = true)
        }

        // Otherwise follow an even spread over the week, so four doses land Mon/Wed/Fri/Sun rather
        // than bunching into the first four days.
        return Status(
            due = todayIndex in preferredDays(target),
            taken = taken,
            target = target,
            mustCatchUp = false,
        )
    }

    /**
     * Evenly spaced day indices across a 7-day week: 4/week → Mon, Wed, Fri, Sun.
     *
     * [roundToInt] rather than [kotlin.math.round] because the tie has to break the way Swift's
     * `round` breaks it — away from zero, not to the nearest even integer. Five a week is the first
     * target where the two disagree.
     */
    fun preferredDays(target: Int): Set<Int> {
        if (target <= 0) return emptySet()
        if (target >= 7) return (0..6).toSet()
        val span = if (target - 1 == 0) 1 else target - 1
        return (0 until target).map { (it * 6.0 / span).roundToInt() }.toSet()
    }
}
