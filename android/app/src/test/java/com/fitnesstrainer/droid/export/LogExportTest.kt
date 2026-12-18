package com.fitnesstrainer.droid.export

import com.fitnesstrainer.droid.data.CustomExercise
import com.fitnesstrainer.droid.data.DayShapeOverride
import com.fitnesstrainer.droid.data.ExerciseNote
import com.fitnesstrainer.droid.data.MealLog
import com.fitnesstrainer.droid.data.MealTick
import com.fitnesstrainer.droid.data.PinnedExercise
import com.fitnesstrainer.droid.data.SessionLog
import com.fitnesstrainer.droid.data.SetLog
import com.fitnesstrainer.droid.data.SleepLog
import com.fitnesstrainer.droid.data.SupplementTick
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LogExportTest {
    private fun session(
        id: Long = 1,
        day: String = "2026-08-29",
        title: String = "Lower Strength",
        kind: String = "strength",
        muscles: String = "quads,glutes",
        done: Boolean = true,
    ) = SessionLog(
        id = id,
        dayKey = day,
        kind = kind,
        title = title,
        muscles = muscles,
        done = done,
        stampedAt = 1_000L,
    )

    private fun build(
        sessions: List<SessionLog> = listOf(session()),
        sets: List<SetLog> = emptyList(),
        notes: List<ExerciseNote> = emptyList(),
        sleep: List<SleepLog> = emptyList(),
        mealTicks: List<MealTick> = emptyList(),
        supplementTicks: List<SupplementTick> = emptyList(),
        meals: List<MealLog> = emptyList(),
        customExercises: List<CustomExercise> = emptyList(),
        pinnedExercises: List<PinnedExercise> = emptyList(),
        overrides: List<DayShapeOverride> = emptyList(),
    ) = LogExport.build(
        exportedAt = "2026-08-29T10:00:00",
        planGenerated = "2026-08-27",
        schemaVersion = 5,
        sessions = sessions,
        sets = sets,
        notes = notes,
        sleep = sleep,
        mealTicks = mealTicks,
        supplementTicks = supplementTicks,
        meals = meals,
        customExercises = customExercises,
        pinnedExercises = pinnedExercises,
        overrides = overrides,
    )

    // MARK: - The property the whole design exists to guarantee

    @Test
    fun `no api key can appear in an export, because none is in the database to find`() {
        // The key lives in its own SharedPreferences file, never in Room. This walks every
        // table the export reads and asserts the encoded result carries nothing key-shaped.
        // If someone ever adds a column that stores it, this is what fails.
        val payload = build(
            meals = listOf(
                MealLog(
                    dayKey = "2026-08-29",
                    slot = "lunch",
                    name = "Chicken and rice",
                    kcal = 510,
                    proteinG = 45,
                    described = "Grilled chicken with rice",
                    estimateJson = """{"kcal":510,"proteinG":45}""",
                    stampedAt = 2_000L,
                ),
            ),
            sessions = listOf(session().copy(note = "felt strong")),
        )
        val json = LogExport.encode(payload)
        assertFalse("an OpenRouter key appeared in the export", json.contains("sk-or"))
        assertFalse(json.contains("apiKey", ignoreCase = true))
        assertFalse(json.contains("Authorization", ignoreCase = true))
    }

    // MARK: - Shape

    @Test
    fun `sets and notes nest under the session that owns them`() {
        // sessionId is an autoincrement local to this phone and means nothing in the repo, so
        // a flat list keyed by it would force the reader to rebuild a relationship this side
        // already knows.
        val payload = build(
            sessions = listOf(session(id = 7)),
            sets = listOf(
                SetLog(
                    sessionId = 7,
                    dayKey = "2026-08-29",
                    exerciseId = "squat",
                    setIndex = 1,
                    reps = 8,
                    weightKg = 40.0,
                    stampedAt = 1_100L
                ),
                SetLog(
                    sessionId = 7,
                    dayKey = "2026-08-29",
                    exerciseId = "squat",
                    setIndex = 2,
                    reps = 7,
                    weightKg = 40.0,
                    stampedAt = 1_200L
                ),
            ),
            notes = listOf(
                ExerciseNote(sessionId = 7, exerciseId = "squat", text = "knee ok", stampedAt = 1_300L),
            ),
        )
        assertEquals(1, payload.sessions.size)
        assertEquals(2, payload.sessions[0].sets.size)
        assertEquals(1, payload.sessions[0].notes.size)
        assertEquals("knee ok", payload.sessions[0].notes[0].text)
    }

    @Test
    fun `a set whose session is gone is dropped rather than floated to the top`() {
        // It cannot be interpreted without the session that gave it a date and a title, so
        // carrying it would export a number with no way to read it.
        val payload = build(
            sessions = listOf(session(id = 7)),
            sets = listOf(
                SetLog(
                    sessionId = 999,
                    dayKey = "2026-08-29",
                    exerciseId = "squat",
                    setIndex = 1,
                    reps = 8,
                    weightKg = 40.0,
                    stampedAt = 1_100L
                ),
            ),
        )
        assertTrue(payload.sessions.single().sets.isEmpty())
    }

    @Test
    fun `muscles travel as a list, not the comma string Room stores`() {
        val payload = build(sessions = listOf(session(muscles = "quads,glutes")))
        assertEquals(listOf("quads", "glutes"), payload.sessions[0].muscles)
    }

    @Test
    fun `a session with no muscles exports an empty list, not a list holding one blank`() {
        // "".split(",") is [""] in Kotlin, which would export a muscle whose name is nothing.
        val payload = build(sessions = listOf(session(muscles = "")))
        assertEquals(emptyList<String>(), payload.sessions[0].muscles)
    }

    @Test
    fun `both the model's answer and the corrected numbers travel`() {
        // Either alone is an unfalsifiable claim: the estimate without the correction hides
        // that it was wrong, the correction without the estimate hides that it was a guess.
        val payload = build(
            meals = listOf(
                MealLog(
                    dayKey = "2026-08-29",
                    slot = "lunch",
                    name = "Dal and rice",
                    kcal = 700,
                    proteinG = 30,
                    estimateJson = """{"kcal":520,"proteinG":22}""",
                    stampedAt = 2_000L,
                ),
            ),
        )
        val meal = payload.meals.single()
        assertEquals(700, meal.kcal)
        assertTrue("the model's original answer did not travel", meal.estimate!!.contains("520"))
    }

    @Test
    fun `a half-filled night is exported as it stands`() {
        // Marking sleep without a wake stamp yet is the normal overnight state, not an error.
        val payload = build(
            sleep = listOf(SleepLog(dayKey = "2026-08-29", sleptAt = 500L, wakeAt = null)),
        )
        val night = payload.sleep.single()
        assertEquals(500L, night.sleptAt)
        assertNull(night.wakeAt)
    }

    @Test
    fun `an empty database still encodes to a readable file`() {
        // The export button works on day one, before anything has been logged.
        val json = LogExport.encode(build(sessions = emptyList()))
        assertTrue(json.contains("\"planGenerated\": \"2026-08-27\""))
        assertTrue(json.contains("\"sessions\": []"))
    }

    @Test
    fun `ticks carry which thing was ticked, not just the day`() {
        val payload = build(
            mealTicks = listOf(MealTick(dayKey = "2026-08-29", slot = "breakfast", stampedAt = 1L)),
            supplementTicks = listOf(
                SupplementTick(dayKey = "2026-08-29", supplementId = "vitamin_d3_k2", takenAt = 2L),
            ),
        )
        assertEquals("breakfast", payload.mealTicks.single().id)
        assertEquals("vitamin_d3_k2", payload.supplementTicks.single().id)
    }
}
