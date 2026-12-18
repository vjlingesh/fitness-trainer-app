package com.fitnesstrainer.droid.reminders

import com.fitnesstrainer.droid.engine.DayPlanner
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.ZoneId

/**
 * The rebuild pass, against a fake OS.
 *
 * The plan for this card said the scheduler "cannot be unit-tested". That was true of the shape
 * it described — one function calling `AlarmManager` directly — and not of the problem: behind
 * [AlarmGateway] and [ReminderState] the decisions are ordinary Kotlin. What genuinely needs a
 * phone is narrower than it looked: whether a banner appears, whether it survives Doze, whether
 * a reboot re-arms. Which alarms get armed, in what order, and with which API is all here.
 */
class ReminderSchedulerTest {
    private val monday = LocalDate.of(2026, 7, 27)
    private val zone: ZoneId = ZoneId.of("Europe/London")
    private val wakeDefault: LocalTime = LocalTime.of(6, 30)

    /** Records what the OS was asked to do, in order. */
    private class FakeGateway(override val canScheduleExact: Boolean = true) : AlarmGateway {
        val calls = mutableListOf<String>()
        val armedExact = mutableMapOf<String, Boolean>()

        override fun arm(request: ReminderRequest, exact: Boolean) {
            calls += "arm:${request.id}"
            armedExact[request.id] = exact
        }

        override fun cancel(id: String) {
            calls += "cancel:$id"
        }
    }

    private class FakeState(
        override var lastBuildDay: String? = null,
        override var armedIds: Set<String> = emptySet(),
    ) : ReminderState

    private fun supplement(id: String, at: LocalTime, on: LocalDate) = DayPlanner.PlannedEvent(
        id = id,
        kind = DayPlanner.PlannedEvent.Kind.SUPPLEMENT,
        title = "$id title",
        detail = "",
        time = on.atTime(at),
        pinned = false,
        refs = listOf(id),
    )

    /** One supplement a day at 09:00, every day. */
    private val oneADay: (LocalDate) -> List<DayPlanner.PlannedEvent> =
        { date -> listOf(supplement("morning_supps", LocalTime.of(9, 0), date)) }

    private fun reschedule(
        gateway: AlarmGateway,
        state: ReminderState,
        now: LocalDateTime = monday.atTime(5, 0),
        wakeLogged: LocalDateTime? = monday.atTime(6, 40),
        completed: Set<String> = emptySet(),
        plan: (LocalDate) -> List<DayPlanner.PlannedEvent> = oneADay,
    ) = ReminderScheduler.reschedule(
        gateway = gateway,
        state = state,
        from = monday,
        now = now,
        wakeDefault = wakeDefault,
        zone = zone,
        wakeLogged = wakeLogged,
        completed = completed,
        plan = plan,
    )

    @Test
    fun everyPreviouslyArmedIdIsCancelledBeforeAnythingIsArmed() {
        // Android has no "remove all pending", so a stale id nobody cancels stays live for good.
        val gateway = FakeGateway()
        val state = FakeState(armedIds = setOf("2026-07-26.morning_supps", "2026-07-26.prompt.wake"))

        reschedule(gateway, state)

        val firstArm = gateway.calls.indexOfFirst { it.startsWith("arm:") }
        val cancels = gateway.calls.take(firstArm)
        assertEquals(
            setOf("cancel:2026-07-26.morning_supps", "cancel:2026-07-26.prompt.wake"),
            cancels.toSet(),
        )
        assertTrue("nothing may be armed before the old set is cancelled", firstArm > 0)
    }

    @Test
    fun theArmedSetIsRememberedSoTheNextPassCanCancelIt() {
        val gateway = FakeGateway()
        val state = FakeState()

        val armed = reschedule(gateway, state)

        assertEquals(armed, state.armedIds)
        assertEquals(gateway.calls.filter { it.startsWith("arm:") }.map { it.removePrefix("arm:") }.toSet(), armed)
        assertEquals("2026-07-27", state.lastBuildDay)
    }

    @Test
    fun exactAlarmsAreUsedWhenThePermissionIsGranted() {
        val gateway = FakeGateway(canScheduleExact = true)
        reschedule(gateway, FakeState())
        assertTrue(gateway.armedExact.values.all { it })
    }

    @Test
    fun aRevokedExactAlarmPermissionDegradesInsteadOfArmingNothing() {
        // The whole rebuild still runs; the reminders just lose the minute guarantee.
        val gateway = FakeGateway(canScheduleExact = false)
        val armed = reschedule(gateway, FakeState())
        assertTrue(armed.isNotEmpty())
        assertTrue(gateway.armedExact.values.none { it })
    }

