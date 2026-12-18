package com.fitnesstrainer.droid.reminders

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * The shade should only ever hold today. The notification manager itself cannot be driven from
 * a JVM test, so the day-matching that decides what gets cleared is split out and tested here.
 *
 * Ported case for case from ios `NotificationHygieneTests.swift`, including its data — the
 * third case is the whole reason the function exists, and a `startsWith` reimplementation that
 * forgets the separator passes the other three.
 */
class NotificationHygieneTest {
    @Test
    fun yesterdaysNotificationsAreStale() {
        val delivered = listOf(
            "2026-07-29.morning_supps",
            "2026-07-29.winddown",
            "2026-07-30.morning_supps",
        )
        val stale = ReminderArming.staleIdentifiers(delivered, today = "2026-07-30")
        assertEquals(listOf("2026-07-29.morning_supps", "2026-07-29.winddown"), stale)
    }

    @Test
    fun todaysNotificationsSurvive() {
        val delivered = listOf("2026-07-30.lunch", "2026-07-30.prompt.wake")
        assertEquals(emptyList<String>(), ReminderArming.staleIdentifiers(delivered, today = "2026-07-30"))
    }

    @Test
    fun aSimilarDatePrefixIsNotMistakenForToday() {
        // Prefix matching without the separator would keep 2026-07-3 while clearing others.
        val delivered = listOf("2026-07-3.oops", "2026-07-300.oops")
        val stale = ReminderArming.staleIdentifiers(delivered, today = "2026-07-30")
        assertEquals("only an exact day plus a dot counts as today", 2, stale.size)
    }

    @Test
    fun anEmptyShadeIsFine() {
        assertEquals(emptyList<String>(), ReminderArming.staleIdentifiers(emptyList(), today = "2026-07-30"))
    }
}
