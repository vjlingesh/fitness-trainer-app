package com.fitnesstrainer.droid.engine

import com.fitnesstrainer.droid.plan.DayTemplate
import com.fitnesstrainer.droid.plan.Exercise
import com.fitnesstrainer.droid.plan.Phase
import com.fitnesstrainer.droid.plan.Slot
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SessionOptionsTest {
    private val exercises = mapOf(
        "squat" to Exercise(id = "squat", name = "Squat", muscles = listOf("quads")),
        "row" to Exercise(id = "row", name = "Row", muscles = listOf("mid_back")),
    )

    private fun slot(title: String, detail: String, kind: String = "strength") =
        Slot(kind = kind, title = title, detail = detail)

    private val phase = Phase(
        id = "a",
        week = listOf(
            DayTemplate(day = "Mon", slots = listOf(slot("Lower A", "squat"))),
            DayTemplate(day = "Tue", slots = listOf(slot("Upper A", "row"))),
            // Real parts of the plan with nothing to log against them.
            DayTemplate(day = "Wed", slots = listOf(slot("Rest + Recovery", "Walk, stretch, sleep in", "rest"))),
            DayTemplate(day = "Thu", slots = listOf(slot("Lower A", "squat"))),
        ),
    )

    @Test
    fun `a session with nothing to log is not offered as a replacement`() {
        // A rest day and a prose-detail cardio slot are real, but there is nothing to record
        // against them, so offering one as a stand-in for a session is offering a dead end.
        val options = SessionOptions.forPhase(phase, exercises, excluding = null)
        assertFalse(options.any { it.title == "Rest + Recovery" })
    }

    @Test
    fun `today's own session is not offered as an alternative to itself`() {
        val options = SessionOptions.forPhase(phase, exercises, excluding = "Lower A")
        assertEquals(listOf("Upper A"), options.map { it.title })
    }

    @Test
    fun `a session appearing twice in the week is offered once`() {
        // Lower A runs Mon and Thu. Two identical rows make a list look untrustworthy.
        val options = SessionOptions.forPhase(phase, exercises, excluding = null)
        assertEquals(1, options.count { it.title == "Lower A" })
    }

    @Test
    fun `template order is kept, so the list reads like the week does`() {
        val options = SessionOptions.forPhase(phase, exercises, excluding = null)
        assertEquals(listOf("Lower A", "Upper A"), options.map { it.title })
    }

    @Test
    fun `a phase with nothing loggable offers nothing rather than everything`() {
        val restOnly = Phase(
            id = "b",
            week = listOf(DayTemplate(day = "Sun", slots = listOf(slot("Rest", "sleep", "rest")))),
        )
        assertTrue(SessionOptions.forPhase(restOnly, exercises, excluding = null).isEmpty())
    }
}
