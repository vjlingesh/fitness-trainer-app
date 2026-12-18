package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.data.SetLog
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class OverloadSuggestionTest {
    private fun pr(weight: Double?, reps: Int) = SetLog(
        id = 1,
        sessionId = 1,
        dayKey = "2026-08-21",
        exerciseId = "bench",
        setIndex = 1,
        reps = reps,
        weightKg = weight,
        stampedAt = 0,
    )

    @Test
    fun `with no history the first set becomes the record`() {
        assertTrue("becomes the PR" in OverloadSuggestion.suggest(null, listOf("chest"), emptyMap()))
    }

    @Test
    fun `a recovered muscle is offered more weight`() {
        val text = OverloadSuggestion.suggest(pr(60.0, 8), listOf("chest"), mapOf("chest" to 0.0))
        assertTrue("Recovered" in text)
        assertTrue("65×8" in text)
    }

    @Test
    fun `a muscle still recovering is told to hold, not to add weight`() {
        // Adding load to a muscle two days into a three-day window is how a progression target
        // becomes an injury.
        val text = OverloadSuggestion.suggest(pr(60.0, 8), listOf("chest"), mapOf("chest" to 0.8))
        assertTrue("Still recovering" in text)
        assertTrue("hold at 60×8" in text)
        assertTrue("no more weight should be offered", "65" !in text)
    }

    @Test
    fun `the least recovered muscle decides, not the average`() {
        // A press is limited by whichever part of it is least ready.
        val text = OverloadSuggestion.suggest(
            pr(60.0, 8),
            listOf("chest", "triceps"),
            mapOf("chest" to 0.0, "triceps" to 0.9),
        )
        assertTrue("Still recovering" in text)
    }

    @Test
    fun `a muscle with no reading counts as recovered`() {
        val text = OverloadSuggestion.suggest(pr(60.0, 8), listOf("chest"), emptyMap())
        assertTrue("Recovered" in text)
    }

    @Test
    fun `the threshold matches the engine's, so the two never disagree`() {
        val justUnder = AdaptiveEngine.RESTING_THRESHOLD - 0.01
        val justOver = AdaptiveEngine.RESTING_THRESHOLD
        assertTrue("Recovered" in OverloadSuggestion.suggest(pr(60.0, 8), listOf("c"), mapOf("c" to justUnder)))
        assertTrue("Still recovering" in OverloadSuggestion.suggest(pr(60.0, 8), listOf("c"), mapOf("c" to justOver)))
    }

    @Test
    fun `whole numbers print bare and fractions survive`() {
        // A ±5 stepper can't reach 32.5, so a manually-entered plate must not be rounded away.
        assertEquals("60", OverloadSuggestion.formatWeight(60.0))
        assertEquals("32.5", OverloadSuggestion.formatWeight(32.5))
    }

    @Test
    fun `a set with no weight is bodyweight`() {
        assertEquals("BW", OverloadSuggestion.formatWeight(null))
        assertEquals("BW", OverloadSuggestion.formatWeight(0.0))
        assertEquals("BW×12", OverloadSuggestion.formatSet(pr(null, 12)))
    }

    @Test
    fun `a loaded set reads as weight by reps`() {
        assertEquals("60×8", OverloadSuggestion.formatSet(pr(60.0, 8)))
    }
}
