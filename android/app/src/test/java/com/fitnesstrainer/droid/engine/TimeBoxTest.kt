package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.DayTemplate
import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.Phase
import com.fitnesstrainer.droid.plan.Plan
import com.fitnesstrainer.droid.plan.Slot
import com.fitnesstrainer.droid.ui.TimeBoxPreference
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate

/**
 * FT-016 — fitting a session to the minutes available. Twin of `TimeBoxTests.swift`.
 *
 * The load-bearing test is [unboxed rebuild is unchanged]. Everything else adds behaviour;
 * that one pins the promise that adding a time box changed nothing for the sessions that
 * don't use it.
 *
 * Spec: design note 2026-08-31-time-boxed-workout-design.md (not included)
 */
class TimeBoxTest {
    private fun exercise(
        id: String,
        muscles: List<String>,
        pattern: String = "hinge",
        prehab: List<String> = emptyList(),
    ) = Exercise(id = id, name = id, muscles = muscles, pattern = pattern, prehabFor = prehab)

    /** Six candidates, deliberately more than any tight box can hold. */
    private val catalog = listOf(
        exercise("a_hinge", listOf("hamstrings", "glutes")),
        exercise("b_push", listOf("chest"), pattern = "push"),
        exercise("c_pull", listOf("lats"), pattern = "pull"),
        exercise("d_squat", listOf("quads"), pattern = "squat"),
        exercise("e_curl", listOf("biceps"), pattern = "pull"),
        exercise("f_calf", listOf("calves"), pattern = "squat"),
    ).associateBy { it.id }

    // MARK: - TimeBox arithmetic

    @Test
    fun `count divides the minutes left after overhead`() {
        // 38 - 8 overhead = 30, / 6 = 5
        assertEquals(5, TimeBox.exerciseCount(38))
        // 30 - 8 = 22, / 6 = 3 (integer division, rounds down: never promise more than fits)
        assertEquals(3, TimeBox.exerciseCount(30))
    }

    @Test
    fun `count clamps to the floor when the box is tiny`() {
        // The literal, not TimeBox.FLOOR_EXERCISES — asserting against the constant makes the
        // test move with any change to it, so it could never fail.
        assertEquals(2, TimeBox.exerciseCount(10))
        assertEquals(2, TimeBox.exerciseCount(0))
    }

    @Test
    fun `count clamps to maxExercises`() {
        // A time box can shorten a session. It must never inflate one.
        assertEquals(AdaptiveEngine.MAX_EXERCISES, TimeBox.exerciseCount(600))
    }

    // MARK: - The regression lock

    @Test
    fun `unboxed rebuild is unchanged`() {
        val out = AdaptiveEngine.rebuild(
            planned = listOf(catalog.getValue("a_hinge"), catalog.getValue("b_push")),
            deficit = mapOf("hamstrings" to 2, "chest" to 1, "lats" to 1),
            exercises = catalog,
        )
        // The exact list, not a count: this is the lock that says adding a time box changed
        // nothing for sessions that don't use one.
        //
        // Three, not MIN_EXERCISES (5), and that is the existing engine rather than a
        // time-box effect — the loop stops early once nothing scores above zero.
        assertEquals(listOf("a_hinge", "b_push", "c_pull"), out.map { it.id })
    }

    // MARK: - Trimming

    @Test
    fun `a box trims below minExercises`() {
        val out = AdaptiveEngine.rebuild(
            planned = listOf(catalog.getValue("a_hinge"), catalog.getValue("b_push")),
            deficit = mapOf("hamstrings" to 2, "chest" to 1, "lats" to 1),
            exercises = catalog,
            timeBudget = 20,
        )
        // 20 - 8 = 12, / 6 = 2. MIN_EXERCISES (5) does not floor a time box.
        assertEquals(2, out.size)
    }

    @Test
    fun `prehab survives a tight box`() {
        val prehab = exercise("z_cuff", listOf("rotator_cuff"), "prehab", listOf("shoulder"))
        val withPrehab = catalog + (prehab.id to prehab)
        val out = AdaptiveEngine.rebuild(
            planned = listOf(prehab, withPrehab.getValue("b_push"), withPrehab.getValue("c_pull")),
            deficit = mapOf("chest" to 2, "lats" to 2),
            exercises = withPrehab,
            timeBudget = 20,
        )
        assertTrue(out.any { it.id == "z_cuff" })
    }

    @Test
    fun `a protected benchmark survives a tight box`() {
        // e_curl scores zero — biceps is not in the deficit — so without the protection floor
        // it is the first thing dropped.
        val out = AdaptiveEngine.rebuild(
            planned = listOf(
                catalog.getValue("e_curl"),
                catalog.getValue("b_push"),
                catalog.getValue("c_pull"),
            ),
            deficit = mapOf("chest" to 2, "lats" to 2),
            exercises = catalog,
            timeBudget = 20,
            protected = setOf("e_curl"),
        )
        assertTrue(out.any { it.id == "e_curl" })
    }

