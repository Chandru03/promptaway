package com.promptaway.android

import android.Manifest
import android.app.Application
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.os.Build
import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import java.io.IOException
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject

/** Everything the screens show. Survives folding, unfolding and resizing. */
class AppModel(app: Application) : AndroidViewModel(app) {
    companion object { const val NEW = "new" }

    private val storage = Storage(app)
    var pairing by mutableStateOf(storage.pairing); private set
    var mac by mutableStateOf<MacState?>(null); private set
    var online by mutableStateOf(false); private set
    var openId by mutableStateOf<String?>(null); private set
    var talk by mutableStateOf(Conversation()); private set
    var loading by mutableStateOf(false); private set
    /** The open session's model, effort and mode, and the agents working in it. */
    var setup by mutableStateOf<Setup?>(null); private set
    var agents by mutableStateOf<List<Agent>>(emptyList()); private set
    var unsent by mutableStateOf(storage.unsent); private set
    /** Sessions with their bell on, and those that finished without being looked at since. */
    var bells by mutableStateOf(storage.tell.keys); private set
    var unread by mutableStateOf(storage.unread); private set
    /** What the open session did in the run that just ended. */
    var recap by mutableStateOf<Recap?>(null)
    var link by mutableStateOf<PairLink?>(null)
    val messages = Channel<String>(Channel.CONFLATED)
    /** Half-written prompts, kept per session. */
    val typed = mutableStateMapOf<String, String>()
    /** The session list beside a conversation on a wide screen. Remembered between visits. */
    var listHidden by mutableStateOf(storage.listHidden)
        private set
    fun hideList(hide: Boolean) { listHidden = hide; storage.listHidden = hide }

    /** Raised once, when this phone first reaches its Mac, and again from the menu. */
    var askToNotify by mutableStateOf(false)
    var askedToNotify by mutableStateOf(storage.askedToNotify); private set
    fun didAskToNotify() { askToNotify = false; askedToNotify = true; storage.askedToNotify = true }

    private var api = pairing?.let { MacApi(it.host, it.port, it.token) }
    private val sending = Mutex()

    val session get() = mac?.sessions?.firstOrNull { it.id == openId }
    val needsNetworkPermission: Boolean
        get() = pairing?.let { missingPermission(it.host) } == true

    fun missingPermission(host: String) = Build.VERSION.SDK_INT >= 37 && PairLink.isLocalNetwork(host) &&
        getApplication<Application>().checkSelfPermission(Manifest.permission.ACCESS_LOCAL_NETWORK) != PackageManager.PERMISSION_GRANTED

    // Connection