    @Test
    fun anAlarmWhoseTimeHasPassedIsNotReArmed() {
        // A rebuild at 10:00 must not re-arm the 09:00 dose — the banner already fired, and a
        // duplicate at the same clock minute is worse than the one that was missed.
        val gateway = FakeGateway()
        reschedule(gateway, FakeState(), now = monday.atTime(10, 0))
        assertFalse(gateway.armedExact.containsKey("2026-07-27.morning_supps"))
        assertTrue(gateway.armedExact.containsKey("2026-07-28.morning_supps"))
    }

    @Test
    fun theWeekIsArmedButOnlyTheFirstThreeDaysInFull() {
        val gateway = FakeGateway()
        val armed = reschedule(gateway, FakeState(), wakeLogged = null)

        // Seven days out, and the far ones carry the morning nudge alone.
        assertEquals(
            listOf("2026-07-27", "2026-07-28", "2026-07-29"),
            armed.filter { it.endsWith(".morning_supps") }.map { it.substringBefore('.') }.sorted(),
        )
        assertEquals(7, armed.count { it.endsWith(".prompt.wake") })
    }

    @Test
    fun todaysTicksNeverSuppressTomorrowsReminder() {
        // `completed` is a fact about today. Carried forward it would arm the rest of the week
        // as already done, and every one of those ticks would then contradict it.
        val gateway = FakeGateway()
        val armed = reschedule(gateway, FakeState(), completed = setOf("morning_supps"))

        assertFalse(armed.contains("2026-07-27.morning_supps"))
        assertTrue(armed.contains("2026-07-28.morning_supps"))
    }

    @Test
    fun todaysWakeStampNeverSuppressesTomorrowsMorningNudge() {
        val gateway = FakeGateway()
        val armed = reschedule(gateway, FakeState(), wakeLogged = monday.atTime(6, 40))

        assertFalse(armed.contains("2026-07-27.prompt.wake"))
        assertTrue(armed.contains("2026-07-28.prompt.wake"))
    }

    @Test
    fun aDayThatArmsNothingIsStillRecordedAsBuilt() {
        // Otherwise every foreground re-runs the pass forever, looking for work that isn't there.
        val gateway = FakeGateway()
        val state = FakeState()

        val armed = reschedule(gateway, state, wakeLogged = monday.atTime(6, 40), plan = { emptyList() })

        // Only the six future morning nudges; today's is suppressed by the stamp.
        assertEquals(6, armed.size)
        assertEquals("2026-07-27", state.lastBuildDay)
    }

    // MARK: - rescheduleIfDayChanged

    @Test
    fun aQueueBuiltForTodayIsLeftAlone() {
        val gateway = FakeGateway()
        val state = FakeState(lastBuildDay = "2026-07-27", armedIds = setOf("2026-07-27.morning_supps"))

        val rebuilt = ReminderScheduler.rescheduleIfDayChanged(
            gateway = gateway,
            state = state,
            from = monday,
            now = monday.atTime(5, 0),
            wakeDefault = wakeDefault,
            zone = zone,
            plan = oneADay,
        )

        assertFalse(rebuilt)
        assertEquals(emptyList<String>(), gateway.calls)
        assertEquals(setOf("2026-07-27.morning_supps"), state.armedIds)
    }

    @Test
    fun theFirstForegroundOfANewDayRebuilds() {
        // The queue goes stale on its own: the session comes from recovery debt, and debt decays
        // hourly, so nothing the user did would otherwise trigger this.
        val gateway = FakeGateway()
        val state = FakeState(lastBuildDay = "2026-07-26", armedIds = setOf("2026-07-26.morning_supps"))

        val rebuilt = ReminderScheduler.rescheduleIfDayChanged(
            gateway = gateway,
            state = state,
            from = monday,
            now = monday.atTime(5, 0),
            wakeDefault = wakeDefault,
            zone = zone,
            plan = oneADay,
        )

        assertTrue(rebuilt)
        assertTrue(gateway.calls.contains("cancel:2026-07-26.morning_supps"))
        assertEquals("2026-07-27", state.lastBuildDay)
    }

    @Test
    fun aFirstRunWithNoStoredDayRebuilds() {
        val gateway = FakeGateway()
        val state = FakeState(lastBuildDay = null)

        val rebuilt = ReminderScheduler.rescheduleIfDayChanged(
            gateway = gateway,
            state = state,
            from = monday,
            now = monday.atTime(5, 0),
            wakeDefault = wakeDefault,
            zone = zone,
            plan = oneADay,
        )

        assertTrue(rebuilt)
        assertTrue(state.armedIds.isNotEmpty())
    }
}
