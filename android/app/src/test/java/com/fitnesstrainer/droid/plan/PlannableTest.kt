package com.fitnesstrainer.droid.plan

import com.fitnesstrainer.droid.data.PinnedExercise
import com.fitnesstrainer.droid.engine.AdaptiveEngine
import com.fitnesstrainer.droid.engine.WorkoutHistory
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * `plannable` — loggable without being prescribable, added to the wire at schemaVersion 10.
 *
 * The general gym movements exist so a day the user did something outside the programme can be
 * recorded, not so the app can decide a session should contain them. Everything in the catalog
 * is otherwise fair game: `AdaptiveEngine.rebuild` builds its pool from every exercise except
 * `cardio` and `mobility`.
 *
 * A catalog can make the stake concrete: it may carry a clinician's Avoid-list movements on
 * purpose, each with the reason in `caution`. Without the filter the engine could put an
 * excluded movement straight back into a session.
 */
class PlannableTest {
    private val plan: Plan by lazy {
        val file = File("src/main/assets/plan.json")
        assertTrue(
            "plan.json is missing; run `make android-export` before the tests",
            file.exists(),
        )
        Json { ignoreUnknownKeys = true }.decodeFromString(Plan.serializer(), file.readText())
    }

    private fun exercise(id: String, muscles: List<String>, pattern: String, plannable: Boolean = true) =
        Exercise(id = id, name = id, muscles = muscles, pattern = pattern, plannable = plannable)

    // ---- the engine may not pick it ----

    @Test
    fun `an unplannable exercise is never swapped in`() {
        // Rigged so the unplannable movement is the single best answer: the only thing in the
        // catalog touching the muscle we are furthest behind on. Without the filter this is
        // exactly what rebuild returns.
        val catalog = listOf(
            exercise("rdl", listOf("hamstrings"), "hinge"),
            exercise("upright_row", listOf("lateral_delts"), "pull", plannable = false),
        ).associateBy { it.id }

        val rebuilt = AdaptiveEngine.rebuild(
            planned = emptyList(),
            deficit = mapOf("lateral_delts" to 99, "hamstrings" to 1),
            exercises = catalog,
        )

        assertFalse(
            "the engine prescribed an Avoid-list movement",
            rebuilt.any { it.id == "upright_row" },
        )
        assertTrue(rebuilt.any { it.id == "rdl" })
    }

    // ---- but the human may pin it ----

    @Test
    fun `an unplannable exercise pinned to a slot still resolves`() {
        // The seam this design turns on, asserted rather than inferred. `extraExercises` reads
        // the pins and the catalog and never consults `plannable`, because a pin is the user
        // choosing that a movement recurs on a slot — not the engine prescribing it.
        //
        // The obvious future "consistency" edit is to filter `plannable` inside
        // `extraExercises` too, which would silently stop every pinned ad-hoc movement from
        // appearing. It fails here instead.
        val hack = exercise("hack_squat", listOf("quads"), "squat", plannable = false)

        val extras = WorkoutHistory.extraExercises(
            slotTitle = "Legs",
            sessionId = 1,
            planned = emptyList(),
            catalog = mapOf(hack.id to hack),
            customExercises = emptyList(),
            pins = listOf(PinnedExercise(slotTitle = "Legs", exerciseId = "hack_squat", pinnedAt = 0)),
            setLogs = emptyList(),
        )

        assertEquals(listOf("hack_squat"), extras.map { it.id })
    }

    // ---- the real catalog ----

    @Test
    fun `no slot names an unplannable exercise`() {
        val unplannable = plan.exercises.filter { !it.plannable }.map { it.id }.toSet()
        val slots = plan.phases.flatMap { phase -> phase.week.flatMap { it.slots } }
        for (slot in slots) {
            val named = (slot.exerciseIds + slot.warmupIds + slot.cooldownIds).toSet()
            assertTrue(
                "${slot.title} schedules general gym work: ${named intersect unplannable}",
                (named intersect unplannable).isEmpty(),
            )
        }
    }
}
