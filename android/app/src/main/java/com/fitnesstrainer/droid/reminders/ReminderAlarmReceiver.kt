package com.fitnesstrainer.droid.reminders

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.fitnesstrainer.droid.MainActivity
import com.fitnesstrainer.droid.R

/**
 * One alarm landed; post its banner.
 *
 * Everything this reads was decided at arming time and carried in the extras, so there is no
 * plan read, no Room access and no clock here. That is the whole reason the port is checkable
 * on the JVM: a rule that moved into this file would be a rule no test can see.
 */
class ReminderAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != AndroidAlarmGateway.ACTION_FIRE) return
        val id = intent.getStringExtra(AndroidAlarmGateway.EXTRA_ID) ?: return
        ReminderNotifier.post(
            context = context,
            id = id,
            title = intent.getStringExtra(AndroidAlarmGateway.EXTRA_TITLE).orEmpty(),
            body = intent.getStringExtra(AndroidAlarmGateway.EXTRA_BODY).orEmpty(),
            channelId = intent.getStringExtra(AndroidAlarmGateway.EXTRA_CHANNEL)
                ?: ReminderArming.CHANNEL_REMINDERS,
        )
    }
}

/**
 * Posting and un-posting, kept out of the receiver so the daily hygiene pass can reach the same
 * tag scheme without going through a broadcast.
 *
 * The reminder id is the notification *tag*, and its hash is the notification id. Android keys
 * a posted notification on the pair, so the tag is what lets [ReminderArming.staleIdentifiers]
 * read yesterday's banners back out of the shade — the hash alone would not be reversible.
 */
object ReminderNotifier {
    fun post(context: Context, id: String, title: String, body: String, channelId: String) {
        val manager = NotificationManagerCompat.from(context)
        // Denial degrades quietly, exactly as ios's `try? requestAuthorization` does: the alarm
        // still fired, the app still works, there is simply nothing to show. Posting anyway
        // would throw on API 33+.
        if (!manager.areNotificationsEnabled()) return

        // Channels survive a reinstall-free lifetime, but this receiver can be the first code to
        // run in a fresh process after a reboot, and a notification on an unknown channel is
        // dropped silently.
        NotificationChannels.ensure(context)

        // One shared PendingIntent, not one per reminder. Every banner opens the same screen
        // with the same Intent, so a per-id request code would only accumulate a new entry in
        // the system's table for every id that has ever fired — and ids carry the date, so that
        // set grows for as long as the app is installed.
        val open = PendingIntent.getActivity(
            context,
            0,
            Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

        val notification = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(body)
            // A supplement's reason runs past one line and is the half worth reading.
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()

        manager.notify(id, id.hashCode(), notification)
    }

    /**
     * Drop delivered banners belonging to any day but [today].
     *
     * Yesterday's reminders have no value once the day turns over — they ask for doses that are
     * either taken or missed, and neither is actionable now. Reading the shade rather than the
     * armed set is deliberate: an alarm that fired is no longer armed, so [ReminderState] has
     * already forgotten it.
     */
    fun clearStaleDelivered(context: Context, today: String) {
        val manager = context.getSystemService(android.app.NotificationManager::class.java) ?: return
        val delivered = manager.activeNotifications.mapNotNull { it.tag }
        for (id in ReminderArming.staleIdentifiers(delivered, today)) {
            manager.cancel(id, id.hashCode())
        }
    }
}
