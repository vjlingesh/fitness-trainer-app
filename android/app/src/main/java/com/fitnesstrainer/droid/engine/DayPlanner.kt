package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.DayEvent
import com.fitnesstrainer.droid.plan.DayShape
import com.fitnesstrainer.droid.plan.Meal
import com.fitnesstrainer.droid.plan.Modality
import com.fitnesstrainer.droid.plan.Monthly
import com.fitnesstrainer.droid.plan.PlanDates
import com.fitnesstrainer.droid.plan.Slot
import com.fitnesstrainer.droid.plan.Supplement
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import kotlin.math.abs

/**
 * Turns "you woke at 06:40" into a timed day.
 *
 * Pure, like [AdaptiveEngine]: no Room, no clock of its own, everything by argument. The rules
 * it encodes come from `day.yaml` and the catalog rather than from here — this only does the
 * arithmetic and the two placement rules that need to look at the whole day at once:
 *
 * 1. **Pinned wins.** A slot with a `time` is a booked class. Events anchored to the session
 *    hang off it, and the surrounding meals give it room.
 * 2. **Gaps are honoured.** Fibre supplement binds minerals, so its event declares a `gap` and gets
 *    pushed until it has that much clear air from every other supplement event.
 *
 * The Kotlin twin of `ios/FitnessTrainer/Engine/DayPlanner.swift`.
 */
object DayPlanner {
    data class PlannedEvent(
        val id: String,
        val kind: Kind,
        val title: String,
        val detail: String,
        val time: LocalDateTime,
        /** A booked class, which does not move. */
        val pinned: Boolean,
        /** Supplement ids or the meal slot this event ticks off, for the Today list. */
        val refs: List<String> = emptyList(),
        /**
         * For a routine: what ticking it warms. Empty for everything else.
         *
         * Carried through the planner so the Today row can write a log without going back to
         * the plan for it — the row already knows which event it is.
         */
        val muscles: List<String> = emptyList(),
        /**
         * Set when the day had no room meeting this event's spacing rule and everything in it
         * was optional. The row still shows, greyed and with the reason, but it does not fire a
         * reminder — an as-needed dose is worth skipping, not worth crowding one that isn't.
         */
        val deferred: Boolean = false,
        val deferredReason: String = "",
        /**
         * Already ticked, so [time] is when it actually happened rather than a plan. Settled
         * events never move, and everything spaced against them measures from the real time.
         */
        val settled: Boolean = false,
        /**
         * The user pinned this time for today, so it is fixed the way a settled event is — but
         * for a different reason. [settled] means "already ticked, this time is fact"; this
         * means "not done, and I said when".
         *
         * **Two flags because they are two questions.** One predicate answering two questions
         * has bitten this codebase repeatedly.
         */
        val moved: Boolean = false,
        /** True when the plan offers this rather than expecting it. */
        val optional: Boolean = false,
        /**
         * The user has already left for work by the time this would happen, and it travels — so it
         * is a thing to put in a bag rather than a thing to do now.
         *
         * Separate from [deferred], which means "there was nowhere in the day this could go".
         * This one *has* somewhere to go; it just isn't here.
         */
        val packed: Boolean = false,
        val packedReason: String = "",
    ) {
        enum class Kind { SUPPLEMENT, MEAL, SESSION, ROUTINE, WINDDOWN, SLEEP, WAKE }

        /** Nothing to be done at home any more, whichever way it went. */
        val missable: Boolean get() = packed || deferred
    }

    /** Kinds that count as resistance training, for the cold-plunge guard. */
    private val RESISTANCE = setOf("strength", "class")

    /**
     * Timeline order: by time, then waking first, then by id.
     *
     * **Waking leads its own timestamp.** Everything anchored to the morning is floored at the
     * wake time — nothing belongs before you were up — so on a late start the first several rows
     * all carry the same stamp, and a plain `(time, id)` sort buried "Awake" underneath the
     * breakfast it is supposed to anchor.
     *
     * `id` still breaks the remaining ties: two rows ticked in one sitting can carry the same
     * stamp to the second, and without it the pair could swap places between redraws.
     */
    private val ORDER = compareBy<PlannedEvent>(
        { it.time },
        { if (it.kind == PlannedEvent.Kind.WAKE) 0 else 1 },
        { it.id },
    )

