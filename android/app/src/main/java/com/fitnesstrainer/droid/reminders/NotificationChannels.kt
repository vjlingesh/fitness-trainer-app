package com.fitnesstrainer.droid.reminders

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context

/**
 * The two channels every reminder is posted on, created once and never renamed.
 *
 * Android's answer to ios's `.timeSensitive`/`.active` interruption levels, with one difference
 * that matters: a channel's importance is the *initial* value only — the user can turn either one
 * down from system settings afterwards and the app cannot turn it back up. That is the intended
 * behaviour and the reason there are two: the day's reminders and the morning nudge are worth
 * silencing separately.
 *
 * Ids are the ones [ReminderArming] already stamps into each request, so a channel is chosen
 * where the reminder is decided rather than at fire time.
 */
object NotificationChannels {
    /**
     * Idempotent. `createNotificationChannel` on an existing id updates only name and
     * description — importance and sound stay wherever the user last left them, which is why this is
     * safe to call from `onCreate` and from the alarm receiver both.
     */
    fun ensure(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java) ?: return

        manager.createNotificationChannel(
            NotificationChannel(
                ReminderArming.CHANNEL_REMINDERS,
                "Reminders",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "Supplements, meals, sessions, mobility and the wind-down."
            },
        )

        manager.createNotificationChannel(
            NotificationChannel(
                ReminderArming.CHANNEL_WAKE,
                "Morning nudge",
                // Deliberately not HIGH. This one fires on a clock while the user may still be
                // asleep, and a reminder that punches through Do Not Disturb to ask whether
                // you're awake is a reminder that decides the answer.
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = "The single morning prompt that starts the day's timing."
            },
        )
    }
}
