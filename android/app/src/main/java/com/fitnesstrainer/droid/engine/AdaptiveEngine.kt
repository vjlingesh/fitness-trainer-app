package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.Phase
import com.fitnesstrainer.droid.plan.PlanDates
import com.fitnesstrainer.droid.plan.Slot
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime

/**
 * Decides what today's session should be, given what actually happened this week.
 *
 * Pure: no Room, no clock of its own, no Compose. Everything it needs is an argument, which is
 * what makes it unit-testable. The Kotlin twin of `ios/FitnessTrainer/Engine/AdaptiveEngine.swift`,
 * deliberately file-for-file.
 */
object AdaptiveEngine {
    /**
     * The most sessions to train in one week. Chasing muscle coverage must not turn into seven
     * hard days.
     */
    const val HARD_DAY_CAP = 5

    /** A rest day is only interrupted when a muscle is this many exposures behind. */
    const val REST_DAY_INTERRUPT_THRESHOLD = 2

    /**
     * Outstanding recovery debt at or above which a muscle counts as "still resting" for wording
     * and for the rest-day guard. Half a window: past that a muscle has had the larger part of
     * its recovery and a second dose is a judgement call, not a mistake.
     */
    const val RESTING_THRESHOLD = 0.5

    /**
     * What an advised-against exercise's score is multiplied by while the engine is choosing
     * between candidates. A discount and not an exclusion, exactly as `recovery` is: a muscle
     * three exposures behind and advised against should still beat one that is neither. What
     * changes is which of two otherwise-equal candidates gets reached for.
     */
    const val ADVISORY_DISCOUNT = 0.25

    /** How many exercises a rebuilt session contains. */
    const val MIN_EXERCISES = 5
    const val MAX_EXERCISES = 8

    /**
     * What a covered muscle is worth when it is *not* in the remaining deficit, under a time box
     * only.
     *
     * Compound preference is already most of [score]: `base` sums over the exercise's muscles,
     * so a three-muscle lift already scores roughly three times a curl when all three are
     * behind. A muscle-count multiplier on top would count compoundness twice and could
     * plausibly outrank deficit. The real gap is narrower — a compound covering three muscles
     * where only one is behind scores the same as an isolation on that one, though under time
     * pressure it trains the other two for free.
     *
     * 0.2 sits well below one exposure of real deficit (1.0), so this breaks ties and can never
     * promote an exercise over one that is actually behind.
     */
    const val COVERAGE_BONUS = 0.2

    data class Session(
        /** The template slot this is based on. Null only when nothing is scheduled at all. */
        val slot: Slot?,
        /** Exercises to perform. Empty for classes and rest days. */
        val exercises: List<Exercise>,
        /** Why this differs from the template. Empty when it doesn't. */
        val reason: String,
        /** True when exercises were substituted to cover a deficit. */
        val isSwap: Boolean,
        /** True when this is an extra session offered on a day that is normally off. */
        val isOptionalOffer: Boolean,
        /**
         * How the session was fitted to a time box, when one is in force and actually removed
         * something. Kept out of [reason] because the two mean different things and are
         * coloured differently: [reason] is about deficit and earns the oxide accent, this is a
         * fact about the calendar and must not.
         *
         * Last rather than beside [reason] as it is in the Swift twin, where the memberwise
         * initialiser fixed its position. Six call sites here pass the first three positionally,
         * and reflowing them to named arguments to match would be exactly the churn
         * `.editorconfig` turns rules off to avoid.
         */
        val fitNote: String = "",
    ) {
        val title: String get() = slot?.title ?: "Rest"

        /**
         * What a log row for this session should record, as opposed to what the template says.
         *
         * The two differ on an interrupted rest day: the slot is `Rest + Recovery`, which names
         * no muscles and is not a resistance kind, while the session itself is real strength work
         * the engine built out of the deficit. A row written from the slot alone was neither
         * `countsAsLoad` nor `countsAsTraining`, so a rest-day session that actually happened left
         * the body map cold and the deficit unpaid.
         */
        val logKind: String
            get() {
                val slot = slot ?: return "strength"
                return if (slot.kind == "rest" && exercises.isNotEmpty()) "strength" else slot.kind
            }

        /**
         * **Empty, not null, is the case that mattered.** The rest slot exists and declares no
         * muscles, so a `slot?.muscles ?: derived` would never reach its fallback.
         */
        val logMuscles: List<String>
            get() {
                val declared = slot?.muscles.orEmpty()
                if (declared.isNotEmpty()) return declared
                return exercises.flatMap { it.muscles }.distinct().sorted()
            }
    }

