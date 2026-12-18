package com.fitnesstrainer.droid.ui

import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.MuscleGroup
import com.fitnesstrainer.droid.ui.workout.AddExercise
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * What the ad-hoc picker offers.
 *
 * The rule this suite exists to hold is the one most likely to be "tidied" away: the picker
 * must offer `plannable: false` movements. That flag governs what the *engine* may prescribe,
 * not what the user may choose, and the general gym work it marks is most of the point of the sheet.
 * Its mirror — a pinned unplannable movement still resolving — lives in `PlannableTest`.
 */
class AddExerciseTest {
    private fun exercise(id: String, pattern: String, plannable: Boolean = true) =
        Exercise(id = id, name = id.replace('_', ' '), pattern = pattern, plannable = plannable)

    private val catalog = listOf(
        exercise("goblet_squat", "squat"),
        exercise("hack_squat", "squat", plannable = false),
        exercise("band_row", "pull"),
        exercise("ankle_circles", "mobility"),
        exercise("cat_cow", "warmup"),
        exercise("hamstring_stretch", "cooldown"),
    )

    @Test
    fun `an unplannable movement is offered`() {
        // The engine may not prescribe a hack squat. The user may still do one and log it, which is
        // the whole reason this sheet exists.
        val results = AddExercise.results(catalog, "")
        assertTrue(
            "the picker hid the general gym work it exists to offer",
            results.any { it.id == "hack_squat" },
        )
    }

    @Test
    fun `drills are not offered`() {
        // Warm-up, cool-down and mobility carry no muscles and log no sets: a dead row.
        val ids = AddExercise.results(catalog, "").map { it.id }
        assertEquals(listOf("goblet_squat", "hack_squat", "band_row"), ids)
    }

    @Test
    fun `a blank query offers the whole pool`() {
        assertEquals(3, AddExercise.results(catalog, "   ").size)
    }

    @Test
    fun `the query matches a name regardless of case`() {
        assertEquals(listOf("hack_squat"), AddExercise.results(catalog, "HACK").map { it.id })
    }

    @Test
    fun `a query matching nothing returns nothing rather than everything`() {
        assertTrue(AddExercise.results(catalog, "zercher").isEmpty())
    }

    private val groups = listOf(
        MuscleGroup(id = "quads", name = "Quads", members = listOf("rectus_femoris", "vastus_lateralis")),
        MuscleGroup(id = "glutes", name = "Glutes", members = listOf("gluteus_maximus")),
        MuscleGroup(id = "calves", name = "Calves", members = listOf("gastrocnemius")),
    )

    @Test
    fun `a custom movement is tagged with one muscle per selected group`() {
        // The group's first member stands for the group, so the tag resolves through body.yaml
        // exactly as a catalog movement's does and the heat map can show the work.
        assertEquals(
            listOf("rectus_femoris", "gluteus_maximus"),
            AddExercise.musclesFor(groups, setOf("quads", "glutes")),
        )
    }

    @Test
    fun `an unselected group contributes nothing`() {
        assertEquals(emptyList<String>(), AddExercise.musclesFor(groups, emptySet()))
    }

    @Test
    fun `a group with no members contributes nothing rather than a blank muscle`() {
        val empty = listOf(MuscleGroup(id = "ghost", name = "Ghost"))
        assertEquals(emptyList<String>(), AddExercise.musclesFor(empty, setOf("ghost")))
    }
}
