package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.Phase
import com.fitnesstrainer.droid.plan.PlanDates
import com.fitnesstrainer.droid.plan.Slot

/**
 * Which training session comes next, when the week is a circle rather than a grid.
 *
 * The weekday template says *what a good week looks like*, not *what today is*. Miss Monday's
 * lower day and the work does not disappear: it stays pending and is offered again on the
 * first day the muscles it needs have recovered. When every movable session has been done the
 * set re-opens, which is the wrap.
 *
 * Position is derived, never stored. The pending set is the phase's movable sessions minus the
 * ones already completed this week, read off the log rows a caller passes in. That is what
 * keeps this pure — and it survives a log export and re-import, which a stored cursor would
 * not. There is no new Room entity and no schema version for this.
 */
object Rotation {
    /**
     * Above this much outstanding recovery debt a muscle is treated as still resting. A
     * session every one of whose muscles is over it would be trained into a debt it cannot
     * use.
     */
    const val RESTING_THRESHOLD = 0.5

    /**
     * A session in the rotation, with the weekday the template files it under. The day is kept
     * so the reason line can say where it rolled from.
     */
    data class Candidate(val slot: Slot, val dayKey: String)

    data class Pick(
        val slot: Slot,
        /** The day the template plans it for. */
        val plannedDay: String,
        /** True when this is not the day the template plans it for. */
        val isRolled: Boolean,
        /** The rotation's own account of why this session and not another. */
        val reason: String,
    )

    // ---- The set ----

    /**
     * Sessions that can move: they credit a weekly exposure and are not booked at a clock time.
     * A `ref:` slot with a `time:` is a booking at the studio and stays on its day — rolling it
     * would offer a class that cannot be attended.
     */
    fun movable(phase: Phase): List<Candidate> =
        PlanDates.weekOrder.flatMap { key ->
            (phase.day(key)?.slots ?: emptyList())
                .filter { it.creditsExposure && it.isMovable }
                .map { Candidate(it, key) }
        }

    /**
     * The movable sessions still owed. Empty completions means the whole set is pending; a full
     * sweep re-opens it, which is the circle closing rather than the week ending.
     */
    fun pending(phase: Phase, completed: Set<String>): List<Candidate> {
        val all = movable(phase)
        val outstanding = all.filter { it.slot.title !in completed }
        return outstanding.ifEmpty { all }
    }

    // ---- Choosing ----

    /**
     * What a session is worth today: how far behind its muscles are, discounted by how much
     * recovery they still owe.
     *
     * The mean rather than the sum, which is the one thing that has to be right here — a
     * session naming ten muscles would otherwise beat a sharper one every time regardless of
     * what either is worth. `(1 + behind)` rather than `behind` so a session with nothing
     * behind still scores on how recovered it is, which is what makes the pick sane in a week
     * that is entirely on schedule.
     */
    fun score(
        candidate: Candidate,
        exercises: Map<String, Exercise>,
        deficit: Map<String, Int>,
        recovery: Map<String, Double>,
    ): Double {
        val muscles = candidate.slot.trainedMuscles(exercises)
        if (muscles.isEmpty()) return 0.0
        val total = muscles.sumOf { muscle ->
            val behind = (deficit[muscle] ?: 0).toDouble()
            val debt = recovery[muscle] ?: 0.0
            (1 + behind) * (1 - debt)
        }
        return total / muscles.size
    }

    /** Whether enough of a session's muscles have recovered to be worth loading. */
    fun isReady(
        candidate: Candidate,
        exercises: Map<String, Exercise>,
        recovery: Map<String, Double>,
    ): Boolean {
        val muscles = candidate.slot.trainedMuscles(exercises)
        if (muscles.isEmpty()) return true
        return muscles.any { (recovery[it] ?: 0.0) < RESTING_THRESHOLD }
    }

    /**
     * The session to offer, or null when everything pending is still recovering — which is a
     * real answer, not an error. [restingReason] is what the screen says instead.
     *
     * @param completed titles of movable sessions already finished this week.
     * @param deficit muscle -> weekly exposures behind, from [WeeklyDeficit.deficits].
     * @param recovery muscle -> outstanding recovery debt, from [MuscleHeat.debtByMuscle].
     * @param todayKey the weekday being asked about, so the pick knows if it rolled.
     */
    fun pick(
        phase: Phase,
        exercises: Map<String, Exercise>,
        completed: Set<String>,
        deficit: Map<String, Int>,
        recovery: Map<String, Double>,
        todayKey: String,
    ): Pick? {
        val candidates = pending(phase, completed).filter { isReady(it, exercises, recovery) }
        if (candidates.isEmpty()) return null

        // Today's own session wins a tie, then the template's order. Rolling has to be an
        // improvement, never a coin toss: an on-plan week where nothing is behind and nothing
        // is hot scores every candidate identically, and in that week the answer must be "do
        // what today says" rather than whichever session sorts first.
        val chosen = candidates.reduce { best, next ->
            val bestScore = score(best, exercises, deficit, recovery)
            val nextScore = score(next, exercises, deficit, recovery)
            when {
                nextScore > bestScore -> next
                nextScore < bestScore -> best
                next.dayKey == todayKey && best.dayKey != todayKey -> next
                else -> best // candidates are in template order, so the earlier one keeps it
            }
        }

        val rolled = chosen.dayKey != todayKey
        return Pick(
            slot = chosen.slot,
            plannedDay = chosen.dayKey,
            isRolled = rolled,
            reason = if (rolled) rolledReason(chosen, recovery, exercises) else "",
        )
    }

    /**
     * Why a session appears on a day that didn't plan it. Names the coldest muscles it covers,
     * since that is the actual argument for doing this one now.
     */
    private fun rolledReason(
        candidate: Candidate,
        recovery: Map<String, Double>,
        exercises: Map<String, Exercise>,
    ): String {
        val coldest = candidate.slot.trainedMuscles(exercises)
            .sortedWith(compareBy({ recovery[it] ?: 0.0 }, { it }))
            .take(2)
            .joinToString(" and ") { it.replace('_', ' ') }
        if (coldest.isEmpty()) {
            return "Rolled from ${candidate.dayKey} — still owed this week."
        }
        return "Rolled from ${candidate.dayKey}: $coldest are the most recovered of what's still owed."
    }

    /** Why nothing was offered, for the day the pending set is real but all of it is hot. */
    fun restingReason(phase: Phase, completed: Set<String>): String {
        val names = pending(phase, completed).take(2).joinToString(" and ") { it.slot.title }
        if (names.isEmpty()) return ""
        return "$names still owed, but the muscles they need are still recovering. Rest is the work today."
    }
}
