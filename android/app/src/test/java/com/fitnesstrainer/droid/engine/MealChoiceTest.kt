package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.Meal
import com.fitnesstrainer.droid.plan.Nutrients
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MealChoiceTest {
    private fun meal(name: String, slot: String, kcal: Int, protein: Int, tags: List<String> = emptyList()) =
        Meal(
            slot = slot,
            name = name,
            kcal = kcal,
            proteinG = protein,
            tags = tags,
            nutrients = Nutrients(kcal = kcal, macros = Nutrients.Macros(protein = protein)),
        )

    private val planned = meal("Eggs + Oats", "breakfast", 430, 30)

    private val alternates = listOf(
        meal("Big Fry-Up", "breakfast", 700, 32),
        meal("Cottage Cheese Bowl", "breakfast", 400, 30),
        meal("Toast", "breakfast", 300, 8),
        meal("Chicken + Rice", "lunch", 500, 42),
    )

    @Test
    fun `only the asked-for slot is offered`() {
        val options = MealChoice.forSlot(alternates, "breakfast", planned, Nutrients())
        assertEquals(3, options.size)
        assertTrue(options.none { it.meal.slot == "lunch" })
    }

    @Test
    fun `options are ordered by what fits what is left, not by the planned meal`() {
        // The question being asked is "what fits the rest of my day", which stops being the
        // same question as "what resembles the plan" the moment anything has been eaten.
        val remaining = Nutrients(kcal = 400, macros = Nutrients.Macros(protein = 30))
        val options = MealChoice.forSlot(alternates, "breakfast", planned, remaining)
        assertEquals("Cottage Cheese Bowl", options.first().meal.name)
    }

    @Test
    fun `protein outweighs energy in the ordering`() {
        // Both are estimates, but protein is the target that's hard to hit and easy to miss by
        // choosing on appetite. A 300 kcal option that's 22 g short should not beat a 400 kcal
        // one that lands on the number.
        val remaining = Nutrients(kcal = 350, macros = Nutrients.Macros(protein = 30))
        val options = MealChoice.forSlot(alternates, "breakfast", planned, remaining)
        assertEquals("Cottage Cheese Bowl", options.first().meal.name)
        assertTrue(options.map { it.meal.name }.indexOf("Toast") > 0)
    }

    @Test
    fun `the delta is against the meal being replaced`() {
        val options = MealChoice.forSlot(alternates, "breakfast", planned, Nutrients())
        val fryUp = options.first { it.meal.name == "Big Fry-Up" }
        assertEquals(270, fryUp.kcalDelta)
        assertEquals(2, fryUp.proteinDelta)
    }

    @Test
    fun `a swap close enough to be noise says nothing`() {
        // Printing "+12 kcal" on every row trains the eye to skip the one that says +270.
        val options = MealChoice.forSlot(alternates, "breakfast", planned, Nutrients())
        assertNull(options.first { it.meal.name == "Cottage Cheese Bowl" }.caption)
        assertNotNull(options.first { it.meal.name == "Big Fry-Up" }.caption)
    }

    @Test
    fun `a slot with nothing written down returns nothing rather than everything`() {
        assertEquals(emptyList<MealChoice.Option>(), MealChoice.forSlot(alternates, "dinner", null, Nutrients()))
    }
}
