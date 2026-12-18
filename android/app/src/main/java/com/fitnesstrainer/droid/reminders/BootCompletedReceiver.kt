package com.fitnesstrainer.droid.reminders

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

/**
 * Re-arm everything after one of the four events that empties the queue behind the app's back.
 *
 * A reboot is the one with no ios analog and the reason this file exists:
 * `UNUserNotificationCenter` keeps its queue across a restart, `AlarmManager` does not. Without
 * it the app looks configured — the build day is stamped, the armed ids are on file — and
 * silently never fires again until the day happens to turn over.
 *
 * The other three do the same damage for different reasons, and none of them changes the day
 * either, which is why every one of these forces the rebuild rather than asking `isStale`.
 */
class BootCompletedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action !in REBUILD_ACTIONS) return
        // The rebuild reads Room and the plan asset, which is far past the ~10s a broadcast is
        // allowed to hold the main thread for. `goAsync` keeps the process alive until the
        // pass finishes and the result is released either way.
        val pending = goAsync()
        val app = context.applicationContext
        CoroutineScope(Dispatchers.IO).launch {
            try {
                ReminderSync.rebuild(app)
            } finally {
                pending.finish()
            }
        }
    }

    companion object {
        /**
         * - **Boot** clears every pending alarm.
         * - **A package replace** does the same, and this build is sideloaded onto the phone by
         *   `make android-install` rather than updated by a store, so it happens often.
         * - **The exact-alarm permission flipping** is what upgrades the queue from
         *   `setAndAllowWhileIdle` to `setExactAndAllowWhileIdle`. Nothing else notices it, so
         *   without this a grant does nothing until midnight.
         * - **A timezone change** invalidates every armed time: `atMillis` was computed against
         *   the zone the pass ran in, so after travel the whole day fires at the old zone's
         *   instants.
         */
        val REBUILD_ACTIONS = setOf(
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIMEZONE_CHANGED,
            "android.app.action.SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED",
        )
    }
}
