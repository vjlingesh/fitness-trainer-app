package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.data.CustomExercise
import com.fitnesstrainer.droid.data.SessionLog
import com.fitnesstrainer.droid.data.SetLog
import com.fitnesstrainer.droid.plan.Body
import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.MuscleGroup
import com.fitnesstrainer.droid.plan.Plan
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate
import java.time.ZoneId

/**
 * A hand-typed movement is still work, and the body map has to see it.
 *
 * `AddExerciseSheet` requires at least one muscle group for a typed name *because a custom
 * exercise with no muscles logs sets the body map can never show* — which was exactly what
 * happened anyway, since the heat path looked every set's `exerciseId` up in the plan catalog
 * alone. iOS has merged `CustomExercise` into that lookup since the feature shipped
 * (`SessionResolver.swift`, `loadHistory(from:sets:exercises:customExercises:since:)`).
 */
class SessionResolverLoadHistoryTest {
    private val zone: ZoneId = ZoneId.systemDefault()
    private val today: LocalDate = LocalDate.of(2026, 8, 28)
    private val since: LocalDate = today.minusDays(7)

    private fun stamp(date: LocalDate): Long =
        date.atTime(10, 0).atZone(zone).toInstant().toEpochMilli()

    private val plan = Plan(
        body = Body(
            groups = listOf(
                MuscleGroup(id = "chest", name = "Chest", members = listOf("chest"), recoveryHours = 48),
                MuscleGroup(id = "quads", name = "Quads", members = listOf("quads"), recoveryHours = 72),
            ),
        ),
        exercises = listOf(
            Exercise(id = "bench", name = "Bench", muscles = listOf("chest")),
            Exercise(id = "squat", name = "Squat", muscles = listOf("quads")),
        ),
    )

    private val catalog = plan.exercisesById

    /** Done, and claiming nothing — the shape an ad-hoc session actually has. */
    private fun session(id: Long, date: LocalDate, muscles: String = "") =
        SessionLog(
            id = id,
            dayKey = date.toString(),
            kind = "strength",
            title = "S$id",
            muscles = muscles,
            done = true,
            stampedAt = stamp(date),
        )

    private fun set(sessionId: Long, date: LocalDate, exerciseId: String) =
        SetLog(
            id = sessionId,
            sessionId = sessionId,
            dayKey = date.toString(),
            exerciseId = exerciseId,
            setIndex = 1,
            reps = 8,
            weightKg = 20.0,
            stampedAt = stamp(date),
        )

    private val swing = CustomExercise(
        exerciseId = CustomExercise.idFor("kettlebell swing"),
        name = "Kettlebell swing",
        muscles = "chest",
        createdAt = stamp(today.minusDays(1)),
    )

    @Test
    fun `a session made only of hand-typed movements loads the muscles it named`() {
        val logs = listOf(session(1, today.minusDays(1)))
        val sets = listOf(set(1, today.minusDays(1), swing.exerciseId))

        val records = SessionResolver.loadHistory(
            logs = logs,
            sets = sets,
            exercises = catalog,
            customExercises = listOf(swing),
            since = since,
        )

        assertEquals(1, records.size)
        assertEquals(listOf("chest"), records.first().muscles)
    }

    @Test
    fun `without the custom rows the same session heats nothing at all`() {
        // The defect, pinned. An unknown id contributes nothing and the session's own stored
        // muscle list is empty, so the work vanishes from the figure entirely.
        val logs = listOf(session(1, today.minusDays(1)))
        val sets = listOf(set(1, today.minusDays(1), swing.exerciseId))

        val records = SessionResolver.loadHistory(
            logs = logs,
            sets = sets,
            exercises = catalog,
            since = since,
        )

        assertTrue(records.isEmpty())
    }

    @Test
    fun `the catalog wins where a custom id collides with one of its own`() {
        // `CustomExercise.PREFIX` should make this impossible, but the merge direction is a
        // one-character difference in Kotlin and the wrong one lets a stale hand-typed row
        // shadow the real movement. iOS states the same rule as `uniquingKeysWith:`.
        val shadow = CustomExercise(
            exerciseId = "bench",
            name = "Bench (mine)",
            muscles = "quads",
            createdAt = stamp(today.minusDays(1)),
        )
        val logs = listOf(session(1, today.minusDays(1)))
        val sets = listOf(set(1, today.minusDays(1), "bench"))

        val records = SessionResolver.loadHistory(
            logs = logs,
            sets = sets,
            exercises = catalog,
            customExercises = listOf(shadow),
            since = since,
        )

        assertEquals(listOf("chest"), records.single().muscles)
    }

    @Test
    fun `lastTrained sees a custom-only session too`() {
        // `performedBySession` is shared by both, and a group trained only by hand-typed work
        // otherwise reads as never trained — which is what the readiness list ranks first.
        val logs = listOf(session(1, today.minusDays(2)))
        val sets = listOf(set(1, today.minusDays(2), swing.exerciseId))

        assertEquals(
            2,
            SessionResolver.lastTrained(today, plan, logs, sets, catalog, listOf(swing))["chest"],
        )
        assertNull(
            "without the custom rows the chest looks never trained",
            SessionResolver.lastTrained(today, plan, logs, sets, catalog)["chest"],
        )
    }

    @Test
    fun `heat reflects a custom-only session`() {
        val logs = listOf(session(1, today))
        val sets = listOf(set(1, today, swing.exerciseId))
        val now = today.atTime(11, 0)

        val warm = SessionResolver.heat(today, now, plan, logs, sets, catalog, listOf(swing))
        assertTrue("the chest should be warm", (warm["chest"] ?: 0.0) > 0.0)
        assertEquals(0.0, SessionResolver.heat(today, now, plan, logs, sets, catalog)["chest"] ?: 0.0, 0.0)
    }
}
