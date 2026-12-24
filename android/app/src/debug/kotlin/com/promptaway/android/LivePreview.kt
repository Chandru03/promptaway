package com.promptaway.android

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.util.Log
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.RemoteViews
import android.widget.ScrollView
import android.widget.TextView

private val names = listOf("Fix the login page", "Write the release notes", "Tidy up the tests", "Look into the slow query", "Update the icons", "Plan the next sprint")

/** Made-up sessions from letters: n needs you, w working, d done, f failed, s stopped. */
private fun pretend(who: String, helpers: Int, seconds: Int = 754): Live {
    val now = System.currentTimeMillis() / 1000.0
    return Live.of(who.split(",").mapIndexed { i, state ->
        Session("$i", names[i % names.size], "test", "/test", when (state) { "n" -> Status.NeedsYou; "w" -> Status.Working; else -> Status.Idle }, PromptMode.Direct, false, now, null,
            agents = helpers, workingSince = if (state in "nw") now - seconds + i * 60 else null, finishedAt = if (state in "nw") null else now,
            outcome = when (state) { "d" -> "done"; "f" -> "failed"; "s" -> "stopped"; else -> null })
    })!!
}

/**
 * Shows the live notification without a Mac, for looking at it on a real phone. Only adb can call it:
 * `adb shell am broadcast -n com.promptaway.android.debug/com.promptaway.android.LivePreview --es who w,w,w`
 * `--ei helpers 2` adds helpers to a single session. `--ez locked true` shows the one for a locked phone. Without `who` it goes away.
 */
class LivePreview : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val notifications = context.getSystemService(NotificationManager::class.java)
        val who = intent.getStringExtra("who") ?: return notifications.cancel(1)
        notifications.createNotificationChannel(NotificationChannel("preview", "Preview", NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val live = pretend(who, intent.getIntExtra("helpers", 0))
        // The look for other phones isn't shown on a Samsung one, but Android can say there whether it would accept it as a Live Update.
        val standard = live.notification(context, "preview", open, null, samsung = false)
        Log.i("LivePreview", "standard Live Update: " + runCatching { Notification::class.java.getMethod("hasPromotableCharacteristics").invoke(standard) }.getOrElse { "can't tell on this Android" })
        notifications.notify(1, live.notification(context, "preview", open, null, intent.getBooleanExtra("locked", false)))
    }
}

/**
 * Our parts of Samsung's chip, Now Bar and card, in frames as large as on a Z Fold 8, so every state can be seen on an emulator:
 * `adb shell am start -n com.promptaway.android.debug/com.promptaway.android.LiveFrames --es who "w w,w n,w,d"`
 */
class LiveFrames : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val night = resources.configuration.isNightModeActive
        val ink = if (night) Color.WHITE else Color.BLACK
        fun round(color: Int, radius: Float) = GradientDrawable().apply { setColor(color); cornerRadius = radius }
        fun text(it: String?, size: Float) = TextView(this).apply { text = it; textSize = size; setTextColor(ink); maxLines = 2 }
        fun part(live: Live, name: String) = OneUi.extras(this, live, true).getParcelable("android.ongoingActivityNoti.$name", RemoteViews::class.java)!!
        val list = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(20, 150, 20, 60); setBackgroundColor(if (night) 0xFF000000.toInt() else 0xFFC8CCD8.toInt()) }
        for (who in intent.getStringExtra("who").orEmpty().split(" ")) {
            val (mix, helpers) = "$who+0".split("+")
            val live = pretend(mix, helpers.toInt(), intent.getIntExtra("seconds", 754))
            val row = LinearLayout(this)
            val chip = FrameLayout(this).apply { background = round(OneUi.extras(this@LiveFrames, live, true).getInt("android.ongoingActivityNoti.chipBgColor"), 40f); setPadding(18, 3, 18, 3); addView(part(live, "chipExpandedView").apply(applicationContext, this)) }
            row.addView(FrameLayout(this).apply { addView(chip, FrameLayout.LayoutParams(-2, -2)) }, LinearLayout.LayoutParams(350, -2))
            // Icon, then 471 pixels for a title of 60 and our row of 125 at most.
            val pill = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; background = round(if (night) 0xFF26262A.toInt() else 0xFFF4F4F8.toInt(), 93f); setPadding(160, 0, 62, 0)
                addView(text(live.brief, 16f), LinearLayout.LayoutParams(471, 60)); addView(FrameLayout(this@LiveFrames).apply { addView(part(live, "chronometerRemoteView").apply(applicationContext, this)) }, LinearLayout.LayoutParams(471, 125)) }
            row.addView(pill, LinearLayout.LayoutParams(693, 185).apply { marginEnd = 40 })
            val card = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; background = round(if (night) 0xFF1C1C1E.toInt() else 0xFFFCFCFE.toInt(), 70f); setPadding(190, 37, 42, 52)
                addView(text(live.title, 16f)); addView(part(live, "chronometerRemoteView").apply(applicationContext, this)); live.text?.let { addView(text(it, 14f)) } }
            row.addView(card, LinearLayout.LayoutParams(1037, -2))
            list.addView(row, LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = 24 })
        }
        setContentView(ScrollView(this).apply { addView(list) })
    }
}