    /**
     * The day, in order.
     *
     * @param date the day being planned
     * @param wake the logged wake stamp, or null to fall back to [DayShape.wakeDefault]
     * @param takenAt when each supplement was actually ticked today. Spacing measures from these
     *   rather than from the planned times, so a stack taken an hour late pushes the doses that
     *   have to stay clear of it.
     * @param overrides one-day changes to when a planned event happens, keyed by `day.yaml`
     *   event id. Replaces the anchor arithmetic for that event and bypasses its clamps: the
     *   caps model where the arithmetic should land, not what the user may choose.
     * @param monthly the periodic layer, and [recovery] the modalities it refs. Defaulted like
     *   the rest of this list, not because a real day plans without them, but because most of
     *   this file's own tests build a day out of just [shape].
     */
    fun plan(
        date: LocalDate,
        wake: LocalDateTime?,
        shape: DayShape,
        slots: List<Slot>,
        meals: List<Meal>,
        supplements: List<Supplement>,
        takenAt: Map<String, LocalDateTime> = emptyMap(),
        overrides: Map<String, LocalDateTime> = emptyMap(),
        monthly: Monthly = Monthly(),
        recovery: List<Modality> = emptyList(),
    ): List<PlannedEvent> {
        // Anchors use the wake stamp verbatim while the clamps are built on `date`, so a stamp
        // from another day would produce a day half in each. Projecting the time of day onto
        // `date` keeps the two coherent whatever the caller passes.
        val wakeTime = wake?.let { date.atTime(it.toLocalTime()) }
            ?: date.atTime(PlanDates.time(shape.wakeDefault))
        val bed = bedtime(shape, date)
        val sessionTime = firstSessionTime(slots, shape, wakeTime, date)

        val out = mutableListOf(
            PlannedEvent(
                id = "wake",
                kind = PlannedEvent.Kind.WAKE,
                title = "Awake",
                detail = "",
                time = wakeTime,
                pinned = true,
            ),
        )

        // Supplements claimed by name are dropped from their slot's group event, so casein
        // doesn't appear twice on a night it is needed.
        val claimed = shape.events
            .filter { it.kind == "supplement" }
            .mapNotNull { it.ref }
            .filter { it.isNotEmpty() }
            .toSet()

        for (event in shape.events) {
            // `days:` is empty on everything but the cold plunge. An event restricted to days it
            // isn't is not late — it doesn't happen.
            if (event.days.isNotEmpty() && PlanDates.dayKey(date) !in event.days) continue

            // The plunge's rule is that cold must not follow strength or a weighted class: it
            // blunts the growth signal for hours. A lift swapped onto a rest day makes the
            // plunge wrong, and the planned slots are what this can see — a session logged as a
            // swap is invisible here, and keeping it that way is what makes this pure.
            //
            // Deliberately not `creditsExposure`: that is also true for a mobility slot naming
            // exercise ids (banded prehab), which is not resistance training and not what this
            // rule is about.
            if (event.id == "cold_plunge" && slots.any { it.kind in RESISTANCE }) continue

            val anchor = anchorTime(event, wakeTime, bed, sessionTime) ?: continue
            val override = overrides[event.id]
            var placed = override ?: clamp(anchor.plusMinutes(event.offset.toLong()), event, date)

            // Morning mobility's offset is a medical floor, not a preference — intradiscal
            // pressure is about 240% of its resting value right on waking, and the event
            // deliberately carries no `latest:` cap for `clamp` to bypass. An override may push
            // it later (more time upright only discharges more pressure) but never earlier than
            // wake+offset would have placed it.
            if (event.id == "morning_mobility" && override != null) {
                placed = maxOf(placed, anchor.plusMinutes(event.offset.toLong()))
            }
            // A late wake can drag an event under its own `latest` cap and out the far side of
            // the morning; nothing belongs before you were awake. This floor applies to an
            // override too — you cannot have eaten before you got up.
            placed = maxOf(placed, wakeTime)
            // Eating ten minutes before a weighted circuit is worse than eating an hour before
            // it, so a meal landing too close to a booked class moves earlier — unless the user
            // placed it there on purpose, in which case adjusting it would report `moved` while
            // quietly showing a different time than the one they set.
            if (override == null && event.kind == "meal" && event.avoidClass > 0 && sessionTime != null) {
                val deadline = sessionTime.minusMinutes(event.avoidClass.toLong())
                if (placed > deadline && placed < sessionTime) placed = deadline
            }

            when (event.kind) {
                "supplement" -> {
                    val due = supplementsFor(event, supplements, claimed)
                    if (due.isEmpty()) continue
                    // Once every item in a group is ticked the event is history: show when it
                    // actually happened, and let the rest of the day space itself against that.
                    val ticks = due.mapNotNull { takenAt[it.id] }
                    val settled = ticks.size == due.size
                    out += PlannedEvent(
                        id = event.id,
                        kind = PlannedEvent.Kind.SUPPLEMENT,
                        title = due.joinToString(" · ") { it.name },
                        detail = event.note?.takeIf { it.isNotEmpty() }
                            ?: due.joinToString(" · ") { it.dose },
                        time = if (settled) (ticks.maxOrNull() ?: placed) else placed,
                        pinned = false,
                        refs = due.map { it.id },
                        settled = settled,
                        // `settled` wins over `moved` here, in the one place both are known,
                        // rather than in the row — which reads pinned/moved and has never heard
                        // of settled. Without this a settled group with a live override would
                        // show a recorded fact under the "I chose this" mark.
                        moved = override != null && !settled,
                    )
                }

                "meal" -> {
                    val meal = meals.firstOrNull { it.slot == event.ref } ?: continue
                    out += PlannedEvent(
                        id = event.id,
                        kind = PlannedEvent.Kind.MEAL,
                        title = meal.name,
                        detail = "${meal.proteinG} g protein · ${meal.kcal} kcal",
                        time = placed,
                        pinned = false,
                        refs = listOf(meal.slot),
                        moved = override != null,
                    )
                }

                "session" -> {
                    // Unbooked work — home strength, prehab, zone-2. Pinned classes are added
                    // afterwards at their own times. Two floating slots on one day are spaced
                    // half an hour apart rather than stacked on the same minute.
                    val floating = slots.filter { it.time.isNullOrEmpty() && it.kind != "rest" }
                    floating.forEachIndexed { index, slot ->
                        out += PlannedEvent(
                            id = "session.${slot.title}",
                            kind = PlannedEvent.Kind.SESSION,
                            title = if (slot.optional) "Optional: ${slot.title}" else slot.title,
                            detail = slot.detail,
                            time = placed.plusMinutes(index * 30L),
                            pinned = false,
                            refs = listOf(slot.title),
                            moved = override != null,
                        )
                    }
                }

                "routine" -> {
                    // A fixed daily block — the morning mobility work. Unlike a session it is
                    // not drawn from the week's template, so it still runs on a rest day. `refs`
                    // carries the exercise ids so the row can list them without the planner
                    // needing the exercise catalog.
                    out += PlannedEvent(
                        id = event.id,
                        kind = PlannedEvent.Kind.ROUTINE,
                        title = event.title.orEmpty(),
                        detail = event.note.orEmpty(),
                        time = placed,
                        pinned = false,
                        refs = event.exercises,
                        muscles = event.muscles,
                        moved = override != null,
                        optional = event.optional,
                    )
                }

                "winddown" -> out += PlannedEvent(
                    id = event.id,
                    kind = PlannedEvent.Kind.WINDDOWN,
                    title = "Wind down",
                    detail = event.note.orEmpty(),
                    time = placed,
                    pinned = false,
                    moved = override != null,
                )

                "sleep" -> out += PlannedEvent(
                    id = event.id,
                    kind = PlannedEvent.Kind.SLEEP,
                    title = "Sleep",
                    detail = "Same time every night",
                    time = placed,
                    pinned = false,
                    moved = override != null,
                )

                else -> continue
            }
        }

        // The periodic layer. Week-of-month lives in monthly.yaml rather than as a field on a
        // day.yaml event: day.yaml describes the shape of every day, and "third week of the
        // month" isn't that. Only items pinned to a weekday are placed — a count with no date
        // belongs on the More tab, since putting it on an arbitrary day invents one.
        val weekOfMonth = PlanDates.weekOfMonth(date)
        val dayKey = PlanDates.dayKey(date)
        val recoveryById = recovery.associateBy { it.id }
        for (week in monthly.weeks.filter { it.week == weekOfMonth }) {
            for (monthEvent in week.events.filter { it.day == dayKey }) {
                val modality = recoveryById[monthEvent.ref] ?: continue
                out += PlannedEvent(
                    id = "monthly.${monthEvent.ref}",
                    kind = PlannedEvent.Kind.ROUTINE,
                    title = modality.name,
                    detail = monthEvent.note.ifEmpty { modality.timingRule },
                    time = wakeTime.plusHours(4),
                    pinned = false,
                    optional = true,
                )
            }
        }

        for (slot in slots.filter { !it.time.isNullOrEmpty() }) {
            out += PlannedEvent(
                id = "session.${slot.title}",
                kind = PlannedEvent.Kind.SESSION,
                title = if (slot.optional) "Optional: ${slot.title}" else slot.title,
                detail = slot.detail,
                time = date.atTime(PlanDates.time(slot.time)),
                pinned = true,
                refs = listOf(slot.title),
            )
        }

        val spaced = separate(out.sortedWith(ORDER), shape, supplements, wakeTime, bed, date)
        return triageAgainstWork(spaced, shape, supplements, date)
    }

