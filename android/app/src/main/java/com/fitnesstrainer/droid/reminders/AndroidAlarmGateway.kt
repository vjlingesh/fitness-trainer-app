package com.fitnesstrainer.droid.reminders

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build

/**
 * [AlarmGateway] on `AlarmManager`. Four calls, no decisions — every question of what fires and
 * when was already answered in [ReminderArming] and [ReminderScheduler].
 *
 * The finished title and body ride along in the `PendingIntent`'s extras rather than being
 * recomputed when the alarm lands, which is what keeps [ReminderAlarmReceiver] plumbing: at fire
 * time there is no plan to read, no Room to open, and nothing left to get wrong.
 */
class AndroidAlarmGateway(private val context: Context) : AlarmGateway {
    private val manager = context.getSystemService(AlarmManager::class.java)

    /**
     * Read fresh every time, never cached: the user can revoke "Alarms & reminders" from system
     * settings with no app restart, and the next rebuild has to see that.
     *
     * Below API 31 the permission does not exist and exact alarms are always allowed.
     */
    override val canScheduleExact: Boolean
        get() = manager != null &&
            (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || manager.canScheduleExactAlarms())

    override fun arm(request: ReminderRequest, exact: Boolean) {
        val manager = manager ?: return
        val intent = Intent(context, ReminderAlarmReceiver::class.java).apply {
            action = ACTION_FIRE
            // Load-bearing. `PendingIntent` identity ignores extras, so two requests differing
            // only in their title would collide and the second would overwrite the first. The
            // id in the data URI is what makes each one its own alarm — and what makes
            // `cancel` able to name one without holding the original Intent.
            data = uri(request.id)
            putExtra(EXTRA_ID, request.id)
            putExtra(EXTRA_TITLE, request.title)
            putExtra(EXTRA_BODY, request.body)
            putExtra(EXTRA_CHANNEL, request.channelId)
        }
        val pending = PendingIntent.getBroadcast(
            context,
            request.id.hashCode(),
            intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        // Both are Doze-aware; only the first promises the minute. `RTC_WAKEUP` because these
        // are wall-clock times off the plan, not elapsed intervals — a reminder for 18:00 means
        // 18:00 whatever the device did in between.
        if (exact) {
            manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, request.atMillis, pending)
        } else {
            manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, request.atMillis, pending)
        }
    }

    override fun cancel(id: String) {
        val manager = manager ?: return
        // Rebuilt rather than remembered, and equal to the armed one because identity is
        // action + data + component: the extras left off here are exactly the fields
        // `PendingIntent` does not compare. `FLAG_NO_CREATE` returns null when nothing is
        // armed under this id, which is the ordinary case for an alarm that already fired.
        val intent = Intent(context, ReminderAlarmReceiver::class.java).apply {
            action = ACTION_FIRE
            data = uri(id)
        }
        val pending = PendingIntent.getBroadcast(
            context,
            id.hashCode(),
            intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_NO_CREATE,
        ) ?: return
        manager.cancel(pending)
        pending.cancel()
    }

    companion object {
        const val ACTION_FIRE = "com.fitnesstrainer.droid.REMINDER"
        const val EXTRA_ID = "id"
        const val EXTRA_TITLE = "title"
        const val EXTRA_BODY = "body"
        const val EXTRA_CHANNEL = "channel"

        private fun uri(id: String): Uri = Uri.parse("fitness-trainer://reminder/${Uri.encode(id)}")
    }
}