    /** Runs only while the app is on screen. */
    suspend fun stayConnected() {
        val nudge = Channel<Unit>(Channel.CONFLATED)
        val networks = getApplication<Application>().getSystemService(ConnectivityManager::class.java)
        val watcher = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) { nudge.trySend(Unit) }
        }
        networks.registerDefaultNetworkCallback(watcher)
        try {
            snapshotFlow { pairing to openId }.collectLatest { (pairing, id) ->
                if (pairing == null) return@collectLatest
                var attempt = 0
                while (true) {
                    nudge.tryReceive()
                    try {
                        var first = true
                        api!!.events(id.takeIf { it != NEW }).collect { event ->
                            if (first) {
                                // Load after the stream opens, so nothing falls in between.
                                first = false; attempt = 0; online = true
                                if (id != null && id != NEW) viewModelScope.launch { load(id) }
                                flush()
                            }
                            receive(event)
                        }
                    } catch (e: RefusedException) {
                        if (e.status == 401) { forget("This phone was removed on your Mac. Pair it again to reconnect."); return@collectLatest }
                    } catch (_: IOException) { }
                    online = false
                    // Retry soon at first, then every 15 seconds, or at once when the network returns.
                    withTimeoutOrNull(minOf(15_000L, 600L shl minOf(attempt++, 5))) { nudge.receive() }
                }
            }
        } finally {
            online = false
            networks.unregisterNetworkCallback(watcher)
        }
    }

    private var lastAct = -60_000L
    /** Leaves a small connection behind if an agent is busy, or is about to be because of something just done here. */
    fun leave() {
        val mac = mac ?: return
        if (pairing != null && (mac.isBusy || SystemClock.elapsedRealtime() - lastAct < 15_000)) Watch.start(getApplication(), mac.approvals.map { it.id })
    }

    private suspend fun receive(event: Event) {
        when (event) {
            is Event.State -> {
                mac = event.state
                notice(event.state)
                if (!askedToNotify && !Watch.allowed(getApplication())) askToNotify = true
            }
            is Event.Items -> if (event.session == openId) update(event.session) { it.added(event.items) }
            is Event.Draft -> if (event.session == openId) update(event.session) { it.drafted(event.reset, event.text) }
            is Event.SetupChanged -> if (event.session == openId && event.setup != setup) setup = event.setup
            is Event.Agents -> if (event.session == openId && event.agents != agents) agents = event.agents
            Event.Ping -> Unit
        }
    }

    /** Switches the bell of a session. Something it finished before doesn't count. */
    fun ring(session: Session, on: Boolean) {
        if (on) storage.tell(session.id, session.finishedAt ?: 0.0) else storage.dontTell(session.id)
        bells = storage.tell.keys
        if (on && !Watch.allowed(getApplication())) askToNotify = true
        messages.trySend(if (on) "You’ll be told when this is done" else "You won’t be told when this is done")
    }

    /** Work that ended while the app is open, or while nothing was watching. */
    private fun notice(mac: MacState) {
        val wanted = storage.tell
        for (session in mac.sessions) {
            if (session.id == openId && session.isRunning) recap = null
            val end = session.finishedAt ?: continue
            if (end <= (wanted[session.id] ?: continue)) continue
            storage.tell(session.id, end)
            if (session.outcome != "done" && session.outcome != "failed") continue
            storage.unread += session.id
            if (session.id == openId) viewModelScope.launch { recall(session.id) }
            else messages.trySend("${session.title}: " + if (session.outcome == "failed") "stopped with an error" else "done")
        }
        unread = storage.unread
    }

    private suspend fun recall(id: String) {
        if (id !in storage.unread) return
        Watch.forget(getApplication(), id)
        val reply = api?.recap(id)
        if (id != openId || reply == null || reply == Reply.Offline) return
        // Refused means the Mac restarted, or the session is working again. Either way there's nothing to show.
        storage.unread -= id
        unread = storage.unread
        if (reply is Reply.Ok) recap = reply.json.optJSONObject("recap")?.let(Wire::recap)
    }

    private val updating = Mutex()
    private suspend fun update(id: String, change: (Conversation) -> Conversation) {
        updating.lock()
        try {
            val now = talk
            val next = withContext(Dispatchers.Default) { change(now) }
            if (id == openId) talk = next
        } finally { updating.unlock() }
    }

    private suspend fun load(id: String) {
        val reply = api?.get("/api/sessions/$id/messages") ?: return
        if (id != openId) return
        when (reply) {
            is Reply.Ok -> { val items = withContext(Dispatchers.Default) { Wire.items(reply.json.optJSONArray("items")) }; update(id) { it.loaded(items) } }
            is Reply.Refused -> messages.trySend(reply.message)
            Reply.Offline -> return
        }
        loading = false
        recall(id)
    }

    // The Mac's screen

    var screenOpen by mutableStateOf(false)
    /** Which of the Mac's windows its screen shows. */
    val windows = WindowPicker()
    /** Play the Mac's sound while its screen is open. Remembered. */
    var macSound: Boolean
        get() = storage.macSound
        set(on) { storage.macSound = on }

    // Unlocking the Mac

    val vault = Vault(app)
    var passwordSaved by mutableStateOf(vault.saved); private set

    /** The password is only ever sent through Tailscale, which encrypts it. */
    val canUnlock get() = pairing?.let { PairLink.isTailscale(it.host) || it.host == "127.0.0.1" } == true     // the second only in tests, through adb

    /** Returns a message to show, or null when it worked. */
    suspend fun savePassword(activity: android.app.Activity, password: String): String? {
        val result = vault.save(activity, password)
        passwordSaved = vault.saved
        return (result as? Vault.Outcome.Failed)?.message
    }

    fun forgetPassword() { vault.forget(); passwordSaved = false }

    /** Asks for the fingerprint, then has the Mac type its password at the lock screen. Returns a message, or null when it worked. */
    suspend fun unlockMac(activity: android.app.Activity): String? {
        if (!canUnlock) return "Your Mac’s password is only sent through Tailscale. Pair this phone over Tailscale to unlock from here."
        val password = when (val result = vault.open(activity, "Unlock your Mac")) {
            is Vault.Outcome.Done -> result.password
            Vault.Outcome.Cancelled -> return ""
            is Vault.Outcome.Failed -> { passwordSaved = vault.saved; return result.message }
        }
        return when (val reply = api?.post("/api/unlock", JSONObject().put("password", password))) {
            is Reply.Ok -> null
            is Reply.Refused -> reply.message
            else -> "Can’t reach your Mac right now."
        }
    }

    /** Asks for about the width of this screen, so text stays sharp. */
    fun screenLink(): ScreenLink? {
        val width = getApplication<Application>().resources.displayMetrics.run { maxOf(widthPixels, heightPixels) }.coerceIn(1280, 2560)
        return api?.screenLink(width)
    }

    // Navigation

    fun open(id: String?) {
        if (id == openId) return
        talk = Conversation()
        setup = null; agents = emptyList(); recap = null
        loading = id != null && id != NEW
        openId = id
    }

    // Model, effort, mode and agents

    /** Shows the choice at once, and takes it back if the Mac refuses. Returns what went wrong, or null. */
    suspend fun change(picks: Picks): String? {
        val id = openId ?: return null
        val before = setup ?: return null
        val api = api ?: return null
        val wanted = before.with(picks)
        setup = wanted
        val reply = api.post("/api/sessions/${safe(id)}/setup", picks.json())
        if (id != openId) return null
        return when (reply) {
            // A later choice may already be on its way. The Mac reports every change, so the last one wins.
            is Reply.Ok -> { if (setup == wanted) reply.json.optJSONObject("setup")?.let { setup = Wire.setup(it) }; null }
            is Reply.Refused -> { if (setup == wanted) setup = before; reply.message }
            Reply.Offline -> { if (setup == wanted) setup = before; "Can’t reach your Mac right now." }
        }
    }

    /** What a new session in this folder would start with. */
    suspend fun setupFor(folder: String): Setup? {
        val reply = api?.get("/api/setup?folder=${safe(folder)}") as? Reply.Ok ?: return null
        return reply.json.optJSONObject("setup")?.let { Wire.setup(it) }
    }

    /** Plan usage, from the session's own login, or the Mac's without one. Nothing is kept on the phone. */
    suspend fun usage(session: String?, details: Boolean): Result<Usage> {
        val path = "/api/usage?details=${if (details) 1 else 0}" + (session?.let { "&session=${safe(it)}" } ?: "")
        return when (val reply = api?.get(path, timeout = 45_000)) {
            is Reply.Ok -> Result.success(Wire.usage(reply.json.optJSONObject("usage") ?: JSONObject()))
            is Reply.Refused -> Result.failure(Exception(reply.message))
            else -> Result.failure(Exception("Can’t reach your Mac right now."))
        }
    }

    /** Names an agent at the start of the half-written prompt. */
    fun ask(agent: String) {
        val id = openId ?: return
        val half = typed[id].orEmpty().replace(Regex("^@agent-\\S+\\s*"), "")
        typed[id] = "@agent-$agent $half"
    }

    private fun safe(part: String) = java.net.URLEncoder.encode(part, "UTF-8").replace("+", "%20")

    // Prompts

    fun send(session: String?, folder: String?, text: String, picks: Picks? = null) {
        save(unsent + Unsent(UUID.randomUUID().toString(), session, folder, text.trim(), picks = picks))
        if (session == null) open(NEW)
        flush()
    }

    fun retry(id: String) { save(unsent.map { if (it.id == id) it.copy(failed = null) else it }); flush() }
    fun discard(id: String) = save(unsent.filter { it.id != id })
    private fun save(list: List<Unsent>) { unsent = list; storage.unsent = list }

    private fun flush() {
        if (unsent.any { it.failed == null }) lastAct = SystemClock.elapsedRealtime()
        viewModelScope.launch {
            if (!sending.tryLock()) return@launch
            try {
                while (true) {
                    val next = unsent.firstOrNull { it.failed == null } ?: break
                    val body = JSONObject().put("id", next.id).put("text", next.text)
                    next.picks?.json()?.let { picks -> picks.keys().forEach { body.put(it, picks.get(it)) } }
                    val reply = if (next.session != null) api?.post("/api/sessions/${next.session}/prompt", body)
                                else api?.post("/api/sessions", body.put("folder", next.folder))
                    when (reply) {
                        is Reply.Ok -> {
                            val target = reply.json.getString("session")
                            save(unsent.filter { it.id != next.id })
                            if (target != next.session && openId == (next.session ?: NEW)) {
                                typed.remove(openId!!)?.let { typed[target] = it }
                                open(target)
                            }
                        }
                        is Reply.Refused -> save(unsent.map { if (it.id == next.id) it.copy(failed = reply.message) else it })
                        Reply.Offline, null -> break
                    }
                }
            } finally { sending.unlock() }
        }
    }

    /** Closes a session where it's open on the Mac and carries on with the same conversation here. */
    fun move(id: String, now: Boolean, done: () -> Unit) = act(done) { it.post("/api/sessions/$id/move", JSONObject().put("now", now)) }
    fun sendNow(id: String, prompt: String) = act { it.post("/api/sessions/$id/queue/$prompt/now", JSONObject()) }
    fun unqueue(id: String, prompt: String) = act { it.post("/api/sessions/$id/queue/$prompt/remove", JSONObject()) }
    fun background(id: String) = act { it.post("/api/sessions/$id/background", JSONObject()) }
    fun stop(id: String) = act { it.post("/api/sessions/$id/stop", JSONObject()) }

    /** Returns through [done] so the buttons can be used again if it failed. */
    fun answer(approval: Approval, allow: Boolean, answers: Map<String, String>? = null, done: () -> Unit = {}) = act(done) {
        it.post("/api/approvals/${approval.id}", JSONObject().put("allow", allow).apply { if (answers != null) put("answers", JSONObject(answers)) })
    }

    private fun act(done: () -> Unit = {}, call: suspend (MacApi) -> Reply) {
        lastAct = SystemClock.elapsedRealtime()
        viewModelScope.launch {
            when (val reply = api?.let { call(it) }) {
                is Reply.Refused -> { messages.trySend(reply.message); done() }
                Reply.Offline, null -> { messages.trySend("Can’t reach your Mac right now."); done() }
                is Reply.Ok -> Unit
            }
        }
    }

    // Pairing

    suspend fun pair(link: PairLink, name: String): String? =
        when (val reply = MacApi(link.host, link.port, null).post("/api/pair", JSONObject().put("code", link.code).put("name", name).put("wantsToken", true))) {
            is Reply.Ok -> {
                val new = Pairing(link.host, link.port, reply.json.getString("token"))
                storage.pairing = new
                api = MacApi(new.host, new.port, new.token)
                this.link = null
                pairing = new
                null
            }
            is Reply.Refused -> reply.message
            Reply.Offline -> if (PairLink.isTailscale(link.host)) "Can’t reach your Mac. Check that Tailscale is on, and signed in to the same account, on both this phone and the Mac."
                             else "Can’t reach your Mac. Check that this phone is on the same Wi-Fi, then try again."
        }

    fun forget(message: String? = null) {
        storage.pairing = null      // also clears unsent prompts
        forgetPassword()
        api = null; mac = null; online = false; unsent = emptyList(); typed.clear()
        open(null)
        pairing = null
        bells = emptySet(); unread = emptySet()
        askToNotify = false; askedToNotify = false
        message?.let { messages.trySend(it) }
    }
}
