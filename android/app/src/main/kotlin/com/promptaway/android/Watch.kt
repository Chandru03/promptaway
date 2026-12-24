package com.promptaway.android

import android.Manifest
import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.Network
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/** What the notification says. It never holds the question or command itself, because Android may show it on a locked screen. */
data class Alert(val title: String, val text: String, val hidden: String, val session: String?) {
    companion object {
        fun of(approvals: List<Approval>): Alert? {
            val one = approvals.firstOrNull() ?: return null
            if (approvals.size == 1) {
                val what = when {
                    one.questions != null -> "is waiting for your answer"
                    one.tool == "ExitPlanMode" -> "has a plan ready for you"
                    else -> "needs your permission to go on"
                }
                return Alert(one.sessionTitle, "This agent $what", "An agent $what", one.sessionId)
            }
            val title = "${approvals.size} ${if (approvals.all { it.questions != null }) "questions" else "requests"} are waiting"
            return Alert(title, approvals.map { it.sessionTitle }.distinct().joinToString(", "), title, approvals.map { it.sessionId }.distinct().singleOrNull())
        }
    }
}

/** The agents being watched, at a glance: in the status bar, on the lock screen and in Samsung's Now Bar. Names sessions, never what they ask or run. */
data class Live(val title: String, val text: String?, val chip: String?, val since: Double?, val session: String?, val hidden: String, val parts: List<Part>, val helpers: Int = 0) {
    /** A few words for the Now Bar, without names. */
    val brief: String get() {
        val waiting = parts.count { it == Part.NeedsYou }; val working = parts.count { it == Part.Working }; val failed = parts.count { it == Part.Failed }
        return when {
            waiting > 0 -> if (parts.size == 1) "Needs you" else if (waiting == 1) "1 needs you" else "$waiting need you"
            working > 0 -> if (parts.size > 1) "$working working" else if (helpers == 0) "Working" else if (helpers == 1) "1 agent helping" else "$helpers agents helping"
            failed > 0 -> if (parts.size == 1) "Error" else if (failed == 1) "1 error" else "$failed errors"
            parts.all { it == Part.Stopped } -> if (parts.size == 1) "Stopped" else "All stopped"
            else -> if (parts.size == 1) "Done" else "All done"
        }
    }

    enum class Part(val label: String, val color: Int) {
        NeedsYou("Needs you", 0xFFFFC247.toInt()), Working("Working", 0xFF6F86D6.toInt()), Failed("Stopped with an error", 0xFFD0503F.toInt()),
        Stopped("Stopped", 0xFF9AA2BD.toInt()), Done("Done", 0xFF3E9B6E.toInt())
    }

    companion object {
        private fun part(session: Session) = when {
            session.status == Status.NeedsYou -> Part.NeedsYou
            session.isRunning -> Part.Working
            session.outcome == "failed" -> Part.Failed
            session.outcome == "stopped" -> Part.Stopped
            else -> Part.Done
        }

        fun of(sessions: List<Session>): Live? {
            val groups = sessions.groupBy(::part).toSortedMap()
            val first = groups.keys.firstOrNull() ?: return null
            val parts = groups.flatMap { (part, those) -> those.map { part } }
            val since = sessions.filter { it.isRunning }.mapNotNull { it.workingSince }.minOrNull()
            fun count(part: Part) = groups[part]?.size ?: 0
            val one = sessions.singleOrNull()
            if (one != null) {
                val helpers = when { first != Part.Working || one.agents == 0 -> ""; one.agents == 1 -> " with 1 agent"; else -> " with ${one.agents} agents" }
                // Without a chip text, the status bar shows the running time.
                return Live(one.title, first.label + helpers, first.label.takeIf { first != Part.Working || since == null }?.let { if (first == Part.Failed) "Error" else it },
                    since, one.id, "An agent " + if (first == Part.NeedsYou) "needs you" else if (first == Part.Working) "is working" else if (first == Part.Failed) "stopped with an error" else "is done", parts, if (first == Part.Working) one.agents else 0)
            }
            val waiting = count(Part.NeedsYou); val working = count(Part.Working); val failed = count(Part.Failed)
            val title = when {
                waiting > 0 && working > 0 -> "$waiting ${if (waiting == 1) "needs" else "need"} you, $working working"
                waiting > 0 -> "$waiting ${if (waiting == 1) "agent needs" else "agents need"} you"
                working > 0 && failed > 0 -> "$working working, $failed with an error"
                working > 0 && working < sessions.size -> "$working working, ${sessions.size - working} finished"
                working > 0 -> "$working agents working"
                failed == sessions.size -> "$failed agents stopped with an error"
                failed > 0 -> "$failed with an error, ${sessions.size - failed} finished"
                sessions.size == 2 -> "Both agents have finished"
                else -> "All ${sessions.size} agents have finished"
            }
            // Android shows two lines. The bar below them has a piece for everyone, so nobody is forgotten.
            val (active, over) = groups.entries.partition { it.key == Part.NeedsYou || it.key == Part.Working }
            val finished = over.flatMap { (part, those) -> those.map { it.title + when (part) { Part.Failed -> " (error)"; Part.Stopped -> " (stopped)"; else -> "" } } }
            val lines = active.map { (part, those) -> (if (groups.size == 1) "" else "${part.label}: ") + those.joinToString(", ") { it.title } } +
                listOfNotNull(finished.takeIf { it.isNotEmpty() }?.joinToString(", ", if (active.isEmpty()) "" else if (over.all { it.key == Part.Done }) "Finished: " else "Ended: "))
            return Live(title, lines.take(2).joinToString("\n"),
                if (waiting > 1) "$waiting need you" else if (waiting > 0) "Needs you" else if (working > 0) "$working working" else if (failed == 1) "1 error" else if (failed > 0) "$failed errors" else "Done", since, groups[Part.NeedsYou]?.singleOrNull()?.id, title, parts)
        }
    }
}

