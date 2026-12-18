package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.data.ExerciseProgressState
import com.fitnesstrainer.droid.plan.Exercise
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LadderResolutionTest {
    private val easy = Exercise(id = "step_down_easy", name = "Step-Down (Low Step)", muscles = listOf("quads"))
    private val anchor = Exercise(
        id = "step_down",
        name = "Eccentric Step-Down",
        muscles = listOf("quads"),
        progressionPattern = "single_leg_squat",
        ladder = listOf("step_down_easy", "step_down", "step_down_weighted"),
    )
    private val hard = Exercise(id = "step_down_weighted", name = "Step-Down (Loaded)", muscles = listOf("quads"))
    private val plain = Exercise(id = "farmer_carry", name = "Farmer Carry", muscles = listOf("grip"))

    private val catalog = listOf(easy, anchor, hard, plain).associateBy { it.id }

    private fun heldAt(rung: Int) =
        listOf(ExerciseProgressState(exerciseId = "step_down", rung = rung, since = 0L))

    // --- resolve ------------------------------------------------------------------------

    @Test
    fun `with no state the anchor resolves to its own rung`() {
        // step_down is index 1 of its own three. Resolving to index 0 would silently demote them.
        assertEquals(anchor, LadderResolution.resolve(catalog, emptyList()).getValue("step_down"))
    }

    @Test
    fun `a held-down anchor serves the easier exercise under its own key`() {
        val resolved = LadderResolution.resolve(catalog, heldAt(0))
        assertEquals(easy, resolved.getValue("step_down"))
    }

    @Test
    fun `an advanced anchor serves the harder exercise under its own key`() {
        val resolved = LadderResolution.resolve(catalog, heldAt(2))
        assertEquals(hard, resolved.getValue("step_down"))
    }

    @Test
    fun `every key survives, so a set logged against any rung still resolves`() {
        // The body map looks a set's exerciseId up in this map. A missing key reads as
        // "trained nothing", which is how work vanishes from the figure.
        val resolved = LadderResolution.resolve(catalog, heldAt(0))
        assertEquals(catalog.keys, resolved.keys)
        assertEquals(easy, resolved.getValue("step_down_easy"))
        assertEquals(hard, resolved.getValue("step_down_weighted"))
    }

    @Test
    fun `an exercise with no ladder is untouched`() {
        assertEquals(plain, LadderResolution.resolve(catalog, heldAt(0)).getValue("farmer_carry"))
    }

    @Test
    fun `an out-of-range rung falls back to the anchor rather than crashing`() {
        assertEquals(anchor, LadderResolution.resolve(catalog, heldAt(99)).getValue("step_down"))
        assertEquals(anchor, LadderResolution.resolve(catalog, heldAt(-1)).getValue("step_down"))
    }

    @Test
    fun `state against an unknown exercise is ignored`() {
        val ghost = listOf(ExerciseProgressState(exerciseId = "nope", rung = 0, since = 0L))
        assertEquals(catalog, LadderResolution.resolve(catalog, ghost))
    }

    // --- swappable ----------------------------------------------------------------------

    @Test
    fun `the swap pool carries one entry per ladder, not one per rung`() {
        // Three entries all working quads would let a rebuilt session offer the low step AND
        // the loaded step in the same workout.
        val pool = LadderResolution.swappable(catalog, heldAt(0))
        assertEquals(setOf("step_down", "farmer_carry"), pool.keys)
        assertEquals(easy, pool.getValue("step_down"))
    }

    @Test
    fun `the swap pool still resolves a slot naming the anchor`() {
        val pool = LadderResolution.swappable(catalog, heldAt(2))
        assertEquals(hard, pool["step_down"])
    }

    @Test
    fun `a catalog with no ladders is passed through unchanged`() {
        val flat = mapOf("farmer_carry" to plain)
        assertTrue(LadderResolution.swappable(flat, emptyList()) === flat)
        assertTrue(LadderResolution.resolve(flat, emptyList()) === flat)
    }

    // --- anchorFor ----------------------------------------------------------------------

    @Test
    fun `a rung maps back to its anchor, which is where state is stored`() {
        val anchors = LadderResolution.anchorsByRung(catalog)
        assertEquals("step_down", anchors["step_down_easy"])
        assertEquals("step_down", anchors["step_down_weighted"])
    }

    @Test
    fun `an anchor maps to itself`() {
        assertEquals("step_down", LadderResolution.anchorsByRung(catalog)["step_down"])
    }

    @Test
    fun `an exercise in no ladder has no anchor`() {
        assertNull(LadderResolution.anchorsByRung(catalog)["farmer_carry"])
    }
}
