package com.fitnesstrainer.droid.ai

import com.fitnesstrainer.droid.plan.Nutrients
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlinx.serialization.json.Json as KJson

class MealEstimatorTest {
    private val context = MealEstimator.Context(
        targets = Nutrients.flat(kcal = 2000, protein = 140, carbs = 200, fat = 60, calciumMg = 1000),
        slot = "lunch",
    )

    private fun promptOf(messages: List<OpenRouterClient.Message>) =
        messages.first { it.role == OpenRouterClient.Message.Role.USER }.text

    // MARK: - What the model is told

    @Test
    fun `the slot is stated, because portion norms differ sharply by meal`() {
        assertTrue("Meal slot: lunch" in promptOf(MealEstimator.messages("", emptyList(), context)))
    }

    @Test
    fun `calcium is named as a micronutrient in the prompt itself`() {
        // The one sentence that stops the model reporting it as a macro.
        val prompt = promptOf(MealEstimator.messages("", emptyList(), context))
        assertTrue("a micronutrient, not a macro" in prompt)
    }

    @Test
    fun `the plan for the slot is offered but not asserted`() {
        val prompt = promptOf(
            MealEstimator.messages("", emptyList(), context.copy(plannedMeal = "Dal and rice")),
        )
        assertTrue("Dal and rice" in prompt)
        assertTrue("may differ" in prompt)
    }

    @Test
    fun `with no photo the model is told to say so`() {
        // Otherwise it invents a confidence it has no basis for.
        val prompt = promptOf(MealEstimator.messages("two rotis", emptyList(), context))
        assertTrue("no photo" in prompt)
        assertTrue("uncertainty" in prompt)
    }

    @Test
    fun `with a photo that instruction is absent`() {
        val prompt = promptOf(
            MealEstimator.messages("", listOf(byteArrayOf(1, 2, 3)), context),
        )
        assertFalse("There is no photo" in prompt)
    }

    @Test
    fun `the image is carried on the user message`() {
        val messages = MealEstimator.messages("", listOf(byteArrayOf(1, 2, 3)), context)
        assertEquals(1, messages.first { it.role == OpenRouterClient.Message.Role.USER }.images.size)
    }

    @Test
    fun `the user's own corrected meals are offered as the portion guide`() {
        // Cheap context, and worth more than a better prompt for anything eaten twice.
        val prompt = promptOf(
            MealEstimator.messages(
                "",
                emptyList(),
                context.copy(priorMeals = listOf("Idli and sambar: 410 kcal")),
            ),
        )
        assertTrue("Idli and sambar: 410 kcal" in prompt)
        assertTrue("portion sizes" in prompt)
    }

    // MARK: - The rules that keep the answer honest

    @Test
    fun `the system prompt keeps the description, because the photo does not survive`() {
        val rules = MealEstimator.SYSTEM_PROMPT
        assertTrue("described" in rules)
        assertTrue("deleted" in rules)
    }

    @Test
    fun `the note is allowed to override the photo`() {
        // It carries what a photo cannot show: the ghee, the sugar, the full cup of rice.
        assertTrue("note overrides the photo" in MealEstimator.SYSTEM_PROMPT)
    }

    @Test
    fun `low confidence is named as the honest answer for a guess`() {
        assertTrue("low` is the right answer" in MealEstimator.SYSTEM_PROMPT)
    }

    // MARK: - Re-estimating

    private val previous = MealEstimate(
        items = listOf(MealEstimate.Item("Dal", "1 cup", 180, 9)),
        kcal = 520,
        proteinG = 22,
        described = "A bowl of dal with two rotis",
    )

    @Test
    fun `a re-estimate is told what it said last time`() {
        val prompt = promptOf(
            MealEstimator.messages(
                "",
                emptyList(),
                context,
                MealEstimator.Revision(previous = previous),
            ),
        )
        assertTrue("re-estimate" in prompt)
        assertTrue("520 kcal" in prompt)
        assertTrue("A bowl of dal with two rotis" in prompt)
    }

    @Test
    fun `a correction is sent as fact, which is the whole correction mechanism`() {
        // Sending the original alongside the correction is what stops the model repeating a
        // mistake that was already pointed out.
        val corrected = previous.copy(kcal = 700)
        val prompt = promptOf(
            MealEstimator.messages(
                "",
                emptyList(),
                context,
                MealEstimator.Revision(previous = previous, corrected = corrected),
            ),
        )
        assertTrue("They corrected it to" in prompt)
        assertTrue("700 kcal" in prompt)
        assertTrue("corrections as fact" in prompt)
    }

    @Test
    fun `an unchanged correction is not sent as one`() {
        val prompt = promptOf(
            MealEstimator.messages(
                "",
                emptyList(),
                context,
                MealEstimator.Revision(previous = previous, corrected = previous),
            ),
        )
        assertFalse("They corrected it to" in prompt)
    }

    @Test
    fun `a summary leads with the description`() {
        // On a re-estimate the photo is long gone and this sentence is the only account of what
        // was on the plate.
        val summary = MealEstimator.summarise(previous)
        assertTrue(summary.trimStart().startsWith("Seen:"))
        assertTrue("Dal, 1 cup" in summary)
        assertTrue("Totals:" in summary)
    }

    // MARK: - Decoding what came back

    @Test
    fun `a complete answer decodes`() {
        val json =
            """
            {"items":[{"name":"Dal","portion":"1 cup","kcal":180,"proteinG":9}],
             "kcal":520,"proteinG":22,"carbsG":60,"fatG":18,"calciumMg":120,
             "confidence":"medium","uncertainty":"Couldn't see the oil",
             "described":"A bowl of dal with two rotis"}
            """.trimIndent()
        val estimate = OpenRouterClient.decode(MealEstimate.serializer(), json)
        assertEquals(520, estimate.kcal)
        assertEquals(MealEstimate.Confidence.MEDIUM, estimate.confidence)
        assertEquals(1, estimate.items.size)
        assertEquals(120, estimate.nutrients.calciumMg)
    }

    @Test
    fun `a dropped field costs that field and not the estimate`() {
        // A schema is a request, not a guarantee. Losing the whole answer because calciumMg is
        // missing helps nobody when the kcal figure is right there.
        val estimate = OpenRouterClient.decode(
            MealEstimate.serializer(),
            """{"kcal":520,"proteinG":22}""",
        )
        assertEquals(520, estimate.kcal)
        assertEquals(0, estimate.calciumMg)
        assertEquals(MealEstimate.Confidence.LOW, estimate.confidence)
    }

    @Test
    fun `a fenced answer decodes, because free models fence their JSON`() {
        val estimate = OpenRouterClient.decode(
            MealEstimate.serializer(),
            "Here you go:\n```json\n{\"kcal\":410,\"proteinG\":27}\n```",
        )
        assertEquals(410, estimate.kcal)
    }

    @Test
    fun `an estimate round-trips through its stored form`() {
        // It lives as JSON in a text column precisely so it can grow without a migration.
        val original = MealEstimate(
            items = listOf(MealEstimate.Item("Rice", "1 cup", 200, 4)),
            kcal = 520,
            proteinG = 22,
            calciumMg = 120,
            confidence = MealEstimate.Confidence.HIGH,
            described = "Rice and dal",
        )
        val text = KJson.encodeToString(MealEstimate.serializer(), original)
        assertEquals(original, KJson.decodeFromString(MealEstimate.serializer(), text))
    }

    @Test
    fun `confidence says out loud how much faith it deserves`() {
        assertTrue("check it" in MealEstimate.Confidence.LOW.caption)
    }
}
