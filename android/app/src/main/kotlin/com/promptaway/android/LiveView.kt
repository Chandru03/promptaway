package com.promptaway.android

import android.animation.ValueAnimator
import android.app.Notification
import android.app.PendingIntent
import android.content.Context
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.provider.Settings
import android.view.View
import android.widget.RemoteViews

/**
 * Which picture shows these agents. scripts/make-bots.py draws them and writes the list in values/bots.xml, in the order counted here.
 * Whoever needs the person comes first, then as many bots as there are agents at work, then one for all that's over.
 */
object Bots {
    /** One bot for each up to four. The scene with five stands for five or more, and the title has the number. */
    const val MOST = 5
    private const val ALONE = 2 * (MOST + 1) * 3
    private const val CHIPS = ALONE + 6

    /** A single session plays with its helpers. With several, there's one bot for each, as the text counts them. */
    fun working(parts: List<Live.Part>, helpers: Int) = parts.count { it == Live.Part.Working }.let { if (it == 1 && parts.size == 1) 1 + helpers else it }

    fun scene(parts: List<Live.Part>, helpers: Int = 0): Int {
        val waits = Live.Part.NeedsYou in parts
        val working = minOf(working(parts, helpers), MOST)
        val failed = Live.Part.Failed in parts
        val done = parts.count { it == Live.Part.Done }
        if (waits || working > 0) return ((if (waits) MOST + 1 else 0) + working) * 3 + if (failed) 2 else if ((done > 0 || Live.Part.Stopped in parts) && !(waits && working > 3)) 1 else 0
        return ALONE + if (failed) (if (parts.all { it == Live.Part.Failed }) 3 else 4) else if (done > 0) minOf(done, 3) - 1 else 5
    }

    /** The single bot in the status bar. */
    fun chip(parts: List<Live.Part>) = CHIPS + when { Live.Part.NeedsYou in parts -> 1; Live.Part.Working in parts -> 0; Live.Part.Failed in parts -> 2; Live.Part.Done in parts -> 3; else -> 4 }

    /** Plays by itself. The still one is for people who switched animations off. */
    fun picture(context: Context, place: Int): Int = context.resources.obtainTypedArray(if (ValueAnimator.areAnimatorsEnabled()) R.array.bots_moving else R.array.bots_still).run {
        try { getResourceId(place, 0) } finally { recycle() }
    }
}

/**
 * Samsung's own extras for its Now Bar, status bar chip and card. They're undocumented, and other phones ignore them.
 * The manifest says that the app supports them.
 */
object OneUi {
    private const val KEY = "android.ongoingActivityNoti."
    private const val NIGHT = 0xFF2A366C.toInt()
    private const val LAMP = 0xFFFFC247.toInt()
    /** One UI 8 and later. If a notification also asks to be a standard Live Update, One UI draws that one and ignores our views. */
    val here = Build.MANUFACTURER.equals("samsung", ignoreCase = true) && Build.VERSION.SDK_INT >= 36

    private fun everyone(context: Context) = runCatching { Settings.Secure.getInt(context.contentResolver, "enable_notification_nowbar_test", 0) == 1 }.getOrDefault(false)