    @Test
    fun `a box drops planned work that covers no deficit`() {
        // The companion to the test above: with nothing protecting it, e_curl goes. This is
        // what pins the `base > 0` condition on the coverage bonus — without it the bonus
        // hands e_curl a positive score, `score > 0` is true for everything under a box, and
        // the keep-rule silently stops trimming at all.
        val out = AdaptiveEngine.rebuild(
            planned = listOf(
                catalog.getValue("e_curl"),
                catalog.getValue("b_push"),
                catalog.getValue("c_pull"),
            ),
            deficit = mapOf("chest" to 2, "lats" to 2),
            exercises = catalog,
            timeBudget = 20,
        )
        assertFalse(out.any { it.id == "e_curl" })
    }

    // MARK: - Coverage bonus

    @Test
    fun `the coverage bonus prefers the compound only when boxed`() {
        // Both cover glutes, one exposure behind. b_hinge also trains hamstrings, which is not
        // in the deficit — free work the bonus is there to notice. Named so the isolation
        // sorts first on id, which is the tie-break an unboxed rebuild would use.
        val hinge = exercise("b_hinge", listOf("glutes", "hamstrings"))
        val iso = exercise("a_glute_iso", listOf("glutes"))
        val pool = mapOf(hinge.id to hinge, iso.id to iso)

        val boxed = AdaptiveEngine.rebuild(
            planned = emptyList(),
            deficit = mapOf("glutes" to 1),
            exercises = pool,
            timeBudget = 14,
        )
        assertEquals("b_hinge", boxed.first().id)

        // Unboxed the two tie on deficit alone, so the id tie-break wins and the isolation
        // comes first. That is the contrast: the bonus is what reorders them.
        val unboxed = AdaptiveEngine.rebuild(
            planned = emptyList(),
            deficit = mapOf("glutes" to 1),
            exercises = pool,
        )
        assertEquals("a_glute_iso", unboxed.first().id)
    }

    // MARK: - Composition

    @Test
    fun `a box does not change which session runs today`() {
        // The box sits downstream of Rotation.pick: it changes how a session is built out,
        // never which session the day gets.
        val full = AdaptiveEngine.session(wednesday, phase, catalog, emptyList())
        val boxed = AdaptiveEngine.session(
            wednesday,
            phase,
            catalog,
            emptyList(),
            timeBudget = 20,
        )
        assertEquals(full.slot?.title, boxed.slot?.title)
        assertEquals(full.title, boxed.title)
    }

    @Test
    fun `protected ids come from the benchmarks`() {
        val plan = Plan(
            metrics = Plan.Metrics(
                benchmarks = listOf(
                    Plan.Metrics.Benchmark("RDL", "1.5x", listOf("rdl")),
                    Plan.Metrics.Benchmark("Dead hang", "60 s", emptyList()),
                ),
            ),
        )
        assertEquals(setOf("rdl"), plan.protectedExerciseIds)
    }

    // MARK: - The per-day preference

    @Test
    fun `a stored box expires when the day rolls over`() {
        val monday = LocalDate.of(2026, 8, 24)
        val tuesday = monday.plusDays(1)
        val stored = TimeBoxPreference.dayKey(monday)

        assertEquals(30, TimeBoxPreference.active(30, stored, monday))
        // Yesterday's thirty minutes must not silently shorten today.
        assertNull(TimeBoxPreference.active(30, stored, tuesday))
    }

    @Test
    fun `zero minutes means no box`() {
        val monday = LocalDate.of(2026, 8, 24)
        assertNull(TimeBoxPreference.active(0, TimeBoxPreference.dayKey(monday), monday))
    }

    // MARK: - Phase fixture

    private val wednesday = LocalDate.of(2026, 8, 26)

    private fun strengthSlot(title: String, ids: List<String>, muscles: List<String>) = Slot(
        kind = "strength",
        title = title,
        detail = ids.joinToString(","),
        muscles = muscles,
        exerciseIds = ids,
        countsAsTraining = true,
    )

    private val phase = Phase(
        id = "p",
        name = "Phase",
        week = listOf(
            DayTemplate("Mon", listOf(strengthSlot("Lower A", listOf("a_hinge"), listOf("hamstrings", "glutes")))),
            DayTemplate("Tue", listOf(strengthSlot("Upper A", listOf("c_pull"), listOf("lats")))),
            DayTemplate("Wed", listOf(strengthSlot("Lower B", listOf("d_squat"), listOf("quads")))),
        ),
    )
}
