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

/** What the little bots are doing. The pictures come from scripts/make-bots.py. [still] is for people who switched animations off, [drawn] is the width in drawn pixels. */
enum class Bots(val moving: Int, val still: Int, private val drawn: Int) {
    Typing(R.drawable.bots_1, R.drawable.bots_1_film, 31), Two(R.drawable.bots_2, R.drawable.bots_2_film, 41), Three(R.drawable.bots_3, R.drawable.bots_3_film, 62),
    Four(R.drawable.bots_4, R.drawable.bots_4_film, 83), Waving(R.drawable.bots_need, R.drawable.bots_need_film, 26), Napping(R.drawable.bots_nap, R.drawable.bots_nap_film, 24),
    Cheering(R.drawable.bots_done, R.drawable.bots_done_film, 30), Dizzy(R.drawable.bots_error, R.drawable.bots_error_film, 24);

    /** In dp, at the 36 dp height of live_stage.xml. All scenes are 26 drawn pixels high. */
    val width get() = drawn * 36 / 26

    companion object {
        /** Samsung's pill gives the row 179 dp. A smaller scene, then no time, then no sleeper. The title has the real numbers. */
        fun fits(all: List<Bots>): Pair<List<Bots>, Boolean> {
            fun List<Bots>.space() = sumOf { it.width + 8 }
            val some = if (all.size > 1) all.map { if (it == Four) Three else it } else all
            val shown = if (some.space() <= 179) some else some.dropLast(1)
            return shown to (shown.space() + 50 <= 179)  // also after an hour: 1:23:45
        }

        /** Most important first: whoever needs the person waves, those at work play together, and one stands for all that's over. */
        fun of(parts: List<Live.Part>, helpers: Int = 0): List<Bots> {
            val waiting = Live.Part.NeedsYou in parts
            val working = working(parts, helpers)
            return listOfNotNull(Waving.takeIf { waiting },
                when (working) { 0 -> null; 1 -> Typing; 2 -> Two; 3 -> Three; else -> Four },
                when {
                    Live.Part.Failed in parts -> Dizzy
                    Live.Part.Done in parts -> if (waiting || working > 0) Napping else Cheering
                    Live.Part.Stopped in parts -> Napping
                    else -> null
                })
        }

        /** A single session plays with its helpers. With several, there's one bot for each, as the text counts them. */
        fun working(parts: List<Live.Part>, helpers: Int) = parts.count { it == Live.Part.Working }.let { if (it == 1 && parts.size == 1) 1 + helpers else it }
    }
}

/**
 * Samsung's own extras for its Now Bar, status bar chip and card. They're undocumented, and other phones ignore them.
 * The manifest says that the app supports them.
 */
object OneUi {
    private const val KEY = "android.ongoingActivityNoti."
    private const val NIGHT = 0xFF2A366C.toInt()
    /** One UI 8 and later. If a notification also asks to be a standard Live Update, One UI draws that one and ignores our views. */
    val here = Build.MANUFACTURER.equals("samsung", ignoreCase = true) && Build.VERSION.SDK_INT >= 36

    private fun everyone(context: Context) = runCatching { Settings.Secure.getInt(context.contentResolver, "enable_notification_nowbar_test", 0) == 1 }.getOrDefault(false)

    fun extras(context: Context, live: Live, listed: Boolean) = Bundle().apply {
        val moves = ValueAnimator.areAnimatorsEnabled()
        val bots = Bots.of(live.parts, live.helpers)
        fun picture(of: Bots) = if (moves) of.moving else of.still
        val head = when (bots.first()) {
            Bots.Waving, Bots.Dizzy -> if (moves) R.drawable.bots_chip_need else R.drawable.bots_chip_need_film
            Bots.Cheering, Bots.Napping -> if (moves) R.drawable.bots_chip_done else R.drawable.bots_chip_done_film
            else -> if (moves) R.drawable.bots_chip_work else R.drawable.bots_chip_work_film
        }
        fun RemoteViews.time() = apply {
            if (live.since == null) setViewVisibility(R.id.live_time, View.GONE)
            else setChronometer(R.id.live_time, SystemClock.elapsedRealtime() - (System.currentTimeMillis() - (live.since * 1000).toLong()), null, true)
        }
        val (shown, clock) = Bots.fits(if (bots == listOf(Bots.Cheering)) List(minOf(live.parts.size, 3)) { Bots.Cheering } else bots)
        val stage = RemoteViews(context.packageName, R.layout.live_stage).apply {
            for ((bot, place) in shown.zip(listOf(R.id.live_first, R.id.live_second, R.id.live_third))) { setImageViewResource(place, picture(bot)); setViewVisibility(place, View.VISIBLE) }
            if (clock) time() else setViewVisibility(R.id.live_time, View.GONE)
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
        putInt(KEY + "chipBgColor", NIGHT)
        live.chip?.let { putCharSequence(KEY + "chipExpandedText", it) }
        putParcelable(KEY + "chipExpandedView", RemoteViews(context.packageName, R.layout.live_chip).apply {
            setImageViewResource(R.id.live_first, head)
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
fun Live.notification(context: Context, channel: String, open: PendingIntent, dismiss: PendingIntent?, locked: Boolean = false): Notification {
    fun build(live: Live, listed: Boolean) = Notification.Builder(context, channel).setSmallIcon(R.drawable.notify).setColor(context.getColor(R.color.icon_back))
        .setContentTitle(live.title).setContentText(live.text).setContentIntent(open).setDeleteIntent(dismiss).setOngoing(true).setOnlyAlertOnce(true)
        .setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE).apply {
            if (since != null) setWhen((since * 1000).toLong()).setShowWhen(true).setUsesChronometer(true) else setShowWhen(false)
            if (OneUi.here) addExtras(OneUi.extras(context, live, listed))
            else addExtras(Bundle().apply { putBoolean(Notification.EXTRA_REQUEST_PROMOTED_ONGOING, true) })
            if (Build.VERSION.SDK_INT >= 36 && !OneUi.here) {
                chip?.let { setShortCriticalText(it) }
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
