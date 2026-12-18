package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.data.ExerciseProgressState
import com.fitnesstrainer.droid.data.SessionLog
import com.fitnesstrainer.droid.data.SetLog
import com.fitnesstrainer.droid.plan.Body
import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.MuscleGroup
import com.fitnesstrainer.droid.plan.Plan
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate
import java.time.ZoneId

/**
 * One catalog, resolved once — the rule `LadderState` states and `SessionResolver` used to be
 * the file that forgot.
 *
 * `heat` and `lastTrained` read `plan.exercisesById` internally while `AdvisoryState` and
 * `WorkoutScreen` passed `rememberResolvedCatalog(plan)` into `loadHistory`, so the body map and
 * the `muscle_hot` advisory could compute different debt for the same muscle on the same
 * morning. iOS has no such split: `PlanStore.catalog` is the one resolved map every lookup goes
 * through.
 *
 * Bounded in practice, because rungs of one ladder usually name the same muscles. This fixture
 * is the case where they do not.
 */
class ResolvedCatalogHeatTest {
    private val zone: ZoneId = ZoneId.systemDefault()
    private val today: LocalDate = LocalDate.of(2026, 8, 28)

    private fun stamp(date: LocalDate): Long =
        date.atTime(10, 0).atZone(zone).toInstant().toEpochMilli()

    /** `press` is the anchor and sits at index 1 of its own ladder — its default rung. */
    private val plan = Plan(
        body = Body(
            groups = listOf(
                MuscleGroup(id = "shoulder", name = "Shoulder", members = listOf("shoulder"), recoveryHours = 48),
                MuscleGroup(id = "chest", name = "Chest", members = listOf("chest"), recoveryHours = 48),
            ),
        ),
        exercises = listOf(
            Exercise(
                id = "press",
                name = "Press",
                muscles = listOf("shoulder"),
                ladder = listOf("press_easy", "press"),
            ),
            Exercise(id = "press_easy", name = "Press (easy)", muscles = listOf("chest")),
        ),
    )

    /** The user has been moved down a rung, so `press` currently serves `press_easy`'s content. */
    private val resolved = LadderResolution.resolve(
        plan.exercisesById,
        listOf(ExerciseProgressState(exerciseId = "press", rung = 0, since = stamp(today.minusDays(7)))),
    )

    private val logs = listOf(
        SessionLog(
            id = 1,
            dayKey = today.toString(),
            kind = "strength",
            title = "Upper",
            muscles = "",
            done = true,
            stampedAt = stamp(today),
        ),
    )

    // Logged against the anchor id, which is what a slot names and what the row writes.
    private val sets = listOf(
        SetLog(
            id = 1,
            sessionId = 1,
            dayKey = today.toString(),
            exerciseId = "press",
            setIndex = 1,
            reps = 8,
            weightKg = 15.0,
            stampedAt = stamp(today),
        ),
    )

    private val now = today.atTime(11, 0)

    @Test
    fun `heat reads the rung the user is actually on`() {
        val warm = SessionResolver.heat(today, now, plan, logs, sets, resolved)
        assertTrue("the chest is what the current rung loads", (warm["chest"] ?: 0.0) > 0.0)
        assertEquals(0.0, warm["shoulder"] ?: 0.0, 0.0)
    }

    @Test
    fun `the raw catalog is the reading that used to disagree`() {
        // Kept as the other half of the pair: handed the unresolved map, the same set heats the
        // anchor's default rung instead. The point of the parameter is that a caller has to say
        // which map it means, and every screen now says the resolved one.
        val warm = SessionResolver.heat(today, now, plan, logs, sets, plan.exercisesById)
        assertTrue((warm["shoulder"] ?: 0.0) > 0.0)
        assertEquals(0.0, warm["chest"] ?: 0.0, 0.0)
    }

    @Test
    fun `lastTrained reads the same map heat does`() {
        assertEquals(0, SessionResolver.lastTrained(today, plan, logs, sets, resolved)["chest"])
        assertEquals(null, SessionResolver.lastTrained(today, plan, logs, sets, resolved)["shoulder"])
    }
}