    /**
     * What is still doable once the user has left the house.
     *
     * A late wake pushes the morning later, and everything is already floored at the wake time,
     * so on a bad morning the plan cheerfully proposes breakfast at 09:20 on a day the user left at
     * 07:30. That is not a plan, it is a list of things that were never going to happen.
     *
     * So anything landing after the user leaves and before the user is home again gets triaged:
     *
     * - **Portable** — most supplements, which are pills in a bag — is marked [packed] and
     *   keeps its row. It says take it later rather than pretending it happens at home.
     * - **Everything else** — the morning mobility block, a home session, a cooked meal — is
     *   marked [deferred] with the reason. Mobility is not happening at a desk.
     *
     * A pinned row is left alone: a booked class at a clock time is not something the user does at
     * home, and the plan already knew where it was.
     *
     * Nothing here moves a time. The row stays where the arithmetic put it and gains a label,
     * because the useful reading is "this was due at 09:20, which is after you left" rather
     * than a tidied-up time that hides the collision.
     */
    private fun triageAgainstWork(
        events: List<PlannedEvent>,
        shape: DayShape,
        supplements: List<Supplement>,
        date: LocalDate,
    ): List<PlannedEvent> {
        val shift = shape.work.shift(PlanDates.dayKey(date)) ?: return events
        val start = runCatching { date.atTime(PlanDates.time(shift.start)) }.getOrNull() ?: return events
        val end = runCatching { date.atTime(PlanDates.time(shift.end)) }.getOrNull() ?: return events
        val leaveBy = start.minusMinutes(shape.work.commuteMinutes.toLong())
        val portable = supplements.filter { it.portable }.map { it.id }.toSet()
        val leaveClock = "%02d:%02d".format(leaveBy.hour, leaveBy.minute)

        return events.map { event ->
            // Out of the window entirely, already dealt with, or fixed by the studio.
            if (event.time < leaveBy || event.time > end) return@map event
            if (event.pinned || event.settled || event.deferred) return@map event

            val travels = when (event.kind) {
                PlannedEvent.Kind.SUPPLEMENT ->
                    event.refs.isNotEmpty() && event.refs.all(portable::contains)
                // A packed lunch is a real thing; a cooked breakfast at a desk is not, and the
                // catalog has no way to say which this is. Meals travel — the user is at work all
                // day and has to eat.
                PlannedEvent.Kind.MEAL -> true
                else -> false
            }

            if (travels) {
                event.copy(
                    packed = true,
                    packedReason = "Pack it — you leave at $leaveClock",
                )
            } else {
                event.copy(
                    deferred = true,
                    deferredReason = "Missed — you leave at $leaveClock",
                )
            }
        }
    }

