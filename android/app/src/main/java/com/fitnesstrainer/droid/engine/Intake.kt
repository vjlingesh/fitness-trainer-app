package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.data.MealLog
import com.fitnesstrainer.droid.data.MealTick
import com.fitnesstrainer.droid.data.SupplementTick
import com.fitnesstrainer.droid.plan.Meal
import com.fitnesstrainer.droid.plan.Nutrients
import com.fitnesstrainer.droid.plan.Supplement

/**
 * What has actually been eaten today.
 *
 * **There are two ways of recording food and any caller reading one alone is wrong.** A tick
 * says "ate the planned thing"; a log says what was actually eaten. This is the only place they
 * are combined, and the rule is:
 *
 * - A logged slot beats its own tick, so a meal that was ticked and then photographed is
 *   counted once rather than twice.
 * - Ticks fill in every slot with no log.
 * - An ad-hoc row stands in for no planned meal, so it never suppresses anything and always
 *   adds.
 *
 * The iOS coach once reported an empty day over a ticked breakfast because it read the logs
 * alone. Keeping the combination in one function is what stops that recurring.
 */
object Intake {
    data class Today(
        val nutrients: Nutrients = Nutrients.ZERO,
        /** How many planned meals were counted from a tick rather than a log. */
        val tickedCount: Int = 0,
        val loggedCount: Int = 0,
        val adhocCount: Int = 0,
    )

    /**
     * The day's food, from the plan's meals plus whatever was recorded against them.
     *
     * A planned meal carries all five numbers, so a tick contributes a complete meal rather than
     * a partial one — which is why there is no "this total is incomplete" flag any more.
     */
    fun food(
        planned: List<Meal>,
        ticks: List<MealTick>,
        logs: List<MealLog>,
    ): Today {
        val loggedSlots = logs.filterNot { it.isAdhoc }.map { it.slot }.toSet()
        var total = Nutrients.ZERO
        var ticked = 0

        for (meal in planned) {
            // The log wins. Its own tick is the same meal recorded twice.
            if (meal.slot in loggedSlots) continue
            if (ticks.none { it.slot == meal.slot }) continue
            total += meal.nutrients
            ticked += 1
        }

        for (log in logs) total += log.nutrients

        return Today(
            nutrients = total,
            tickedCount = ticked,
            loggedCount = logs.count { !it.isAdhoc },
            adhocCount = logs.count { it.isAdhoc },
        )
    }

    /**
     * What the supplements taken today contribute.
     *
     * Food is not the only source of a micronutrient, and pretending otherwise understated the
     * day — the stack declares magnesium, vitamin D, K2, B6 and zinc, and several of them have
     * ceilings rather than targets.
     */
    fun fromSupplements(
        catalog: List<Supplement>,
        ticks: List<SupplementTick>,
    ): Nutrients {
        val byId = catalog.associateBy { it.id }
        var total = Nutrients.ZERO
        for (tick in ticks) {
            val supplement = byId[tick.supplementId] ?: continue
            if (supplement.provides.isEmpty()) continue
            total += Nutrients(
                micros = Nutrients.Micros(
                    supplement.provides.mapValues { (_, amount) -> amount.toInt() }
                        .filterValues { it != 0 },
                ),
            )
        }
        return total
    }

    /**
     * Micronutrients already over their daily ceiling, worth saying without being asked.
     *
     * Only ceilings, and only from what was actually taken: a target that has not been reached
     * yet is the ordinary state of a day in progress and is not news.
     */
    fun overCeiling(
        taken: Nutrients,
        catalog: List<com.fitnesstrainer.droid.plan.Micronutrient>,
    ): List<String> = catalog.mapNotNull { nutrient ->
        val ceiling = nutrient.ceiling ?: return@mapNotNull null
        val amount = taken.micros[nutrient.id]
        if (amount <= ceiling) return@mapNotNull null
        "${nutrient.label} $amount ${nutrient.unit} is over its $ceiling ${nutrient.unit} " +
            "daily ceiling"
    }
}
