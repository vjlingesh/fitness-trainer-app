package com.fitnesstrainer.droid.ai

import com.fitnesstrainer.droid.plan.Micronutrient
import com.fitnesstrainer.droid.plan.Nutrients
import com.fitnesstrainer.droid.plan.NutritionTargets
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CoachChatTest {
    private val context = CoachChat.Context(
        phase = "Phase A - Rebuild",
        today = "Friday, 28 August",
        session = "Upper B - Pull + Carry",
        sessionDone = false,
    )

    // MARK: - The rules the model must not cross

    @Test
    fun `the prompt refuses medical advice rather than hedging it`() {
        val prompt = CoachChat.SYSTEM_PROMPT.lowercase()
        assertTrue("pain" in prompt)
        assertTrue("physio" in prompt || "doctor" in prompt)
        assertTrue("not medical advice" in prompt)
    }

    @Test
    fun `the prompt forbids suggesting prehab away`() {
        // The same rule the adaptive engine follows. It is in the plan on purpose and it
        // stays in even when the session is cut short.
        assertTrue("prehab" in CoachChat.SYSTEM_PROMPT.lowercase())
    }

    @Test
    fun `the prompt keeps the morning mobility block where it is`() {
        val prompt = CoachChat.SYSTEM_PROMPT.lowercase()
        assertTrue("spinal flexion" in prompt)
        assertTrue("hour after waking" in prompt || "after waking" in prompt)
    }

    @Test
    fun `the prompt says the coach cannot act, only answer`() {
        val prompt = CoachChat.SYSTEM_PROMPT.lowercase()
        assertTrue("cannot change the plan" in prompt)
        assertTrue("log anything" in prompt)
    }

    // MARK: - The context block

    @Test
    fun `the block leads with what the day actually is`() {
        val block = CoachChat.contextBlock(context)
        assertTrue("Friday, 28 August" in block)
        assertTrue("Phase A - Rebuild" in block)
        assertTrue("Upper B - Pull + Carry" in block)
        assertTrue("not done yet" in block)
    }

    @Test
    fun `a finished session says so`() {
        val block = CoachChat.contextBlock(context.copy(sessionDone = true))
        assertTrue("— done" in block)
        assertFalse("not done yet" in block)
    }

    @Test
    fun `exposures are given as done over target`() {
        val block = CoachChat.contextBlock(
            context.copy(exposures = listOf(CoachChat.Exposure("chest", 1, 3))),
        )
        assertTrue("chest 1/3" in block)
    }

    @Test
    fun `micronutrients are labelled as not macros`() {
        // Listing calcium alongside protein and fat was all it took for the iOS coach to start
        // calling it a macronutrient when asked what macros were left.
        val block = CoachChat.contextBlock(
            context.copy(
                micronutrients = listOf(
                    Micronutrient(id = "calcium", label = "Calcium", unit = "mg", target = 1000.0),
                ),
            ),
        )
        assertTrue("NOT macros" in block)
        assertTrue("Calcium" in block)
    }

    @Test
    fun `a micronutrient with no target is not stated as one`() {
        val block = CoachChat.contextBlock(
            context.copy(
                micronutrients = listOf(Micronutrient(id = "sodium", label = "Sodium", unit = "mg")),
            ),
        )
        assertFalse("Sodium" in block)
    }

    @Test
    fun `the block says plainly that intake is not tracked`() {
        // Without this the model answers "how much protein is left" by subtracting from a
        // target it has no reading against.
        val block = CoachChat.contextBlock(
            context.copy(targets = NutritionTargets(kcal = 2400, proteinG = 160)),
        )
        assertTrue("does not yet track" in block)
        assertTrue("cannot see what has been eaten" in block)
    }

    @Test
    fun `once intake is tracked the disclaimer goes away`() {
        val block = CoachChat.contextBlock(context.copy(tracksIntake = true))
        assertFalse("does not yet track" in block)
    }

    @Test
    fun `targets are only stated when the plan carries them`() {
        assertFalse("kcal" in CoachChat.contextBlock(context))
        assertTrue(
            "2400 kcal" in CoachChat.contextBlock(
                context.copy(targets = NutritionTargets(kcal = 2400, proteinG = 160)),
            ),
        )
    }

    // MARK: - Intake

    @Test
    fun `once intake is tracked the block states eaten and remaining`() {
        // The arithmetic is the answer to the most common question this tab gets, and a small
        // model should not have to do it. Remaining clamps at zero, so an overshoot is said in
        // words rather than as a negative number.
        val block = CoachChat.contextBlock(
            context.copy(
                tracksIntake = true,
                targets = NutritionTargets(kcal = 2400, proteinG = 160, carbsG = 250, fatG = 70),
                eatenSoFar = Nutrients.flat(1200, 80, 100, 30, 0),
            ),
        )
        assertTrue("1200 kcal, 80 g protein, 100 g carbs, 30 g fat" in block)
        assertTrue("Macros left for the rest of today: 1200 kcal, 80 g protein, 150 g carbs, 40 g fat" in block)
    }

    @Test
    fun `an untracked day states neither`() {
        // The existing disclaimer and these two lines are alternatives, never both.
        val block = CoachChat.contextBlock(
            context.copy(targets = NutritionTargets(kcal = 2400, proteinG = 160)),
        )
        // Specific strings: the disclaimer itself ends "...cannot see what has been eaten so
        // far", so a looser assertion here would pass on the wrong line.
        assertFalse("Macros eaten so far today" in block)
        assertFalse("Macros left for the rest of today" in block)
    }

    @Test
    fun `what the supplements already provided is stated separately from food`() {
        val block = CoachChat.contextBlock(
            context.copy(
                tracksIntake = true,
                micronutrients = listOf(
                    Micronutrient(id = "magnesium_mg", label = "Magnesium", unit = "mg", target = 320.0),
                ),
                fromSupplements = Nutrients(micros = Nutrients.Micros("magnesium_mg" to 200)),
            ),
        )
        assertTrue("From supplements already taken today: 200 mg magnesium" in block)
    }

    @Test
    fun `a micronutrient over its ceiling is flagged without being asked`() {
        val block = CoachChat.contextBlock(
            context.copy(
                tracksIntake = true,
                micronutrients = listOf(
                    Micronutrient(
                        id = "vitamin_d_iu",
                        label = "Vitamin D",
                        unit = "IU",
                        target = 2000.0,
                        ceiling = 4000.0,
                    ),
                ),
                fromSupplements = Nutrients(micros = Nutrients.Micros("vitamin_d_iu" to 5000)),
            ),
        )
        assertTrue("Worth flagging unprompted:" in block)
        assertTrue("over its 4000.0 IU daily ceiling" in block)
    }

    @Test
    fun `nothing taken means nothing to say about supplements`() {
        val block = CoachChat.contextBlock(
            context.copy(
                tracksIntake = true,
                micronutrients = listOf(
                    Micronutrient(id = "calcium_mg", label = "Calcium", unit = "mg", target = 1000.0),
                ),
            ),
        )
        assertFalse("From supplements" in block)
        assertFalse("Worth flagging" in block)
    }

    // MARK: - Assembly

    @Test
    fun `the context rides in its own system message so it stays current`() {
        // Glued to the first question it would go stale as the thread grows — the plan on day
        // five of a conversation is not the plan it opened with.
        val messages = CoachChat.messages(
            context,
            listOf(CoachChat.Turn(true, "what's today?")),
        )
        assertEquals(3, messages.size)
        assertEquals(OpenRouterClient.Message.Role.SYSTEM, messages[0].role)
        assertEquals(OpenRouterClient.Message.Role.SYSTEM, messages[1].role)
        assertEquals(OpenRouterClient.Message.Role.USER, messages[2].role)
    }

    @Test
    fun `a thread keeps who said what`() {
        val messages = CoachChat.messages(
            context,
            listOf(
                CoachChat.Turn(true, "hello"),
                CoachChat.Turn(false, "hi"),
                CoachChat.Turn(true, "again"),
            ),
        )
        assertEquals(
            listOf(
                OpenRouterClient.Message.Role.USER,
                OpenRouterClient.Message.Role.ASSISTANT,
                OpenRouterClient.Message.Role.USER,
            ),
            messages.drop(2).map { it.role },
        )
    }

    // MARK: - Trimming

    @Test
    fun `a short thread is kept whole`() {
        val thread = listOf(CoachChat.Turn(true, "a"), CoachChat.Turn(false, "b"))
        assertEquals(thread, CoachChat.trimmed(thread))
    }

    @Test
    fun `an overlong thread drops the oldest turns first`() {
        val thread = (1..50).map { CoachChat.Turn(it % 2 == 1, "x".repeat(400) + " $it") }
        val trimmed = CoachChat.trimmed(thread, budget = 500)
        assertTrue(trimmed.size < thread.size)
        assertEquals("the newest turn must survive", thread.last(), trimmed.last())
    }

    @Test
    fun `the newest turn survives even when it alone busts the budget`() {
        // Dropping the question that was just asked would be worse than overrunning.
        val thread = listOf(CoachChat.Turn(true, "x".repeat(100_000)))
        assertEquals(1, CoachChat.trimmed(thread, budget = 10).size)
    }

    @Test
    fun `trimming preserves order`() {
        val thread = (1..10).map { CoachChat.Turn(true, "turn $it") }
        val trimmed = CoachChat.trimmed(thread, budget = 40)
        assertEquals(trimmed.sortedBy { it.text.substringAfter(' ').toInt() }, trimmed)
    }
}
