package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.data.MealLog
import com.fitnesstrainer.droid.data.MealTick
import com.fitnesstrainer.droid.data.SupplementTick
import com.fitnesstrainer.droid.plan.Meal
import com.fitnesstrainer.droid.plan.Micronutrient
import com.fitnesstrainer.droid.plan.Nutrients
import com.fitnesstrainer.droid.plan.Supplement
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * There are two ways of recording food and any caller reading one alone is wrong. This is the
 * only place they are combined, so this is where the rule gets pinned.
 */
class IntakeTest {
    private val day = "2026-08-29"

    private fun meal(slot: String, kcal: Int, protein: Int, calcium: Int = 0) = Meal(
        slot = slot,
        name = slot,
        proteinG = protein,
        kcal = kcal,
        nutrients = Nutrients.flat(kcal, protein, 0, 0, calcium),
    )

    private fun tick(slot: String) = MealTick(dayKey = day, slot = slot, stampedAt = 0)

    private fun log(slot: String, kcal: Int, protein: Int, calcium: Int = 0) = MealLog(
        dayKey = day,
        slot = slot,
        name = "logged $slot",
        kcal = kcal,
        proteinG = protein,
        calciumMg = calcium,
        stampedAt = 0,
    )

    private val planned = listOf(
        meal("breakfast", kcal = 400, protein = 27, calcium = 145),
        meal("lunch", kcal = 600, protein = 40),
    )

    // MARK: - The combining rule

    @Test
    fun `nothing recorded is an empty day`() {
        val today = Intake.food(planned, emptyList(), emptyList())
        assertTrue(today.nutrients.isEmpty)
        assertEquals(0, today.tickedCount)
    }

    @Test
    fun `a tick contributes the whole planned meal`() {
        // A planned meal carries all five numbers, so a tick is a complete contribution rather
        // than a partial one.
        val today = Intake.food(planned, listOf(tick("breakfast")), emptyList())
        assertEquals(400, today.nutrients.kcal)
        assertEquals(27, today.nutrients.macros.protein)
        assertEquals(145, today.nutrients.calciumMg)
        assertEquals(1, today.tickedCount)
    }

    @Test
    fun `a logged slot beats its own tick, so a photographed meal is not counted twice`() {
        // The bug this exists for: ticking breakfast and then photographing it.
        val today = Intake.food(
            planned,
            ticks = listOf(tick("breakfast")),
            logs = listOf(log("breakfast", kcal = 520, protein = 30)),
        )
        assertEquals("the log's numbers, not the sum of both", 520, today.nutrients.kcal)
        assertEquals(30, today.nutrients.macros.protein)
        assertEquals(0, today.tickedCount)
        assertEquals(1, today.loggedCount)
    }

    @Test
    fun `ticks fill in every slot with no log`() {
        val today = Intake.food(
            planned,
            ticks = listOf(tick("breakfast"), tick("lunch")),
            logs = listOf(log("breakfast", kcal = 520, protein = 30)),
        )
        assertEquals("logged breakfast plus ticked lunch", 520 + 600, today.nutrients.kcal)
        assertEquals(1, today.tickedCount)
    }

    @Test
    fun `an ad-hoc row never suppresses a tick and always adds`() {
        // It stands in for no planned meal — it is extra food, not a replacement.
        val today = Intake.food(
            planned,
            ticks = listOf(tick("breakfast")),
            logs = listOf(log(MealLog.ADHOC, kcal = 250, protein = 5)),
        )
        assertEquals(400 + 250, today.nutrients.kcal)
        assertEquals(1, today.tickedCount)
        assertEquals(1, today.adhocCount)
        assertEquals("ad-hoc is not a logged slot", 0, today.loggedCount)
    }

    @Test
    fun `two ad-hoc rows both count`() {
        val today = Intake.food(
            planned,
            ticks = emptyList(),
            logs = listOf(log(MealLog.ADHOC, 100, 2), log(MealLog.ADHOC, 150, 3)),
        )
        assertEquals(250, today.nutrients.kcal)
        assertEquals(2, today.adhocCount)
    }

    @Test
    fun `a log for a slot the plan does not have still counts`() {
        // The plan is not the only thing that can happen.
        val today = Intake.food(planned, emptyList(), listOf(log("second dinner", 700, 40)))
        assertEquals(700, today.nutrients.kcal)
    }

    // MARK: - Supplements

    private fun supplement(id: String, provides: Map<String, Double>) =
        Supplement(id = id, name = id, provides = provides)

    private fun supplementTick(id: String) =
        SupplementTick(dayKey = day, supplementId = id, takenAt = 0)

    @Test
    fun `a taken supplement contributes what it declares`() {
        // Food is not the only source of a micronutrient, and pretending otherwise understated
        // the day.
        val taken = Intake.fromSupplements(
            listOf(supplement("d3", mapOf("vitamin_d_iu" to 1000.0))),
            listOf(supplementTick("d3")),
        )
        assertEquals(1000, taken.micros["vitamin_d_iu"])
    }

    @Test
    fun `an untaken supplement contributes nothing`() {
        val taken = Intake.fromSupplements(
            listOf(supplement("d3", mapOf("vitamin_d_iu" to 1000.0))),
            emptyList(),
        )
        assertTrue(taken.isEmpty)
    }

    @Test
    fun `two sources of the same nutrient stack`() {
        // Which is the whole reason ceilings are tracked at all.
        val taken = Intake.fromSupplements(
            listOf(
                supplement("multi", mapOf("zinc_mg" to 15.0)),
                supplement("zinc", mapOf("zinc_mg" to 25.0)),
            ),
            listOf(supplementTick("multi"), supplementTick("zinc")),
        )
        assertEquals(40, taken.micros["zinc_mg"])
    }

    @Test
    fun `a supplement that declares nothing is skipped rather than counted as zero`() {
        val taken = Intake.fromSupplements(
            listOf(supplement("fish_oil", emptyMap())),
            listOf(supplementTick("fish_oil")),
        )
        assertTrue(taken.isEmpty)
    }

    // MARK: - Ceilings

    private val zinc = Micronutrient(id = "zinc_mg", label = "Zinc", unit = "mg", ceiling = 40.0)
    private val calcium =
        Micronutrient(id = "calcium_mg", label = "Calcium", unit = "mg", target = 1000.0)

    @Test
    fun `going over a ceiling is worth saying unprompted`() {
        val over = Intake.overCeiling(
            Nutrients(micros = Nutrients.Micros("zinc_mg" to 55)),
            listOf(zinc),
        )
        assertEquals(1, over.size)
        assertTrue("55" in over.single() && "40" in over.single())
    }

    @Test
    fun `sitting exactly on a ceiling is not over it`() {
        assertTrue(
            Intake.overCeiling(
                Nutrients(micros = Nutrients.Micros("zinc_mg" to 40)),
                listOf(zinc),
            ).isEmpty(),
        )
    }

    @Test
    fun `an unmet target is the ordinary state of a day and is not news`() {
        // Only ceilings. A target not yet reached at lunchtime is not a warning.
        assertTrue(
            Intake.overCeiling(
                Nutrients(micros = Nutrients.Micros("calcium_mg" to 200)),
                listOf(calcium),
            ).isEmpty(),
        )
    }
}