    // MARK: - Deficits

    /**
     * Exposures each muscle should have had by the start of [date], from the template. Today is
     * excluded: today has not happened yet, so it cannot be behind.
     */
    fun expected(date: LocalDate, phase: Phase, includingToday: Boolean = false): Map<String, Int> {
        val order = listOf("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun")
        val todayIndex = order.indexOf(PlanDates.dayKey(date))
        if (todayIndex < 0) return emptyMap()
        val counts = mutableMapOf<String, Int>()
        for (key in order.subList(0, if (includingToday) todayIndex + 1 else todayIndex)) {
            val day = phase.day(key) ?: continue
            for (slot in day.slots.filter { it.creditsExposure }) {
                for (muscle in slot.muscles) counts[muscle] = (counts[muscle] ?: 0) + 1
            }
        }
        return counts
    }

    /**
     * muscle -> how many exposures behind the template we are, this week so far.
     *
     * [until] is the cutoff for what counts as already done, and it defaults to the end of
     * [date] — so **today's own logged work pays down today's deficit** (FT-029). This side
     * used to cut off at `date.atStartOfDay()`, which meant a session logged this morning was
     * invisible all afternoon and the app told the user they were behind on work they had already
     * done. iOS never had the bug because its `date` is a `Date` carrying a time of day and it
     * filters `record.date < date`; the divergence was `LocalDate` losing the time, not a
     * decision. Nothing on either side pinned it, which is how the two drifted silently.
     *
     * Note this is not the same rule as [expected] excluding today. Today's *planned* slots are
     * not yet owed; today's *logged* work is real and already done. Both hold at once, and
     * collapsing them is what produced the bug.
     */
    fun deficits(
        date: LocalDate,
        phase: Phase,
        history: List<TrainingRecord>,
        until: LocalDateTime = date.atTime(LocalTime.MAX),
        includingToday: Boolean = false,
    ): Map<String, Int> {
        val weekStart = PlanDates.startOfWeek(date).atStartOfDay()
        val actual = mutableMapOf<String, Int>()
        for (record in history) {
            if (record.at < weekStart || record.at >= until) continue
            for (muscle in record.muscles.toSet()) actual[muscle] = (actual[muscle] ?: 0) + 1
        }
        val out = mutableMapOf<String, Int>()
        for ((muscle, target) in expected(date, phase, includingToday)) {
            val behind = target - (actual[muscle] ?: 0)
            if (behind > 0) out[muscle] = behind
        }
        return out
    }

    /** Distinct days already trained hard this week. */
    fun hardDays(date: LocalDate, history: List<TrainingRecord>): Int {
        val weekStart = PlanDates.startOfWeek(date).atStartOfDay()
        return history.filter { it.at >= weekStart }.map { it.at.toLocalDate() }.toSet().size
    }

    // MARK: - Session selection

