package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.data.CustomExercise
import com.fitnesstrainer.droid.data.PinnedExercise
import com.fitnesstrainer.droid.data.SetLog
import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.LoadType
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WorkoutHistoryTest {
    private fun set(
        id: Long,
        sessionId: Long,
        day: String,
        exerciseId: String,
        index: Int,
        reps: Int,
        weight: Double?,
    ) = SetLog(
        id = id,
        sessionId = sessionId,
        dayKey = day,
        exerciseId = exerciseId,
        setIndex = index,
        reps = reps,
        weightKg = weight,
        stampedAt = 0L,
    )

    // MARK: - This session

    @Test
    fun `a session's sets come back in the order they were performed`() {
        val all = listOf(
            set(1, 10, "2026-08-28", "bench", 3, 6, 60.0),
            set(2, 10, "2026-08-28", "bench", 1, 8, 50.0),
            set(3, 10, "2026-08-28", "bench", 2, 7, 55.0),
        )
        assertEquals(listOf(1, 2, 3), WorkoutHistory.sets(all, 10, "bench").map { it.setIndex })
    }

    @Test
    fun `another exercise's sets are not this exercise's`() {
        val all = listOf(
            set(1, 10, "2026-08-28", "bench", 1, 8, 50.0),
            set(2, 10, "2026-08-28", "row", 1, 8, 40.0),
        )
        assertEquals(1, WorkoutHistory.sets(all, 10, "bench").size)
    }

    @Test
    fun `the next set number follows what is already logged`() {
        val all = listOf(set(1, 10, "2026-08-28", "bench", 1, 8, 50.0))
        assertEquals(2, WorkoutHistory.nextSetIndex(all, 10, "bench"))
        assertEquals("an untouched exercise starts at one", 1, WorkoutHistory.nextSetIndex(all, 10, "row"))
    }

    // MARK: - Last time

    @Test
    fun `last time is a whole session, not the single most recent set`() {
        // Showing one set of it would suggest a single-set workout.
        val all = listOf(
            set(1, 9, "2026-08-21", "bench", 1, 8, 50.0),
            set(2, 9, "2026-08-21", "bench", 2, 8, 50.0),
            set(3, 9, "2026-08-21", "bench", 3, 6, 55.0),
        )
        val previous = WorkoutHistory.previousSets(all, "bench", beforeDayKey = "2026-08-28")
        assertEquals(3, previous.size)
        assertEquals(listOf(1, 2, 3), previous.map { it.setIndex })
    }

    @Test
    fun `last time is the most recent earlier day, not every earlier day`() {
        val all = listOf(
            set(1, 8, "2026-08-14", "bench", 1, 8, 40.0),
            set(2, 9, "2026-08-21", "bench", 1, 8, 50.0),
        )
        val previous = WorkoutHistory.previousSets(all, "bench", beforeDayKey = "2026-08-28")
        assertEquals(1, previous.size)
        assertEquals(50.0, previous.single().weightKg!!, 1e-9)
    }

    @Test
    fun `today's own sets are never last time`() {
        val all = listOf(
            set(1, 9, "2026-08-21", "bench", 1, 8, 50.0),
            set(2, 10, "2026-08-28", "bench", 1, 8, 60.0),
        )
        val previous = WorkoutHistory.previousSets(all, "bench", beforeDayKey = "2026-08-28")
        assertEquals(50.0, previous.single().weightKg!!, 1e-9)
    }

    @Test
    fun `an exercise never trained has no last time`() {
        assertTrue(WorkoutHistory.previousSets(emptyList(), "bench", "2026-08-28").isEmpty())
    }

    // MARK: - Personal record

    @Test
    fun `the record is the heaviest set ever, not the most recent`() {
        val all = listOf(
            set(1, 8, "2026-08-14", "bench", 1, 5, 80.0),
            set(2, 9, "2026-08-21", "bench", 1, 8, 60.0),
        )
        assertEquals(80.0, WorkoutHistory.personalRecord(all, "bench", LoadType.WEIGHT)!!.weightKg!!, 1e-9)
    }

    @Test
    fun `reps break a tie on weight`() {
        val all = listOf(
            set(1, 8, "2026-08-14", "bench", 1, 5, 60.0),
            set(2, 9, "2026-08-21", "bench", 1, 9, 60.0),
        )
        assertEquals(9, WorkoutHistory.personalRecord(all, "bench", LoadType.WEIGHT)!!.reps)
    }

    @Test
    fun `a bodyweight set competes on reps and never displaces a loaded one`() {
        val all = listOf(
            set(1, 8, "2026-08-14", "pushup", 1, 30, null),
            set(2, 9, "2026-08-21", "pushup", 1, 5, 20.0),
        )
        assertEquals(
            "20kg for 5 beats bodyweight for 30",
            20.0,
            WorkoutHistory.personalRecord(all, "pushup", LoadType.WEIGHT)!!.weightKg!!,
            1e-9,
        )
    }

    @Test
    fun `an exercise never logged has no record`() {
        assertNull(WorkoutHistory.personalRecord(emptyList(), "bench", LoadType.WEIGHT))
    }

    // MARK: - Extras

    private val catalog = mapOf(
        "bench" to Exercise(id = "bench", name = "Bench"),
        "row" to Exercise(id = "row", name = "Row"),
        "curl" to Exercise(id = "curl", name = "Curl"),
    )
    private val planned = listOf(catalog.getValue("bench"))

    @Test
    fun `an exercise with sets logged against this session survives a rebuild`() {
        // The engine can rebuild a session after sets were logged against it. Dropping an
        // exercise that has real sets would hide work that actually happened.
        val extras = WorkoutHistory.extraExercises(
            slotTitle = "Upper A",
            sessionId = 10,
            planned = planned,
            catalog = catalog,
            customExercises = emptyList(),
            pins = emptyList(),
            setLogs = listOf(set(1, 10, "2026-08-28", "curl", 1, 10, 12.5)),
        )
        assertEquals(listOf("curl"), extras.map { it.id })
    }

    @Test
    fun `a pinned exercise shows even with nothing logged against it yet`() {
        val extras = WorkoutHistory.extraExercises(
            slotTitle = "Upper A",
            sessionId = 10,
            planned = planned,
            catalog = catalog,
            customExercises = emptyList(),
            pins = listOf(PinnedExercise(slotTitle = "Upper A", exerciseId = "row", pinnedAt = 0)),
            setLogs = emptyList(),
        )
        assertEquals(listOf("row"), extras.map { it.id })
    }

    @Test
    fun `a pin belongs to its own slot`() {
        val extras = WorkoutHistory.extraExercises(
            slotTitle = "Lower B",
            sessionId = 10,
            planned = planned,
            catalog = catalog,
            customExercises = emptyList(),
            pins = listOf(PinnedExercise(slotTitle = "Upper A", exerciseId = "row", pinnedAt = 0)),
            setLogs = emptyList(),
        )
        assertTrue(extras.isEmpty())
    }

    @Test
    fun `a custom exercise resolves like any other`() {
        val custom = CustomExercise(
            exerciseId = "custom:facepull",
            name = "Face Pull",
            muscles = "rear_delts,traps",
            createdAt = 0,
        )
        val extras = WorkoutHistory.extraExercises(
            slotTitle = "Upper A",
            sessionId = 10,
            planned = planned,
            catalog = catalog,
            customExercises = listOf(custom),
            pins = emptyList(),
            setLogs = listOf(set(1, 10, "2026-08-28", "custom:facepull", 1, 15, 10.0)),
        )
        assertEquals("Face Pull", extras.single().name)
        assertEquals(listOf("rear_delts", "traps"), extras.single().muscles)
    }

    @Test
    fun `a planned exercise is never also an extra`() {
        val extras = WorkoutHistory.extraExercises(
            slotTitle = "Upper A",
            sessionId = 10,
            planned = planned,
            catalog = catalog,
            customExercises = emptyList(),
            pins = listOf(PinnedExercise(slotTitle = "Upper A", exerciseId = "bench", pinnedAt = 0)),
            setLogs = listOf(set(1, 10, "2026-08-28", "bench", 1, 8, 50.0)),
        )
        assertTrue(extras.isEmpty())
    }

    @Test
    fun `an unknown exercise id contributes nothing rather than an empty row`() {
        val extras = WorkoutHistory.extraExercises(
            slotTitle = "Upper A",
            sessionId = 10,
            planned = planned,
            catalog = catalog,
            customExercises = emptyList(),
            pins = emptyList(),
            setLogs = listOf(set(1, 10, "2026-08-28", "deleted_from_catalog", 1, 8, 50.0)),
        )
        assertTrue(extras.isEmpty())
    }

    @Test
    fun `extras are ordered so the list does not reshuffle between recompositions`() {
        val extras = WorkoutHistory.extraExercises(
            slotTitle = "Upper A",
            sessionId = 10,
            planned = planned,
            catalog = catalog,
            customExercises = emptyList(),
            pins = listOf(PinnedExercise(slotTitle = "Upper A", exerciseId = "row", pinnedAt = 0)),
            setLogs = listOf(set(1, 10, "2026-08-28", "curl", 1, 10, 12.5)),
        )
        assertEquals(listOf("curl", "row"), extras.map { it.id })
    }
}