    /**
     * Re-time done rows to when they actually happened, and re-sort.
     *
     * The timeline shows a done row at when it happened, not where the plan put it.
     *
     * **[PlannedEvent.Kind.SUPPLEMENT] is deliberately left alone.** [separate] already spaces
     * the gap-bearing doses against their settled neighbours, and re-timing one here — after
     * that pass — would undo the spacing it just computed.
     *
     * A pinned row settles like any other: a class ticked at 19:40 happened at 19:40, whatever
     * the studio booked. The pin stays on because it still says why the *plan* put it there and
     * why the row won't offer a move — that flag is about the booking, not about the time.
     */
    fun settling(
        events: List<PlannedEvent>,
        recorded: (PlannedEvent) -> LocalDateTime?,
    ): List<PlannedEvent> = events
        .map { event ->
            if (event.kind == PlannedEvent.Kind.SUPPLEMENT) return@map event
            val at = recorded(event) ?: return@map event
            event.copy(
                time = at,
                // The field means "this time is a fact", which is now true of this row.
                settled = true,
                // A fact outranks a plan-move: the row is where it happened, not where it was
                // put, so the "I chose this" mark would be describing the wrong thing.
                moved = false,
            )
        }
        .sortedWith(ORDER)

    // MARK: - Placement

    private fun anchorTime(
        event: DayEvent,
        wake: LocalDateTime,
        bed: LocalDateTime,
        session: LocalDateTime?,
    ): LocalDateTime? = when (event.anchor) {
        "wake" -> wake
        "bed" -> bed
        // Null on a day with nothing booked: the event drops.
        "class" -> session
        else -> null
    }