    fun extras(context: Context, live: Live, listed: Boolean) = Bundle().apply {
        val head = Bots.picture(context, Bots.chip(live.parts))
        val waits = Live.Part.NeedsYou in live.parts
        fun RemoteViews.time(format: String? = null) = live.since?.let { setChronometer(R.id.live_time, SystemClock.elapsedRealtime() - (System.currentTimeMillis() - (it * 1000).toLong()), format, true) }
            ?: setViewVisibility(R.id.live_time, View.GONE)
        val stage = RemoteViews(context.packageName, R.layout.live_stage).apply {
            setImageViewResource(R.id.live_bots, Bots.picture(context, Bots.scene(live.parts, live.helpers)))
            // An empty first word. Where the bots leave too little room, the time moves to a second line that isn't shown, instead of being cut.
            time("\u200B %s")
        }

        putInt(KEY + "style", 1)
        // Without this, One UI 9 hides the chip of apps that aren't on Samsung's list. It also makes Android's standard layout say "Gemini Intelligence"
        // instead of the app's name. `style` gives us Samsung's layout, which says nothing, and the public version goes without it.
        // It brings Gemini's glow along. Developer options, "Live notifications for all apps" lets everyone in, and then we do without.
        if (listed && !everyone(context)) putBoolean(KEY + "automation", true)
        putString(KEY + "primaryInfo", live.title)
        // Names only go here: the card shows it, and the Now Bar never gets it. It does get `secondaryInfo` and everything below.
        live.text?.let { putString(KEY + "description", it) }
        putParcelable(KEY + "chipIcon", Icon.createWithResource(context, head))
        putInt(KEY + "chipBgColor", if (waits) LAMP else NIGHT)
        live.chip?.let { putCharSequence(KEY + "chipExpandedText", it) }
        putParcelable(KEY + "chipExpandedView", RemoteViews(context.packageName, R.layout.live_chip).apply {
            setImageViewResource(R.id.live_bots, head)
            if (waits) setTextColor(R.id.live_text, NIGHT)
            if (live.chip != null) { setTextViewText(R.id.live_text, live.chip); setViewVisibility(R.id.live_time, View.GONE) }
            else { setViewVisibility(R.id.live_text, View.GONE); time() }
        })
        // Meant for a clock, but it takes any view: 2 is the row under the title. A whole card of our own (`expandedRemoteView`) is removed by the phone
        // for apps that aren't on Samsung's list.
        putParcelable(KEY + "chronometerRemoteView", stage)
        putInt(KEY + "chronometerRemoteViewPosition", 2)
        // No `nowbarRemoteView`: One UI 9 draws its own text across it.
        putString(KEY + "nowbarPrimaryInfo", live.brief)
    }
}

/** A Live Update on Android 16 and later. The system counts the time and moves the bots by itself, so the app does nothing while an agent works. */
fun Live.notification(context: Context, channel: String, open: PendingIntent, dismiss: PendingIntent?, locked: Boolean = false, samsung: Boolean = OneUi.here): Notification {
    fun build(live: Live, listed: Boolean) = Notification.Builder(context, channel).setSmallIcon(R.drawable.notify).setColor(context.getColor(R.color.icon_back))
        .setContentTitle(live.title).setContentText(live.text).setContentIntent(open).setDeleteIntent(dismiss).setOngoing(true).setOnlyAlertOnce(true)
        .setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE).apply {
            if (since != null) setWhen((since * 1000).toLong()).setShowWhen(true).setUsesChronometer(true) else setShowWhen(false)
            if (samsung) addExtras(OneUi.extras(context, live, listed))
            else addExtras(Bundle().apply { putBoolean(Notification.EXTRA_REQUEST_PROMOTED_ONGOING, true) })
            if (Build.VERSION.SDK_INT >= 36 && !samsung) {
                chip?.let { setShortCriticalText(it) }
                setLargeIcon(Icon.createWithResource(context, Bots.picture(context, Bots.chip(parts))))
                // One piece per agent, each in the colour of its state.
                if (parts.size > 1) setStyle(Notification.ProgressStyle().setStyledByProgress(false).setProgress(parts.size)
                    .setProgressSegments(parts.map { Notification.ProgressStyle.Segment(1).setColor(it.color) }))
            } else if (live.text != null) setStyle(Notification.BigTextStyle().bigText(live.text))
        }
    val anonymous = copy(title = hidden, text = null)
    // One UI prints the app's name across our picture when it hides a private notification. So a locked phone gets a public one that only counts.
    // The one with names stays private: if the change comes late, the phone hides it by itself.
    if (locked) return build(anonymous, true).setVisibility(Notification.VISIBILITY_PUBLIC).build()
    return build(this, true).setVisibility(Notification.VISIBILITY_PRIVATE).setPublicVersion(build(anonymous, false).build()).build()
}