/**
 * Stays connected while the app is out of sight, but only while an agent works or waits for an answer.
 * The Mac sends just the changes that matter, so the phone can sleep in between.
 */
class Watch : Service() {
    companion object {
        private const val TAG = "Watch"
        private const val ANSWERS = "answers"
        private const val CONNECTION = "connection"
        private const val ALERT = 1
        private const val ONGOING = 2
        private const val PAUSED = 3
        /** One for each session, told apart by its id as the tag. */
        private const val FINISHED = 4
        private const val DONE = "done"
        private const val DISMISSED = "dismissed"
        private const val SEEN = "seen"
        const val SESSION = "session"
        /** Long enough for a prompt that was just sent to reach Claude, and for the next queued one to start. */
        private const val LINGER = 20_000L
        private const val GIVE_UP = 2 * 60 * 60_000L

        fun allowed(context: Context) = context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

        /** [seen] requests were already on screen, so they get a notification without a sound. */
        fun start(context: Context, seen: List<String>) {
            if (!allowed(context)) return
            // Not startForegroundService: that closes the app if the person comes back before the service is up.
            try { context.startService(Intent(context, Watch::class.java).putExtra(SEEN, seen.toTypedArray())) }
            catch (e: IllegalStateException) { Log.w(TAG, "Android didn't let the service start", e) }
        }

        /** The session is open now, so its notification has done its work. */
        fun forget(context: Context, session: String) = context.getSystemService(NotificationManager::class.java).cancel(session, FINISHED)

        /** Android 16 and later can show agents in the status bar. The person can switch that off for each app. */
        fun canShowLive(context: Context) = Build.VERSION.SDK_INT < 36 || context.getSystemService(NotificationManager::class.java).canPostPromotedNotifications()

        fun stop(context: Context) {
            context.stopService(Intent(context, Watch::class.java))
            context.getSystemService(NotificationManager::class.java).apply { cancel(ALERT); cancel(PAUSED) }
        }
    }