    /**
     * Bedtime: the same clock time every day, whatever time you got up.
     *
     * This used to be wake + 16h, which meant an 08:30 lie-in pushed bed to 00:30 and bought a
     * later morning tomorrow — the schedule drifting one late night at a time. Regular sleep
     * timing is worth more than topping every night up to eight hours, so a late wake now costs
     * a shorter night and nothing else.
     */
    fun bedtime(shape: DayShape, date: LocalDate): LocalDateTime =
        date.atTime(PlanDates.time(shape.bedTarget, LocalTime.of(23, 0)))

    private fun clamp(time: LocalDateTime, event: DayEvent, date: LocalDate): LocalDateTime {
        var out = time
        event.earliest?.takeIf { it.isNotEmpty() }?.let {
            out = maxOf(out, date.atTime(PlanDates.time(it)))
        }
        event.latest?.takeIf { it.isNotEmpty() }?.let {
            out = minOf(out, date.atTime(PlanDates.time(it)))
        }
        return out
    }

    /**
     * Move `gap`-declaring supplement events until they have clear air on both sides.
     *
     * Only supplements collide this way — a meal next to a fiber dose is fine, another
     * supplement is not. The search goes **both** directions and stays inside the event's own
     * window: an earlier forwards-only version walked the afternoon fiber dose past the dinner
     * supplements, past the magnesium, past the casein and out the far side of bedtime, which is
     * how fibre_supplement ended up scheduled for 00:30.
     */
    private fun separate(
        events: List<PlannedEvent>,
        shape: DayShape,
        supplements: List<Supplement>,
        wake: LocalDateTime,
        bed: LocalDateTime,
        date: LocalDate,
    ): List<PlannedEvent> {
        // An event is skippable when everything in it is as-needed: fibre_supplement on a low-veg day
        // has six other days to land on, and no reason to displace the magnesium.
        val optional = supplements.filter { it.frequency == "as_needed" }.map { it.id }.toSet()
        val declared = shape.events.filter { (it.gap ?: 0) > 0 }.associateBy { it.id }
        if (declared.isEmpty()) return events

        val out = events.toMutableList()
        for ((index, event) in out.withIndex()) {
            val declaration = declared[event.id] ?: continue
            // A dose already taken is a fact, not a proposal — rescheduling it would be telling
            // you to take it again at a tidier time. A dose the user moved by hand is the same:
            // they said when, and the neighbours are what should give way.
            if (event.settled || event.moved) continue
            val gap = (declaration.gap ?: 0).toLong()
            val others = out.filterIndexed { other, element ->
                other != index && element.kind == PlannedEvent.Kind.SUPPLEMENT
            }.map { it.time }

            // Never before waking, never after lights out, never outside this event's clamps.
            var lower = wake
            var upper = bed
            declaration.earliest?.takeIf { it.isNotEmpty() }?.let {
                lower = maxOf(lower, date.atTime(PlanDates.time(it)))
            }
            declaration.latest?.takeIf { it.isNotEmpty() }?.let {
                upper = minOf(upper, date.atTime(PlanDates.time(it)))
            }

            // Candidates: where it wants to be, then just clear of each neighbour on either
            // side. The closest feasible one wins, so the dose moves as little as it has to.
            val candidates = buildList {
                add(event.time)
                others.forEach {
                    add(it.plusMinutes(gap))
                    add(it.minusMinutes(gap))
                }
            }
            val feasible = candidates
                .filter { it >= lower && it <= upper }
                .filter { candidate -> others.all { minutesBetween(it, candidate) >= gap } }
                .minByOrNull { minutesBetween(it, event.time) }

            if (feasible == null) {
                // Nowhere in the day satisfies the spacing. If everything here is optional, skip
                // it today rather than taking it at a time that defeats the point — fiber that
                // blocks mineral absorption is worse than no fiber. Anything daily keeps its
                // honest time and its reminder; that call is not the planner's to make.
                if (event.refs.isNotEmpty() && event.refs.all(optional::contains)) {
                    out[index] = event.copy(
                        deferred = true,
                        deferredReason = "No ${gap / 60} h gap free today — skip it, tomorrow has room",
                    )
                }
                continue
            }
            if (feasible == event.time) continue
            out[index] = event.copy(time = feasible)
        }
        return out.sortedWith(ORDER)
    }

