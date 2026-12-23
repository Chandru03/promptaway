package com.promptaway.android

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.Network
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

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        notifications.createNotificationChannels(listOf(
            NotificationChannel(ANSWERS, "Claude needs you", NotificationManager.IMPORTANCE_HIGH).apply { description = "When an agent asks a question or needs your permission" },
            NotificationChannel(CONNECTION, "Staying connected", NotificationManager.IMPORTANCE_LOW).apply { description = "While an agent works and the app is closed"; setShowBadge(false) },
        ))
        try { startForeground(ONGOING, ongoing(), ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE) }
        catch (e: Exception) { Log.w(TAG, "Can't stay connected", e); stopSelf(); return START_NOT_STICKY }
        intent?.getStringArrayExtra(SEEN)?.let { seen += it }
        if (job == null) job = scope.launch { watch() }
        return START_STICKY
    }

    override fun onDestroy() {
        scope.cancel()
        if (awake.isHeld) awake.release()
        super.onDestroy()
    }

    private suspend fun watch() {
        val pairing = Storage(this).pairing ?: return stopSelf()
        val api = MacApi(pairing.host, pairing.port, pairing.token)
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
        if (mac.isBusy) { ending?.cancel(); ending = null }
        else if (ending == null) ending = scope.launch { delay(LINGER); stopSelf() }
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

    private fun reach(now: Boolean) { if (now != reachable) { reachable = now; notifications.notify(ONGOING, ongoing()) } }

    private fun ongoing(): Notification = Notification.Builder(this, CONNECTION).setSmallIcon(R.drawable.notify).setColor(getColor(R.color.icon_back))
        .setContentTitle(if (reachable) "Connected while Claude works" else "Can’t reach your Mac")
        .setContentText(if (reachable) "You’ll be told if it needs you" else "Trying again now and then")
        .setContentIntent(open(null)).setOngoing(true).setShowWhen(false).build()

    private fun pause() = notifications.notify(PAUSED, Notification.Builder(this, CONNECTION).setSmallIcon(R.drawable.notify).setColor(getColor(R.color.icon_back))
        .setContentTitle("Notifications are paused").setContentText("Your Mac couldn’t be reached for 2 hours. Open Promptaway to try again.").setContentIntent(open(null)).setAutoCancel(true).build())

    private fun open(session: String?): PendingIntent = PendingIntent.getActivity(this, if (session == null) 0 else 1,
        Intent(this, MainActivity::class.java).setAction(Intent.ACTION_VIEW).putExtra(SESSION, session.orEmpty()), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
}
