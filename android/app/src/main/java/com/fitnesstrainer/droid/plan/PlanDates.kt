package com.fitnesstrainer.droid.plan

import java.time.DayOfWeek
import java.time.LocalDate
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.time.format.TextStyle
import java.time.temporal.WeekFields
import java.util.Locale

/**
 * Date arithmetic, kept out of the stores and screens so it stays testable — every helper
 * takes its "now" as an argument rather than reading the clock.
 */
object PlanDates {
    private val iso: DateTimeFormatter = DateTimeFormatter.ISO_LOCAL_DATE

    fun key(date: LocalDate): String = date.format(iso)

    fun date(key: String): LocalDate = LocalDate.parse(key, iso)

    /** For display only. The template is not keyed on this — see [dayKey]. */
    fun dayName(date: LocalDate): String =
        date.dayOfWeek.getDisplayName(TextStyle.FULL, Locale.ENGLISH).lowercase(Locale.ENGLISH)

    /** The week the template is written in, Monday first. */
    val weekOrder = listOf("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun")

    /**
     * The key a [DayTemplate] is filed under: "Mon" … "Sun". The exporter writes the short
     * form, so matching a day on [dayName] finds nothing at all.
     */
    fun dayKey(date: LocalDate): String = weekOrder[date.dayOfWeek.value - 1]

    fun startOfWeek(date: LocalDate): LocalDate = date.minusDays((date.dayOfWeek.value - 1).toLong())

    fun week(date: LocalDate): List<LocalDate> = (0..6).map { startOfWeek(date).plusDays(it.toLong()) }

    /**
     * Monday-first, and the first day of the month always starts week 1 — which is what
     * `minimalDaysInFirstWeek = 1` says, matching `Calendar`'s own default on iOS.
     *
     * Deliberately **not** locale-dependent, though iOS's `Calendar.current` is: [startOfWeek]
     * and [week] here are fixed Monday-first regardless of the device, and `weekOfMonth` exists
     * only to feed the same Monday-anchored planner. A locale-dependent answer would silently
     * disagree with the rest of this file on a Sunday-first device.
     */
    private val weekOfMonthFields: WeekFields = WeekFields.of(DayOfWeek.MONDAY, 1)

    /**
     * Which week of the month a date falls in, 1-6, counting Monday blocks from the 1st — a
     * month whose 1st falls late in a week can push its last few days into a 6th.
     * `monthly.yaml` only defines weeks 1-4, so weeks 5-6 place nothing.
     */
    fun weekOfMonth(date: LocalDate): Int = date.get(weekOfMonthFields.weekOfMonth())

    /** "07:30" -> LocalTime, tolerant of a missing or malformed value. */
    fun time(hhmm: String?, fallback: LocalTime = LocalTime.of(7, 0)): LocalTime =
        runCatching { LocalTime.parse(hhmm) }.getOrDefault(fallback)
}
