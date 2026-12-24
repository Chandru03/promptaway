package com.promptaway.android

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Shows the live notification without a Mac, for looking at it on a real phone. Only adb can call it:
 * `adb shell am broadcast -n com.promptaway.android.debug/com.promptaway.android.LivePreview --es who w,w,w`
 * n needs you, w working, d done, f failed, s stopped. `--ei helpers 2` adds helpers to a single session. `--ez locked true` shows the one for a locked phone. Without `who` it goes away.
 */
class LivePreview : BroadcastReceiver() {
    private val names = listOf("Fix the login page", "Write the release notes", "Tidy up the tests", "Look into the slow query", "Update the icons", "Plan the next sprint")

    override fun onReceive(context: Context, intent: Intent) {
        val notifications = context.getSystemService(NotificationManager::class.java)
        val who = intent.getStringExtra("who") ?: return notifications.cancel(1)
        val now = System.currentTimeMillis() / 1000.0
        val sessions = who.split(",").mapIndexed { i, state ->
            Session("$i", names[i % names.size], "test", "/test", when (state) { "n" -> Status.NeedsYou; "w" -> Status.Working; else -> Status.Idle }, PromptMode.Direct, false, now, null,
                agents = intent.getIntExtra("helpers", 0), workingSince = if (state in "nw") now - 754 + i * 60 else null, finishedAt = if (state in "nw") null else now,
                outcome = when (state) { "d" -> "done"; "f" -> "failed"; "s" -> "stopped"; else -> null })
        }
        notifications.createNotificationChannel(NotificationChannel("preview", "Preview", NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        notifications.notify(1, Live.of(sessions)!!.notification(context, "preview", open, null, intent.getBooleanExtra("locked", false)))
    }
}