    /**
     * [recovery] is muscle name -> outstanding recovery debt, 0..1, as
     * [MuscleHeat.debtByMuscle] computes it. Empty means "don't weigh recovery", which is what a
     * caller with no body map passes. It never blocks a booked class — a booking stands
     * regardless — but it steers two things rather than one: which exercises get swapped in, and,
     * through [Rotation], *which session runs at all*.
     *
     * [completed] is the titles of movable sessions already finished this week. It is what makes
     * the rotation a circle rather than a fixed order, and passing it empty is only correct at
     * the start of a week: an empty set means every session is still owed.
     */
    fun session(
        date: LocalDate,
        phase: Phase,
        exercises: Map<String, Exercise>,
        history: List<TrainingRecord>,
        recovery: Map<String, Double> = emptyMap(),
        completed: Set<String> = emptySet(),
        advisedAgainst: Set<String> = emptySet(),
        timeBudget: Int? = null,
        protected: Set<String> = emptySet(),
    ): Session {
        val todayKey = PlanDates.dayKey(date)
        val slots = phase.day(todayKey)?.slots.orEmpty()
        val deficit = deficits(date, phase, history)
        val alreadyHard = hardDays(date, history)

        // A booking is at a clock time in a room, so it is the day's training whatever the
        // rotation would rather do. It resolves exactly as it always has.
        val booked = slots.firstOrNull { it.creditsExposure && !it.isMovable }
        if (booked != null) {
            return resolve(
                booked,
                deficit,
                exercises,
                recovery,
                alreadyHard,
                isOffer = false,
                prefix = "",
                advisedAgainst = advisedAgainst,
                timeBudget = timeBudget,
                protected = protected,
            )
        }

        val pick = Rotation.pick(
            phase = phase,
            exercises = exercises,
            completed = completed,
            // Today's own session counts as owed when choosing between sessions; see expected.
            deficit = deficits(date, phase, history, includingToday = true),
            recovery = recovery,
            todayKey = todayKey,
        )

        // The day plans a movable session. The rotation may hand back that same session, or an
        // earlier one that was missed and whose muscles are now the more recovered.
        val planned = slots.firstOrNull { it.creditsExposure && it.isMovable }
        if (planned != null) {
            if (pick == null) {
                return Session(
                    slot = planned,
                    exercises = emptyList(),
                    reason = Rotation.restingReason(phase, completed),
                    isSwap = false,
                    isOptionalOffer = true,
                )
            }
            return resolve(
                pick.slot,
                deficit,
                exercises,
                recovery,
                alreadyHard,
                isOffer = false,
                prefix = pick.reason,
                advisedAgainst = advisedAgainst,
                timeBudget = timeBudget,
                protected = protected,
            )
        }

        return restDay(
            slots,
            pick,
            deficit,
            exercises,
            alreadyHard,
            recovery,
            advisedAgainst,
            timeBudget,
            protected,
        )
    }

    /**
     * Turn a chosen slot into a session: keep it as planned, or rebuild its working sets around
     * what's behind. [prefix] is the rotation's account of why this session, which sits in front
     * of any exercise-level swap note.
     */
    private fun resolve(
        slot: Slot,
        deficit: Map<String, Int>,
        exercises: Map<String, Exercise>,
        recovery: Map<String, Double>,
        alreadyHard: Int,
        isOffer: Boolean,
        prefix: String,
        advisedAgainst: Set<String>,
        timeBudget: Int? = null,
        protected: Set<String> = emptySet(),
    ): Session {
        if (alreadyHard >= HARD_DAY_CAP) {
            return Session(
                slot = slot,
                exercises = emptyList(),
                reason = "$alreadyHard hard days already this week. Keep today light — " +
                    "recovery is where the muscle gets built.",
                isSwap = false,
                isOptionalOffer = true,
            )
        }

        val planned = slot.exerciseIds.mapNotNull { exercises[it] }

        fun joined(tail: String) = listOf(prefix, tail).filter { it.isNotEmpty() }.joinToString(" ")

        // A booked class can't be rewritten, so it stands even when something is behind.
        if (!slot.logsSets) {
            val note = if (deficit.isEmpty()) {
                ""
            } else {
                "Behind on ${behindList(deficit)} — the next open strength slot will pick it up."
            }
            return Session(slot, planned, joined(note), isSwap = false, isOptionalOffer = isOffer)
        }

        // A time box has to rebuild even when nothing is behind: a thirty-minute day with a
        // clean week would otherwise still list all eight planned exercises, which is the exact
        // failure this feature exists to prevent.
        if (deficit.isEmpty() && timeBudget == null) {
            return Session(slot, planned, joined(""), isSwap = false, isOptionalOffer = isOffer)
        }

        val rebuilt = rebuild(planned, deficit, exercises, recovery, advisedAgainst, timeBudget, protected)
        if (rebuilt == planned) {
            return Session(slot, planned, joined(""), isSwap = false, isOptionalOffer = isOffer)
        }
        val added = rebuilt.filter { new -> planned.none { it.id == new.id } }
        val patterns = added.mapNotNull { it.pattern }.distinct().joinToString(" + ")
        // This branch is also reached for a rebuild that only *trims* — a planned exercise whose
        // muscles are already covered is dropped and nothing replaces it — and saying "Swapped
        // in" there produced a sentence with two holes in it: the pattern list and the behind
        // list are both empty. Rare before time-boxing, routine after it.
        val swapNote = if (added.isEmpty()) {
            ""
        } else {
            "Swapped in $patterns: ${behindList(deficit)} behind this week." +
                restingNote(deficit, recovery)
        }
        return Session(
            slot = slot,
            exercises = rebuilt,
            reason = joined(swapNote),
            isSwap = added.isNotEmpty(),
            isOptionalOffer = isOffer,
            fitNote = fitNote(timeBudget, planned.size, rebuilt.size),
        )
    }