    // MARK: - Helpers

    private fun minutesBetween(a: LocalDateTime, b: LocalDateTime): Long =
        abs(java.time.Duration.between(a, b).toMinutes())

    private fun supplementsFor(
        event: DayEvent,
        all: List<Supplement>,
        claimed: Set<String>,
    ): List<Supplement> {
        val ref = event.ref
        if (!ref.isNullOrEmpty()) return all.filter { it.id == ref }
        return all.filter { it.daySlot == event.slot && it.id !in claimed }
    }

    /**
     * The day's first training session, which the pre/post-workout events hang off.
     *
     * A booked class supplies its own clock time. Home and gym strength days don't — they float
     * on the wake anchor like everything else — and requiring a pinned time here would silently
     * drop glycine, electrolytes and whey on every day whose training isn't a class, which is
     * the whole gym phase.
     */
    private fun firstSessionTime(
        slots: List<Slot>,
        shape: DayShape,
        wake: LocalDateTime,
        date: LocalDate,
    ): LocalDateTime? {
        val candidates = slots
            .filter { it.creditsExposure && !it.time.isNullOrEmpty() }
            .map { date.atTime(PlanDates.time(it.time)) }
            .toMutableList()

        val floatsTraining = slots.any { it.creditsExposure && it.time.isNullOrEmpty() }
        if (floatsTraining) {
            shape.events.firstOrNull { it.kind == "session" && it.anchor == "wake" }?.let { event ->
                val placed = clamp(wake.plusMinutes(event.offset.toLong()), event, date)
                candidates += maxOf(placed, wake)
            }
        }

        return candidates.minOrNull()
    }
}