    private val notifications by lazy { getSystemService(NotificationManager::class.java) }
    private val awake by lazy { getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "promptaway:watch").apply { setReferenceCounted(false) } }
    private val scope: CoroutineScope = MainScope()
    private var job: Job? = null
    private var ending: Job? = null
    private val seen = mutableSetOf<String>()
    private var shown = emptySet<String>()
    private var reachable = true
    private var api: MacApi? = null
    /** Sessions that worked since the app was left. Finished ones stay in the list, so it reads as progress. */
    private val met = mutableSetOf<String>()
    private var live: Live? = null
    private var dismissed = false
    /** Whether the live notification is the one for a locked phone. */
    private var locked = false
    private val screen = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val now = intent.action != Intent.ACTION_USER_PRESENT
            if (now != locked) { locked = now; if (live != null) refresh() }
        }
    }
    private val storage by lazy { Storage(this) }
    private val telling = mutableSetOf<String>()

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Swiped away: the connection stays, so Claude can still ask, but it isn't shown again.
        if (intent?.action == DISMISSED) { dismissed = true; if (job == null) stopSelf(); return START_STICKY }
        notifications.createNotificationChannels(listOf(
            NotificationChannel(DONE, "Claude is done", NotificationManager.IMPORTANCE_DEFAULT).apply { description = "For sessions where you switched on the bell" },
            NotificationChannel(ANSWERS, "Claude needs you", NotificationManager.IMPORTANCE_HIGH).apply { description = "When an agent asks a question or needs your permission" },
            NotificationChannel(CONNECTION, "Agents at work", NotificationManager.IMPORTANCE_LOW).apply { description = "What your agents are doing while the app is closed"; setShowBadge(false) },
        ))
        try { startForeground(ONGOING, ongoing(), ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE) }
        catch (e: Exception) { Log.w(TAG, "Can't stay connected", e); stopSelf(); return START_NOT_STICKY }
        intent?.getStringArrayExtra(SEEN)?.let { seen += it }
        if (job == null) job = scope.launch { watch() }
        return START_STICKY
    }

    override fun onCreate() {
        super.onCreate()
        locked = getSystemService(KeyguardManager::class.java).isKeyguardLocked
        registerReceiver(screen, IntentFilter(Intent.ACTION_SCREEN_OFF).apply { addAction(Intent.ACTION_USER_PRESENT) })
    }

    override fun onDestroy() {
        unregisterReceiver(screen)
        scope.cancel()
        if (awake.isHeld) awake.release()
        super.onDestroy()
    }

    private suspend fun watch() {
        val pairing = storage.pairing ?: return stopSelf()
        val api = MacApi(pairing.host, pairing.port, pairing.token)
        this.api = api
        val nudge = Channel<Unit>(Channel.CONFLATED)
        val networks = getSystemService(ConnectivityManager::class.java)
        val watcher = object : ConnectivityManager.NetworkCallback() { override fun onAvailable(network: Network) { nudge.trySend(Unit) } }
        networks.registerDefaultNetworkCallback(watcher)
        var lost = SystemClock.elapsedRealtime()
        var attempt = 0
        try {
            while (true) {
                nudge.tryReceive()
                try {
                    // Held briefly after each message, so the phone doesn't fall asleep before the notification is out.
                    api.events(null, quiet = true) { awake.acquire(5_000) }.collect { event ->
                        attempt = 0; lost = SystemClock.elapsedRealtime()
                        reach(true)
                        if (event is Event.State) update(event.state)
                    }
                } catch (e: RefusedException) {
                    if (e.status == 401) { notifications.cancel(ALERT); return stopSelf() }
                } catch (_: IOException) { }
                ending?.cancel(); ending = null
                if (SystemClock.elapsedRealtime() - lost > GIVE_UP) { pause(); return stopSelf() }
                if (attempt > 3) reach(false)
                // Rarer and rarer while the Mac is away, or at once when the network changes. It sets no alarms, so a sleeping phone stays asleep.
                withTimeoutOrNull(minOf(300_000L, 1_000L shl minOf(attempt++, 9))) { nudge.receive() }
            }
        } finally { networks.unregisterNetworkCallback(watcher) }
    }

    private fun update(mac: MacState) {
        alert(mac.approvals)
        val mine = mac.sessions.filter { it.mode == PromptMode.Direct }
        met += mine.filter { it.isRunning || it.status == Status.NeedsYou }.map { it.id }
        val now = Live.of(mine.filter { it.id in met })
        if (now != live) { live = now; if (reachable) refresh() }
        tell(mine)
        if (mac.isBusy) { ending?.cancel(); ending = null }
        else if (ending == null) ending = scope.launch { delay(LINGER); stopSelf() }
    }

    /** Says that a session with its bell on is done. The times are the Mac's, so an ending during a lost connection still counts. */
    private fun tell(sessions: List<Session>) {
        val wanted = storage.tell
        for (session in sessions) {
            val known = wanted[session.id] ?: continue
            if (session.isRunning) notifications.cancel(session.id, FINISHED)
            val end = session.finishedAt ?: continue
            if (end <= known || !telling.add(session.id)) continue
            awake.acquire(10_000)
            scope.launch {
                val worth = session.outcome == "done" || session.outcome == "failed"
                val recap = if (worth) withTimeoutOrNull(8_000) { (api?.recap(session.id) as? Reply.Ok)?.json?.optJSONObject("recap")?.let(Wire::recap) } else null
                storage.tell(session.id, end)
                telling -= session.id
                if (!worth) return@launch
                storage.unread += session.id
                val failed = session.outcome == "failed"
                fun build(title: String, text: String?) = Notification.Builder(this@Watch, DONE).setSmallIcon(R.drawable.notify).setColor(getColor(R.color.icon_back))
                    .setContentTitle(title).setContentText(text).setStyle(Notification.BigTextStyle().bigText(text)).setContentIntent(open(session.id)).setAutoCancel(true)
                notifications.notify(session.id, FINISHED, build(session.title, recap?.line ?: if (failed) "Stopped with an error" else "Done")
                    .setVisibility(Notification.VISIBILITY_PRIVATE).setPublicVersion(build(if (failed) "An agent stopped with an error" else "An agent is done", null).build()).build())
            }
        }
    }

    /** One notification for everything waiting. It makes a sound only for a request the person hasn't been told about. */
    private fun alert(approvals: List<Approval>) {
        val ids = approvals.map { it.id }.toSet()
        if (ids == shown) return
        val fresh = !seen.containsAll(ids)
        val alert = Alert.of(approvals)
        val swipedAway = shown.isNotEmpty() && notifications.activeNotifications.none { it.id == ALERT }
        shown = ids; seen += ids
        if (alert == null) return notifications.cancel(ALERT)
        if (swipedAway && !fresh) return
        fun build(title: String, text: String?) = Notification.Builder(this, ANSWERS).setSmallIcon(R.drawable.notify).setColor(getColor(R.color.icon_back))
            .setContentTitle(title).setContentText(text).setContentIntent(open(alert.session)).setAutoCancel(true).setCategory(Notification.CATEGORY_MESSAGE)
        // Android offers no quieter update on the same channel, so an update without news keeps still through setOnlyAlertOnce.
        if (fresh) notifications.cancel(ALERT)
        notifications.notify(ALERT, build(alert.title, alert.text).setVisibility(Notification.VISIBILITY_PRIVATE).setPublicVersion(build(alert.hidden, null).build())
            .setNumber(approvals.size).setOnlyAlertOnce(!fresh).apply { if (!fresh) setGroup("still waiting").setGroupAlertBehavior(Notification.GROUP_ALERT_SUMMARY) }.build())
    }

    private fun reach(now: Boolean) { if (now != reachable) { reachable = now; refresh() } }
    private fun refresh() { if (!dismissed) notifications.notify(ONGOING, ongoing()) }

    private fun ongoing(): Notification = live?.takeIf { reachable }?.let(::show) ?: Notification.Builder(this, CONNECTION).setSmallIcon(R.drawable.notify).setColor(getColor(R.color.icon_back))
        .setContentTitle(if (reachable) "Connected while Claude works" else "Can’t reach your Mac")
        .setContentText(if (reachable) "You’ll be told if it needs you" else "Trying again now and then")
        .setContentIntent(open(null)).setDeleteIntent(dismiss()).setOngoing(true).setShowWhen(false).build()

    private fun show(live: Live): Notification = live.notification(this, CONNECTION, open(live.session), dismiss(), locked)

    private fun dismiss(): PendingIntent = PendingIntent.getService(this, 0, Intent(this, Watch::class.java).setAction(DISMISSED), PendingIntent.FLAG_IMMUTABLE)

    private fun pause() = notifications.notify(PAUSED, Notification.Builder(this, CONNECTION).setSmallIcon(R.drawable.notify).setColor(getColor(R.color.icon_back))
        .setContentTitle("Notifications are paused").setContentText("Your Mac couldn’t be reached for 2 hours. Open Promptaway to try again.").setContentIntent(open(null)).setAutoCancel(true).build())

    private fun open(session: String?): PendingIntent = PendingIntent.getActivity(this, session.hashCode(),
        Intent(this, MainActivity::class.java).setAction(Intent.ACTION_VIEW).putExtra(SESSION, session.orEmpty()), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
}
