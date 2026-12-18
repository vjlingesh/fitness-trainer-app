package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.data.SessionLog
import com.fitnesstrainer.droid.data.SetLog
import com.fitnesstrainer.droid.plan.Body
import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.MuscleGroup
import com.fitnesstrainer.droid.plan.Plan
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.LocalDate
import java.time.ZoneId

/**
 * `lastTrained` answers "how long since this group was actually loaded", which the readiness
 * list needs because heat alone cannot separate a group that recovered yesterday from one that
 * has never been trained at all.
 */
class LastTrainedTest {
    private val zone: ZoneId = ZoneId.systemDefault()
    private val today: LocalDate = LocalDate.of(2026, 8, 28)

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

    /**
     * The resolved catalog, which is what every screen passes. There are no ladders in this
     * fixture, so `resolve` would return this map unchanged.
     */
    private val catalog = plan.exercisesById

    private fun session(id: Long, date: LocalDate, muscles: String, done: Boolean = true) =
        SessionLog(
            id = id,
            dayKey = date.toString(),
            kind = "strength",
            title = "S$id",
            muscles = muscles,
            done = done,
            stampedAt = stamp(date),
        )

    private fun set(sessionId: Long, date: LocalDate, exerciseId: String) =
        SetLog(
            id = sessionId,
            sessionId = sessionId,
            dayKey = date.toString(),
            exerciseId = exerciseId,
            setIndex = 1,
            reps = 5,
            weightKg = 60.0,
            stampedAt = stamp(date),
        )

    @Test
    fun `a group never hit is absent rather than zero`() {
        val result = SessionResolver.lastTrained(today, plan, emptyList(), emptyList(), catalog)
        assertNull("never-trained must be absent; zero would read as trained today", result["chest"])
        assertFalse(result.containsKey("chest"))
    }

    @Test
    fun `days since counts whole days back from the date asked about`() {
        val logs = listOf(session(1, today.minusDays(3), "chest"))
        assertEquals(3, SessionResolver.lastTrained(today, plan, logs, emptyList(), catalog)["chest"])
    }

    @Test
    fun `trained today is zero`() {
        val logs = listOf(session(1, today, "chest"))
        assertEquals(0, SessionResolver.lastTrained(today, plan, logs, emptyList(), catalog)["chest"])
    }

    @Test
    fun `the most recent hit wins`() {
        val logs = listOf(
            session(1, today.minusDays(9), "chest"),
            session(2, today.minusDays(2), "chest"),
            session(3, today.minusDays(5), "chest"),
        )
        assertEquals(2, SessionResolver.lastTrained(today, plan, logs, emptyList(), catalog)["chest"])
    }

    @Test
    fun `an unfinished session does not count`() {
        val logs = listOf(session(1, today.minusDays(1), "chest", done = false))
        assertNull(SessionResolver.lastTrained(today, plan, logs, emptyList(), catalog)["chest"])
    }

    @Test
    fun `sets win over the stored muscle list where sets exist`() {
        // The session claims the chest; the sets say only squats happened. Skipping the bench
        // must leave the chest untouched, exactly as loadHistory treats it.
        val logs = listOf(session(1, today.minusDays(1), "chest"))
        val sets = listOf(set(1, today.minusDays(1), "squat"))
        val result = SessionResolver.lastTrained(today, plan, logs, sets, catalog)
        assertEquals(1, result["quads"])
        assertNull("the chest was claimed but never actually loaded", result["chest"])
    }

    @Test
    fun `an unknown exercise id contributes nothing and falls back to the stored list`() {
        // "Sets were logged and they worked nothing" is not a reading this can make.
        val logs = listOf(session(1, today.minusDays(4), "chest"))
        val sets = listOf(set(1, today.minusDays(4), "not_in_catalog"))
        assertEquals(4, SessionResolver.lastTrained(today, plan, logs, sets, catalog)["chest"])
    }

    @Test
    fun `a future stamp is ignored rather than counted as negative days`() {
        val logs = listOf(session(1, today.plusDays(2), "chest"))
        assertNull(SessionResolver.lastTrained(today, plan, logs, emptyList(), catalog)["chest"])
    }
}
