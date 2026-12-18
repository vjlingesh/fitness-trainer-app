package com.fitnesstrainer.droid.plan

import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * The exercise library's sections, added to the wire at schemaVersion 9.
 *
 * The regression these are shaped against is a sort creeping back in. Section order is authored
 * in `exercise_groups.yaml` — the big movement patterns first, preparation and conditioning
 * last — so any local sort silently discards a decision made in the catalog.
 *
 * Every field on this side carries a default, which is what lets an older plan decode and is
 * also why a renamed wire key is invisible: `groups` would simply be empty and the library
 * would quietly fall back to grouping by `pattern` with nothing to say anything went wrong.
 * So this reads the exported file off disk, like `CircuitPlanTest`.
 */
class ExerciseLibraryTest {
    private val plan: Plan by lazy {
        val file = File("src/main/assets/plan.json")
        assertTrue(
            "plan.json is missing; run `make android-export` before the tests",
            file.exists(),
        )
        Json { ignoreUnknownKeys = true }.decodeFromString(Plan.serializer(), file.readText())
    }

    @Test
    fun `sections follow the declared order, not the alphabet`() {
        val titles = plan.librarySections.map { it.title }
        assertEquals(plan.groups.map { it.label }, titles)
        assertNotEquals("a sort crept back in", titles.sorted(), titles)
    }

    @Test
    fun `every exercise appears in exactly one section`() {
        val listed = plan.librarySections.flatMap { section -> section.exercises.map { it.id } }
        assertEquals(plan.exercises.size, listed.size)
        assertEquals("an exercise is listed twice", listed.size, listed.toSet().size)
    }

    @Test
    fun `grouping breaks up the biggest pattern bucket`() {
        // Not "more groups than patterns": a catalog could pass that comparison with a scheme
        // that merely renamed the buckets. What has to be true is that the largest section is
        // smaller than the largest `pattern` bucket was.
        val biggestGroup = plan.exercises.groupBy { it.group }.maxOf { it.value.size }
        val biggestPattern = plan.exercises.groupBy { it.pattern }.maxOf { it.value.size }
        assertTrue(
            "biggest section $biggestGroup is not smaller than biggest pattern $biggestPattern",
            biggestGroup < biggestPattern,
        )
    }

    @Test
    fun `a group with no exercises renders no header`() {
        val ghosted = plan.copy(groups = listOf(ExerciseGroup("ghost", "Ghost")) + plan.groups)
        assertTrue(ghosted.librarySections.none { it.title == "Ghost" })
    }

    @Test
    fun `a plan without groups falls back to pattern`() {
        val old = plan.copy(groups = emptyList())
        assertEquals(
            plan.exercises.mapNotNull { it.pattern }.distinct().sorted(),
            old.librarySections.map { it.title },
        )
    }
}
