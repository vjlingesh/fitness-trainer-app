package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.data.SessionLog
import com.fitnesstrainer.droid.plan.Body
import com.fitnesstrainer.droid.plan.MuscleGroup
import com.fitnesstrainer.droid.ui.ROUTINE_LOG_KIND
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDateTime
import java.time.ZoneId

/**
 * Ticking the morning block warms the map without training anything.
 *
 * Those are two different rules reading the same log row, and the whole feature depends on
 * them disagreeing correctly: `countsAsTraining` must say no so the weekly deficit is
 * untouched, and `TrainingRecord.intensity` must scale the heat down so ten minutes of ankle
 * rocks doesn't read like a leg session.
 */
class RoutineHeatTest {
    private val zone: ZoneId = ZoneId.systemDefault()
    private val now: LocalDateTime = LocalDateTime.of(2026, 8, 29, 12, 0)

    private val body = Body(
        groups = listOf(
            MuscleGroup(id = "tibialis", name = "Tibialis", members = listOf("tibialis"), recoveryHours = 24),
            MuscleGroup(id = "quads", name = "Quads", members = listOf("quads"), recoveryHours = 48),
        ),
    )

    private fun log(kind: String, muscles: String, hoursAgo: Long = 0) = SessionLog(
        dayKey = "2026-08-29",
        kind = kind,
        title = if (kind == ROUTINE_LOG_KIND) "Morning Mobility" else "Lower Strength",
        muscles = muscles,
        done = true,
        stampedAt = now.minusHours(hoursAgo).atZone(zone).toInstant().toEpochMilli(),
    )

    @Test
    fun `a ticked routine never credits a weekly exposure`() {
        // The rule that stops a daily habit reading as training. `mobility` is what
        // `tickRoutine` writes, and the deficit engine asks exactly this question.
        assertFalse(log(ROUTINE_LOG_KIND, "tibialis").countsAsTraining)
    }

    @Test
    fun `but it does count as load, so the map can show it`() {
        assertTrue(log(ROUTINE_LOG_KIND, "tibialis").countsAsLoad)
    }

    @Test
    fun `a routine warms far less than the same muscles trained`() {
        val warmed = MuscleHeat.debtByMuscle(
            listOf(TrainingRecord(now, listOf("tibialis"), TrainingRecord.intensity(ROUTINE_LOG_KIND))),
            body,
            now,
        )
        val trained = MuscleHeat.debtByMuscle(
            listOf(TrainingRecord(now, listOf("tibialis"), TrainingRecord.intensity("strength"))),
            body,
            now,
        )
        val light = warmed["tibialis"] ?: 0.0
        val full = trained["tibialis"] ?: 0.0

        assertTrue("a ticked routine should warm the group at all", light > 0.0)
        assertTrue("a routine must not heat like a training session", light < full)
        // 0.35 is the mobility intensity. Pinned because "warm, not trained" is the feature.
        assertEquals(0.35, light / full, 0.001)
    }

    @Test
    fun `a routine with no muscles heats nothing and is not a bug`() {
        // Meditation is a routine too. It gets a checkbox because it is worth knowing it was
        // done, and it warms nothing because it warms nothing.
        assertFalse(log(ROUTINE_LOG_KIND, "").countsAsLoad)
    }

    @Test
    fun `warmth fades on the group's own recovery clock`() {
        val fresh = MuscleHeat.debtByMuscle(
            listOf(TrainingRecord(now, listOf("tibialis"), TrainingRecord.intensity(ROUTINE_LOG_KIND))),
            body,
            now,
        )["tibialis"] ?: 0.0
        val stale = MuscleHeat.debtByMuscle(
            listOf(
                TrainingRecord(
                    now.minusHours(20),
                    listOf("tibialis"),
                    TrainingRecord.intensity(ROUTINE_LOG_KIND),
                ),
            ),
            body,
            now,
        )["tibialis"] ?: 0.0
        // Tibialis recovers in 24h, so yesterday's mobility is nearly gone by now.
        assertTrue("warmth should decay like any other load", stale < fresh)
    }

    // Gradient (FT-024)

    @Test
    fun `heat does not clip so more hits read hotter`() {
        val record = TrainingRecord(now, listOf("quads"), 1.0)
        val one = MuscleHeat.heat(listOf(record), body, now)["quads"] ?: 0.0
        val two = MuscleHeat.heat(listOf(record, record), body, now)["quads"] ?: 0.0
        val three = MuscleHeat.heat(listOf(record, record, record), body, now)["quads"] ?: 0.0
        assertTrue(two > one)
        assertTrue(three > two)
    }

    @Test
    fun `shown separates one two and three hits`() {
        assertEquals(0.5507, MuscleHeat.shown(1.0), 0.001)
        assertEquals(0.7981, MuscleHeat.shown(2.0), 0.001)
        assertEquals(0.9093, MuscleHeat.shown(3.0), 0.001)
    }

    @Test
    fun `shown is strictly increasing and never reaches one`() {
        var previous = MuscleHeat.shown(0.0)
        assertEquals(0.0, previous, 0.0001)
        for (step in 1..40) {
            val value = MuscleHeat.shown(step / 10.0)
            assertTrue(value > previous)
            assertTrue(value < 1.0)
            previous = value
        }
    }

    /**
     * What the flat top cost: a group above raw debt 1 used to sit at full red, visibly
     * unchanged, for days.
     */
    @Test
    fun `shown moves day over day while debt is above one`() {
        val records = (0..2).map { TrainingRecord(now.minusHours(it.toLong()), listOf("quads"), 1.0) }
        val today = MuscleHeat.shown(MuscleHeat.heat(records, body, now)["quads"] ?: 0.0)
        val tomorrow = MuscleHeat.shown(MuscleHeat.heat(records, body, now.plusDays(1))["quads"] ?: 0.0)
        assertTrue(tomorrow < today - 0.02)
    }

    @Test
    fun `debtByMuscle still clamps for the engine`() {
        val record = TrainingRecord(now, listOf("quads"), 1.0)
        val debt = MuscleHeat.debtByMuscle(listOf(record, record, record), body, now)
        assertEquals(1.0, debt["quads"] ?: 0.0, 0.0001)
    }
}
