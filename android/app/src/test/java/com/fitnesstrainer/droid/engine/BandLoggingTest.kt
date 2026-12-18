package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.data.SetLog
import com.fitnesstrainer.droid.plan.BandTension
import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.LoadType
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * A band is an ordinal with an end, and a band history is not a weight history. Both of those
 * break the assumptions the set logger was built on, and both are cheap to get wrong quietly.
 */
class BandLoggingTest {
    private fun weightSet(kg: Double, reps: Int, day: String = "2026-08-01") = SetLog(
        sessionId = 1,
        dayKey = day,
        exerciseId = "rdl",
        setIndex = 1,
        reps = reps,
        weightKg = kg,
        stampedAt = 0,
        loadType = "weight",
    )

    private fun bandSet(t: BandTension, reps: Int, day: String = "2026-08-01") = SetLog(
        sessionId = 1,
        dayKey = day,
        exerciseId = "rdl",
        setIndex = 1,
        reps = reps,
        weightKg = null,
        stampedAt = 0,
        loadType = "band",
        bandTension = t.name,
    )

    // MARK: - Which load is in front of you

    @Test
    fun `the same exercise is a weight in the gym and a band at home`() {
        // The reason load type is asked per variant rather than per exercise. In the iOS catalog,
        // nearly every band exercise uses a weight in the gym.
        val rdl = Exercise(id = "rdl", loadGym = "weight", loadHome = "band")
        assertEquals(LoadType.WEIGHT, rdl.loadType(gymOpen = true))
        assertEquals(LoadType.BAND, rdl.loadType(gymOpen = false))
    }

    @Test
    fun `an unknown load type reads as a weight rather than throwing`() {
        // A plan written by a newer exporter must still open the app.
        assertEquals(LoadType.WEIGHT, LoadType.of("kettlebell-ish"))
    }

    // MARK: - Two histories, not one

    @Test
    fun `a band PR never competes with a weighted PR`() {
        // There is no kilogram value for a medium band. Ranking them together would put a
        // fictional number at the top of the history.
        val all = listOf(weightSet(60.0, 5), bandSet(BandTension.X_HEAVY, 20))
        val byWeight = WorkoutHistory.personalRecord(all, "rdl", LoadType.WEIGHT)
        val byBand = WorkoutHistory.personalRecord(all, "rdl", LoadType.BAND)
        assertEquals(60.0, byWeight?.weightKg)
        assertEquals(BandTension.X_HEAVY.name, byBand?.bandTension)
    }

    @Test
    fun `the band PR is the heaviest band, with reps breaking a tie`() {
        val all = listOf(
            bandSet(BandTension.LIGHT, 30),
            bandSet(BandTension.HEAVY, 8),
            bandSet(BandTension.HEAVY, 12),
        )
        val pr = WorkoutHistory.personalRecord(all, "rdl", LoadType.BAND)
        assertEquals(BandTension.HEAVY.name, pr?.bandTension)
        assertEquals(12, pr?.reps)
    }

    @Test
    fun `asking for a band history when only weights exist returns nothing`() {
        // Not an error, and not a weighted set dressed up as a band one.
        assertNull(WorkoutHistory.personalRecord(listOf(weightSet(40.0, 8)), "rdl", LoadType.BAND))
    }

    // MARK: - Progressing a band

    @Test
    fun `a recovered band suggests the next band up`() {
        val advice = OverloadSuggestion.suggestBand(
            bandSet(BandTension.LIGHT, 12),
            listOf("hamstrings"),
            emptyMap(),
        )
        assertTrue(advice, advice.contains("medium"))
    }

    @Test
    fun `the heaviest band suggests reps, because there is no next band`() {
        // The case a numeric stepper never has: the scale runs out. Saying "try the next band
        // up" at X_HEAVY is advice that cannot be followed.
        val advice = OverloadSuggestion.suggestBand(
            bandSet(BandTension.X_HEAVY, 12),
            listOf("hamstrings"),
            emptyMap(),
        )
        assertTrue(advice, advice.contains("heaviest band"))
        assertTrue(advice, advice.contains("reps"))
    }

    @Test
    fun `a hot muscle holds the band rather than advancing it`() {
        val advice = OverloadSuggestion.suggestBand(
            bandSet(BandTension.MEDIUM, 12),
            listOf("hamstrings"),
            mapOf("hamstrings" to 0.95),
        )
        assertTrue(advice, advice.contains("Still recovering"))
    }

    @Test
    fun `a band set with no tension recorded asks for one instead of guessing`() {
        val orphan = bandSet(BandTension.MEDIUM, 10).copy(bandTension = null)
        val advice = OverloadSuggestion.suggestBand(orphan, listOf("hamstrings"), emptyMap())
        assertTrue(advice, advice.contains("No band recorded"))
    }

    // MARK: - How a set reads back

    @Test
    fun `a band set prints its tension, not a weight`() {
        assertEquals("M×12", OverloadSuggestion.formatSet(bandSet(BandTension.MEDIUM, 12)))
        assertEquals("60×5", OverloadSuggestion.formatSet(weightSet(60.0, 5)))
    }
}
