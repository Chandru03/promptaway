package com.promptaway.android

import androidx.compose.runtime.Immutable
import org.json.JSONArray
import org.json.JSONObject

enum class Status(val wire: String) { NeedsYou("needsYou"), WaitingAtMac("waitingAtMac"), Working("working"), Idle("idle") }
enum class PromptMode(val wire: String) { Direct("direct"), Copy("copy"), Blocked("blocked") }

@Immutable data class Queued(val id: String, val text: String, val held: String?)
/** For a session this phone can't prompt yet: it can move here at once, after its turn, or is about to. */
enum class Move(val wire: String) { Ready("ready"), Busy("busy"), Pending("pending") }

@Immutable data class Session(
    val id: String, val title: String, val project: String, val path: String, val status: Status,
    val mode: PromptMode, val fromPhone: Boolean, val updatedAt: Double, val error: String?,
    /** Not running on the Mac. A prompt opens the same conversation again. */
    val closed: Boolean = false,
    /** The Mac's explanation of why this very session can't be prompted. */
    val note: String? = null,
    val move: Move? = null,
    /** Prompts waiting on the Mac for Claude to finish. */
    val queue: List<Queued> = emptyList(),
    val canBackground: Boolean = false,
)
@Immutable data class Choice(val label: String, val description: String?)
@Immutable data class Question(val text: String, val choices: List<Choice>, val many: Boolean)
@Immutable data class Approval(
    val id: String, val sessionId: String, val sessionTitle: String, val project: String,
    val tool: String, val detail: String, val questions: List<Question>?,
)
@Immutable data class Readiness(val awake: Boolean = false, val power: Boolean = false, val restart: Boolean = false, val reachable: Boolean = false)
@Immutable data class MacState(
    val macName: String = "Your Mac", val readiness: Readiness = Readiness(),
    val sessions: List<Session> = emptyList(), val approvals: List<Approval> = emptyList(),
    val editorConnected: Boolean = false,
    /** The Mac's screen is locked. */
    val locked: Boolean = false,
) {
    /** An agent is working, waiting for this phone, or about to start on a prompt that waits. */
    val isBusy get() = approvals.isNotEmpty() || sessions.any { s ->
        s.mode == PromptMode.Direct && (s.status == Status.Working || s.status == Status.NeedsYou || s.move == Move.Pending || s.queue.any { it.held == null })
    }
}
@Immutable data class Item(val id: String, val kind: String, val text: String, val tool: String?, val toolId: String?, val failed: Boolean)

sealed interface Event {
    data class State(val state: MacState) : Event
    data class Items(val session: String, val items: List<Item>) : Event
    data class Draft(val session: String, val reset: Boolean, val text: String) : Event
    data object Ping : Event
}

/** Reads the Mac's JSON. The format is described in docs/API.md. Ids are made unique, because a list with the same key twice closes the app. */
object Wire {
    private fun JSONObject.text(key: String): String? = if (isNull(key)) null else optString(key)
    private fun <T> JSONArray?.map(read: (JSONObject) -> T): List<T> =
        if (this == null) emptyList() else List(length()) { read(getJSONObject(it)) }

    fun state(json: JSONObject): MacState {
        val ready = json.optJSONObject("readiness") ?: JSONObject()
        return MacState(
            macName = json.optString("macName", "Your Mac"),
            readiness = Readiness(ready.optBoolean("awake"), ready.optBoolean("power"), ready.optBoolean("restart"), ready.optBoolean("reachable")),
            editorConnected = json.optBoolean("editorConnected"),
            locked = json.optBoolean("locked"),
            sessions = json.optJSONArray("sessions").map { s ->
                Session(
                    id = s.getString("id"), title = s.optString("title"), project = s.optString("project"), path = s.optString("path"),
                    status = Status.entries.firstOrNull { it.wire == s.optString("status") } ?: Status.Idle,
                    // An unknown mode from a newer Mac app must never allow a prompt we don't understand.
                    mode = PromptMode.entries.firstOrNull { it.wire == s.optString("promptMode") } ?: PromptMode.Blocked,
                    fromPhone = s.optBoolean("startedFromPhone"), updatedAt = s.optDouble("updatedAt", 0.0), error = s.text("error"),
                    closed = s.optBoolean("closed"), note = s.text("note"),
                    move = Move.entries.firstOrNull { it.wire == s.optString("move") },
                    queue = s.optJSONArray("queue").map { Queued(it.getString("id"), it.optString("text"), it.text("held")) }.distinctBy { it.id },
                    canBackground = s.optBoolean("canBackground"),
                )
            }.distinctBy { it.id },
            approvals = json.optJSONArray("approvals").map { a ->
                Approval(
                    id = a.getString("id"), sessionId = a.getString("sessionId"), sessionTitle = a.optString("sessionTitle"),
                    project = a.optString("project"), tool = a.optString("tool"), detail = a.optString("detail"),
                    questions = a.optJSONArray("questions")?.map { q ->
                        Question(q.optString("question"), q.optJSONArray("options").map { Choice(it.optString("label"), it.text("description")) }, q.optBoolean("multiSelect"))
                    },
                )
            }.distinctBy { it.id },
        )
    }

    fun items(array: JSONArray?): List<Item> = array.map {
        Item(it.getString("id"), it.optString("kind"), it.optString("text"), it.text("tool"), it.text("toolId"), it.optBoolean("failed"))
    }.distinctBy { it.id }

    fun event(text: String): Event? {
        val json = JSONObject(text)
        return when (json.optString("type")) {
            "state" -> Event.State(state(json.getJSONObject("state")))
            "items" -> Event.Items(json.optString("session"), items(json.optJSONArray("items")))
            "draft" -> Event.Draft(json.optString("session"), json.optBoolean("reset"), json.optString("text"))
            "ping" -> Event.Ping
            else -> null
        }
    }
}
