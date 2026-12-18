package com.fitnesstrainer.droid.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDateTime

/**
 * The greeting is the first line on the screen the user opens every morning, so the hour boundaries
 * are worth pinning: a "Good morning" at 2am reads as a bug, not as warmth.
 */
class PersonTest {
    private fun at(hour: Int) = Person.greeting(LocalDateTime.of(2026, 8, 30, hour, 0))

    @Test
    fun `every greeting carries the name`() {
        (0..23).forEach { hour ->
            assertTrue("hour $hour: ${at(hour)}", at(hour).contains(Person.NAME))
        }
    }

    @Test
    fun `the small hours are not called morning`() {
        assertEquals("Still up, Friend", at(2))
        assertEquals("Good morning, Friend", at(4))
    }

    @Test
    fun `the day rolls through morning, afternoon and evening`() {
        assertEquals("Good morning, Friend", at(9))
        assertEquals("Good afternoon, Friend", at(13))
        assertEquals("Good evening, Friend", at(19))
        assertEquals("Night, Friend", at(23))
    }

    @Test
    fun `a nudge puts the name in front and keeps the planner's sentence`() {
        assertEquals("Friend, pack it — you leave at 08:00", Person.nudge("Pack it — you leave at 08:00"))
    }

    @Test
    fun `an empty reason stays empty rather than becoming a bare name`() {
        assertEquals("", Person.nudge(""))
    }
}
