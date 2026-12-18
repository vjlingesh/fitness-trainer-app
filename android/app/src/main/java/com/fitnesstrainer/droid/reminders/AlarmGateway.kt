package com.fitnesstrainer.droid.reminders

/**
 * The four things [ReminderScheduler] needs the OS to do, and nothing else.
 *
 * This exists so the rebuild pass — cancel the old set, arm the new one, decide exact against
 * inexact, remember what was armed — is ordinary Kotlin with a fake behind it, instead of the
 * untestable lump the plan assumed it had to be. What is left on the other side of this
 * interface is four lines of `AlarmManager` with no decision in them.
 *
 * The split is not cosmetic: [canScheduleExact] flips at runtime when the user revokes "Alarms &
 * reminders" in system settings, so the fallback is a branch that has to be right on a phone
 * nobody is holding.
 */
interface AlarmGateway {
    /**
     * `AlarmManager.canScheduleExactAlarms()`. False on API 33+ until granted, and revocable
     * afterwards from system settings with no app restart — so it is read on every rebuild
     * rather than cached.
     */
    val canScheduleExact: Boolean

    /**
     * Arm one reminder. [exact] picks `setExactAndAllowWhileIdle` over
     * `setAndAllowWhileIdle`; both are Doze-aware, only the first promises the minute.
     */
    fun arm(request: ReminderRequest, exact: Boolean)

    /**
     * Cancel a previously armed reminder by its id.
     *
     * Android has no "remove all pending" the way `UNUserNotificationCenter` does, so the app
     * has to remember what it armed and take it back one at a time — which is what
     * [ReminderState.armedIds] is for.
     */
    fun cancel(id: String)
}

/**
 * What survives the process between rebuilds: the day the queue was built for, and the ids
 * currently armed.
 *
 * Both are scheduling state rather than a record of their body, so the real implementation is
 * `SharedPreferences` and not Room — same call as `TimeBoxPreference` and the theme mode.
 */
interface ReminderState {
    var lastBuildDay: String?
    var armedIds: Set<String>
}