    /**
     * A day the template gives no training slot: a rest day, or a mobility-only day.
     *
     * A mobility day is where a rolled session most wants to land — the day is light and
     * something is still owed — so a pick is offered there whenever one is ready. A `rest` day
     * keeps its guard: rest is only interrupted for something meaningfully behind, because no
     * rest plus a dose the muscle can't use is the worst of both.
     */
    private fun restDay(
        slots: List<Slot>,
        pick: Rotation.Pick?,
        deficit: Map<String, Int>,
        exercises: Map<String, Exercise>,
        alreadyHard: Int,
        recovery: Map<String, Double>,
        advisedAgainst: Set<String>,
        timeBudget: Int? = null,
        protected: Set<String> = emptySet(),
    ): Session {
        val worst = deficit.values.maxOrNull() ?: 0
        val slot = slots.firstOrNull()
        val isRestDay = slots.any { it.kind == "rest" } || slots.isEmpty()

        if (alreadyHard >= HARD_DAY_CAP) {
            return Session(slot, emptyList(), "", isSwap = false, isOptionalOffer = false)
        }

        // The rotation has something ready and today is light rather than a declared rest day:
        // offer the pending session itself, which is the work that is actually owed.
        if (pick != null && !isRestDay) {
            return resolve(
                pick.slot.asOptionalOffer(),
                deficit,
                exercises,
                recovery,
                alreadyHard,
                isOffer = true,
                prefix = pick.reason.ifEmpty { "Not planned for today, but it's what's owed." },
                advisedAgainst = advisedAgainst,
                timeBudget = timeBudget,
                protected = protected,
            )
        }

        if (worst < REST_DAY_INTERRUPT_THRESHOLD) {
            return Session(slot, emptyList(), "", isSwap = false, isOptionalOffer = false)
        }

        // Interrupting a rest day to train something that is still recovering is the worst of
        // both: no rest, and a dose the muscle can't use. Only offer when at least one muscle
        // that is behind has actually recovered.
        val recovered = deficit.keys.filter { (recovery[it] ?: 0.0) < RESTING_THRESHOLD }
        if (recovered.isEmpty()) {
            return Session(
                slot = slot,
                exercises = emptyList(),
                reason = "${behindList(deficit)} are behind, but still recovering. " +
                    "Rest is the work today.",
                isSwap = false,
                isOptionalOffer = false,
            )
        }

        // A ready rotation pick is a better answer than an invented exercise list, because it is
        // a session the plan actually contains, warm-up and cool-down included.
        if (pick != null) {
            return resolve(
                pick.slot.asOptionalOffer(),
                deficit,
                exercises,
                recovery,
                alreadyHard,
                isOffer = true,
                prefix = "Optional: ${behindList(deficit)} are $worst sessions behind.",
                advisedAgainst = advisedAgainst,
                timeBudget = timeBudget,
                protected = protected,
            )
        }

        val offered = rebuild(emptyList(), deficit, exercises, recovery, advisedAgainst, timeBudget, protected)
        return Session(
            slot = slot,
            exercises = offered,
            reason = "Optional: ${behindList(deficit)} are $worst sessions behind. " +
                "Do this only if you feel fresh." + restingNote(deficit, recovery),
            isSwap = false,
            isOptionalOffer = true,
        )
    }

    // MARK: - Rebuilding

    /**
     * Greedily choose exercises that cover the largest deficits, keeping any planned exercise
     * that already helps.
     *
     * [recovery] discounts a muscle's deficit by how much of its window is still outstanding, so
     * of two exercises covering equal deficits the one hitting the recovered muscle wins. It
     * **discounts rather than excludes** on purpose: a muscle three exposures behind and
     * half-recovered should still beat one that is neither.
     */
    fun rebuild(
        planned: List<Exercise>,
        deficit: Map<String, Int>,
        exercises: Map<String, Exercise>,
        recovery: Map<String, Double> = emptyMap(),
        advisedAgainst: Set<String> = emptySet(),
        timeBudget: Int? = null,
        protected: Set<String> = emptySet(),
    ): List<Exercise> {
        val remaining = deficit.toMutableMap()
        val chosen = mutableListOf<Exercise>()
        val boxed = timeBudget != null

        // Keep planned exercises that hit something we're behind on, plus prehab work, which is
        // there for rehab or injury prevention and must never be dropped, plus any movement a
        // phase benchmark is chasing. The last two are floors, not scores: a time box may not
        // substitute away a rehab isolation movement however tight it gets.
        for (exercise in planned) {
            if (score(exercise, remaining, recovery, advisedAgainst, boxed) > 0 ||
                exercise.prehabFor.isNotEmpty() ||
                exercise.id in protected
            ) {
                chosen += exercise
                consume(exercise, remaining)
            }
        }

        val target = timeBudget?.let { TimeBox.exerciseCount(it) }
            ?: minOf(MAX_EXERCISES, maxOf(MIN_EXERCISES, planned.size))
        val pool = exercises.values
            .filter { it.plannable && it.pattern != "cardio" && it.pattern != "mobility" }
            .sortedBy { it.id } // deterministic ordering for equal scores

        while (chosen.size < target) {
            val candidates = pool.filter { candidate -> chosen.none { it.id == candidate.id } }
            val best = candidates.maxByOrNull {
                score(it, remaining, recovery, advisedAgainst, boxed)
            } ?: break
            if (score(best, remaining, recovery, advisedAgainst, boxed) <= 0 && chosen.isNotEmpty()) break
            chosen += best
            consume(best, remaining)
        }

        // Fall back to the planned session rather than returning something threadbare.
        return chosen.ifEmpty { planned }
    }

    /**
     * A muscle's worth to today's session: how far behind it is, discounted by how much recovery
     * it still owes. A fully-rested muscle counts its whole deficit; one loaded an hour ago
     * counts almost none of it.
     */
    private fun score(
        exercise: Exercise,
        remaining: Map<String, Int>,
        recovery: Map<String, Double>,
        advisedAgainst: Set<String> = emptySet(),
        timeBoxed: Boolean = false,
    ): Double {
        val base = exercise.muscles.sumOf { muscle ->
            val behind = (remaining[muscle] ?: 0).toDouble()
            behind * (1 - (recovery[muscle] ?: 0.0))
        }
        // Muscles trained for free — covered, but not in the remaining deficit. Worth noticing
        // only when minutes are the binding constraint.
        //
        // `base > 0` is load-bearing, not a guard against nothing. The bonus breaks ties between
        // exercises that both pay down the deficit; without this condition it would hand a
        // positive score to an exercise that addresses none of it, which makes `score > 0` always
        // true under a box and quietly disables both the keep-rule's trim and the loop's early
        // exit. A tie-breaker must not create value from nothing.
        val free = if (timeBoxed && base > 0) {
            COVERAGE_BONUS * exercise.muscles.count { remaining[it] == null }
        } else {
            0.0
        }
        val total = base + free
        return if (exercise.id in advisedAgainst) total * ADVISORY_DISCOUNT else total
    }

    private fun consume(exercise: Exercise, remaining: MutableMap<String, Int>) {
        for (muscle in exercise.muscles) {
            val left = remaining[muscle] ?: continue
            if (left - 1 <= 0) remaining.remove(muscle) else remaining[muscle] = left - 1
        }
    }

    // MARK: - Wording

    /**
     * Names the muscles that are behind but were passed over because they are still recovering,
     * so the reason line says why the obvious swap didn't happen. Empty when nothing was held
     * back, so it appends to any sentence safely.
     */
    fun restingNote(deficit: Map<String, Int>, recovery: Map<String, Double>): String {
        val resting = deficit.keys.filter { (recovery[it] ?: 0.0) >= RESTING_THRESHOLD }.sorted()
        if (resting.isEmpty()) return ""
        val names = resting.take(3).joinToString(", ") { it.replace('_', ' ') }
        return " Left $names alone — still recovering."
    }

    /**
     * Says the session was fitted to a time box, but only when the box actually removed
     * something. A sixty-minute box on a five-exercise session says nothing, because nothing
     * happened.
     */
    fun fitNote(timeBudget: Int?, plannedCount: Int, builtCount: Int): String =
        if (timeBudget != null && builtCount < plannedCount) {
            "Fitted to $timeBudget min — trimmed to $builtCount."
        } else {
            ""
        }

    /** The three worst-hit muscles, most behind first, in readable form. */
    fun behindList(deficit: Map<String, Int>): String = deficit.entries
        .sortedWith(compareByDescending<Map.Entry<String, Int>> { it.value }.thenBy { it.key })
        .take(3)
        .joinToString(", ") { it.key.replace('_', ' ') }
}
