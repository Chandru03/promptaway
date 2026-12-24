package com.promptaway.android

import androidx.compose.runtime.Immutable
import kotlin.math.roundToInt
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
    /** Agents working in it right now. */
    val agents: Int = 0,
    /** Set while anything is left to do, also between a turn and the next waiting prompt. */
    val workingSince: Double? = null,
    /** When all of that was over, and how: done, failed or stopped. */
    val finishedAt: Double? = null,
    val outcome: String? = null,
) {
    val isRunning get() = workingSince != null || status == Status.Working
}

/** What a finished run did. The Mac reads it from the conversation. */
@Immutable data class Recap(
    val seconds: Double, val outcome: String?, val files: List<String> = emptyList(), val agents: Int = 0,
    val tests: Tests? = null, val question: String? = null,
) {
    @Immutable data class Tests(val command: String, val result: String, val editsAfter: Boolean)

    val title get() = (if (outcome == "failed") "Stopped with an error after " else "Done in ") + duration(seconds)
    val changed get() = when (files.size) { 0 -> null; 1 -> "1 file changed"; else -> "${files.size} files changed" }
    val tested get() = when (tests?.result) { null -> null; "passed" -> "tests passed"; "failed" -> "tests failed"; else -> "tests ran, result unclear" }
    /** Only counts, never names or commands, so it can be in a notification. */
    val line get() = title + listOfNotNull(changed, tested?.plus(if (tests?.editsAfter == true) " before its last edits" else ""), "it has a question for you".takeIf { question != null })
        .joinToString(", ").replaceFirstChar { it.uppercase() }.let { if (it.isEmpty()) "" else ". $it" }

    companion object {
        fun duration(seconds: Double): String {
            val minutes = (seconds / 60).roundToInt()
            return when { seconds < 60 -> "${seconds.roundToInt().coerceAtLeast(1)} s"; minutes < 60 -> "$minutes min"; minutes % 60 == 0 -> "${minutes / 60} h"; else -> "${minutes / 60} h ${minutes % 60} min" }
        }
    }
}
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
    /** Percent, or null when the Mac has no battery or an older app. */
    val battery: Int? = null,
    val lidClosed: Boolean = false,
) {
    /** One line about the Mac while it's connected. */
    val condition: String get() {
        if (!readiness.power) {
            val charge = battery?.let { "$it%" }
            if (lidClosed && battery != null && battery <= 20) return "Lid closed. Battery $charge, sleeps soon"
            if (lidClosed) return if (charge != null) "Lid closed. Battery $charge" else "Lid closed, on battery"
            val text = if (charge != null) "On battery, $charge" else "Running on battery"
            return if (readiness.awake) text else "$text. May go to sleep"
        }
        if (!readiness.awake) return "May go to sleep"
        return if (lidClosed) "Lid closed, still awake" else "Awake and connected"
    }

    /** An agent is working, waiting for this phone, or about to start on a prompt that waits. */
    val isBusy get() = approvals.isNotEmpty() || sessions.any { s ->
        s.mode == PromptMode.Direct && (s.status == Status.Working || s.status == Status.NeedsYou || s.move == Move.Pending || s.queue.any { it.held == null })
    }
}
@Immutable data class Item(val id: String, val kind: String, val text: String, val tool: String? = null, val toolId: String? = null, val failed: Boolean = false, val time: String? = null)

/** What a session can be set to, and what it's set to now. The Mac sends the wording too. */
@Immutable data class Setup(
    val models: List<Model> = emptyList(), val efforts: List<Option> = emptyList(), val modes: List<Option> = emptyList(), val agents: List<Option> = emptyList(),
    val model: String? = null, val effort: String? = null, val mode: String? = null,
    /** Why nothing can be changed. */
    val note: String? = null,
    val commands: List<Command> = emptyList(),
) {
    @Immutable data class Model(val id: String, val name: String, val detail: String, val efforts: List<String>, val auto: Boolean, val older: Boolean)
    @Immutable data class Option(val id: String, val name: String, val detail: String)
    /** A skill or command, used by starting a prompt with `/` and its name. */
    @Immutable data class Command(val name: String, val detail: String = "", val hint: String = "", val aliases: List<String> = emptyList())

    /** Skills that fit the word being typed, such as "/ra", best first. */
    fun matches(text: String): List<Command> {
        val word = slash(text) ?: return emptyList()
        val wanted = word.drop(1).lowercase()
        if (wanted.isEmpty()) return commands
        fun rank(command: Command): Int? {
            val names = (listOf(command.name) + command.aliases).map { it.lowercase() }
            if (names.any { it.startsWith(wanted) }) return 0
            // The start of a word inside the name, as in "pr" for "raise-pr".
            if (names.any { name -> name.split('-', ':', '_').any { it.startsWith(wanted) } }) return 1
            return if (names.any { it.contains(wanted) }) 2 else null
        }
        return commands.withIndex().mapNotNull { (index, command) -> rank(command)?.let { Triple(it, index, command) } }
            .sortedWith(compareBy({ it.first }, { it.second })).map { it.third }
    }

    val current get() = models.firstOrNull { it.id == model }
    /** Only what the chosen model can do. */
    val usableEfforts get() = efforts.filter { current?.efforts?.contains(it.id) ?: false }
    val usableModes get() = modes.filter { it.id != "auto" || current?.auto != false }
    val modelName get() = current?.name ?: model ?: "Model"
    val effortName get() = effort?.let { id -> efforts.firstOrNull { it.id == id }?.name }
    val modeName get() = modes.firstOrNull { it.id == mode }?.name ?: "Mode"

    /** How it will look once the Mac agrees. */
    fun with(picks: Picks): Setup {
        var next = copy(model = picks.model ?: model, effort = picks.effort ?: effort, mode = picks.mode ?: mode)
        val levels = next.usableEfforts.map { it.id }
        if (next.effort !in levels) next = next.copy(effort = if ("high" in levels) "high" else levels.lastOrNull())
        if (next.usableModes.none { it.id == next.mode }) next = next.copy(mode = "default")
        return next
    }

    companion object {
        /** The last word, if it's a skill's name being typed. */
        fun slash(text: String): String? {
            val word = text.substring(text.indexOfLast { it.isWhitespace() } + 1)
            return word.takeIf { it.startsWith("/") }
        }
        /** Puts something else in place of that word. */
        fun replace(slashIn: String, with: String) = slashIn.dropLast(slash(slashIn)?.length ?: 0) + with
        /** `/usage` and its other names open a window instead of being sent. */
        fun isUsage(text: String) = text.trim().lowercase() in setOf("/usage", "/cost", "/stats")
    }
}

/** What the person chose. Null means leave it as it is. */
@Immutable data class Picks(val model: String? = null, val effort: String? = null, val mode: String? = null) {
    fun json(): JSONObject = JSONObject().apply { model?.let { put("model", it) }; effort?.let { put("effort", it) }; mode?.let { put("mode", it) } }
    fun adding(more: Picks) = Picks(more.model ?: model, more.effort ?: effort, more.mode ?: mode)
    val isEmpty get() = this == Picks()
}

/** An agent Claude started inside a session. */
@Immutable data class Agent(val id: String, val name: String, val task: String, val doing: String?, val steps: Int, val state: State, val startedAt: Double) {
    enum class State { Working, Done, Failed, Stopped }
}

/** How much of the person's plan is used. The Mac writes the names. */
@Immutable data class Usage(val account: List<Fact> = emptyList(), val limits: List<Limit> = emptyList(), val note: String? = null, val day: Period? = null, val week: Period? = null) {
    @Immutable data class Fact(val name: String, val value: String)
    @Immutable data class Limit(val name: String, val percent: Double, val resetsAt: Double?, val high: Boolean)
    @Immutable data class Share(val name: String, val detail: String, val percent: Double)
    @Immutable data class Part(val name: String, val items: List<Share>)
    @Immutable data class Period(val tips: List<Share>, val groups: List<Part>)
}

sealed interface Event {
    data class State(val state: MacState) : Event
    data class Items(val session: String, val items: List<Item>) : Event
    data class Draft(val session: String, val reset: Boolean, val text: String) : Event
    data class SetupChanged(val session: String, val setup: Setup) : Event
    data class Agents(val session: String, val agents: List<Agent>) : Event
    data object Ping : Event
}

/** Reads the Mac's JSON. The format is described in docs/API.md. Ids are made unique, because a list with the same key twice closes the app. */
object Wire {
    private fun JSONObject.text(key: String): String? = if (isNull(key)) null else optString(key)
    private fun JSONObject.time(key: String): Double? = optDouble(key).takeIf { !it.isNaN() }
    private fun <T> JSONArray?.map(read: (JSONObject) -> T): List<T> =
        if (this == null) emptyList() else List(length()) { read(getJSONObject(it)) }

    fun state(json: JSONObject): MacState {
        val ready = json.optJSONObject("readiness") ?: JSONObject()
        return MacState(
            macName = json.optString("macName", "Your Mac"),
            readiness = Readiness(ready.optBoolean("awake"), ready.optBoolean("power"), ready.optBoolean("restart"), ready.optBoolean("reachable")),
            editorConnected = json.optBoolean("editorConnected"),
            locked = json.optBoolean("locked"),
            battery = if (json.has("battery") && !json.isNull("battery")) json.optInt("battery") else null,
            lidClosed = json.optBoolean("lidClosed"),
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
                    agents = s.optInt("agents"),
                    workingSince = s.time("workingSince"), finishedAt = s.time("finishedAt"), outcome = s.text("outcome").takeIf { s.has("outcome") },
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
        Item(it.getString("id"), it.optString("kind"), it.optString("text"), it.text("tool"), it.text("toolId"), it.optBoolean("failed"), it.text("time"))
    }.distinctBy { it.id }

    private fun JSONArray?.strings(): List<String> = if (this == null) emptyList() else List(length()) { optString(it) }
    /** Objects without the field [key] are left out, so one bad entry never breaks the rest. */
    private fun <T> JSONArray?.mapHaving(key: String, read: (JSONObject) -> T): List<T> =
        if (this == null) emptyList() else List(length()) { optJSONObject(it) }.filter { it != null && it.has(key) && !it.isNull(key) }.map { read(it!!) }

    fun setup(json: JSONObject): Setup {
        fun options(key: String) = json.optJSONArray(key).mapHaving("id") { Setup.Option(it.getString("id"), it.optString("name", it.getString("id")), it.optString("detail")) }
        return Setup(
            models = json.optJSONArray("models").mapHaving("id") {
                Setup.Model(it.getString("id"), it.optString("name", it.getString("id")), it.optString("detail"), it.optJSONArray("efforts").strings(), it.optBoolean("auto"), it.optBoolean("older"))
            },
            efforts = options("efforts"), modes = options("modes"), agents = options("agents"),
            model = json.text("model").takeIf { json.has("model") }, effort = json.text("effort").takeIf { json.has("effort") }, mode = json.text("mode").takeIf { json.has("mode") },
            note = json.text("note").takeIf { json.has("note") },
            commands = json.optJSONArray("commands").mapHaving("name") {
                Setup.Command(it.getString("name"), it.optString("detail"), it.optString("hint"), it.optJSONArray("aliases").strings())
            }.distinctBy { it.name },
        )
    }

    fun recap(json: JSONObject) = Recap(
        seconds = json.optDouble("seconds", 0.0), outcome = json.text("outcome").takeIf { json.has("outcome") },
        files = json.optJSONArray("files").strings(), agents = json.optInt("agents"),
        tests = json.optJSONObject("tests")?.let { Recap.Tests(it.optString("command"), it.optString("result"), it.optBoolean("editsAfter")) },
        question = json.text("question").takeIf { json.has("question") },
    )

    fun usage(json: JSONObject): Usage {
        fun shares(array: JSONArray?) = array.map { Usage.Share(it.optString("name"), it.optString("detail"), it.optDouble("percent", 0.0)) }
        fun period(key: String) = json.optJSONObject(key)?.let { p ->
            Usage.Period(shares(p.optJSONArray("tips")), p.optJSONArray("groups").map { Usage.Part(it.optString("name"), shares(it.optJSONArray("items"))) })
        }
        return Usage(
            account = json.optJSONArray("account").map { Usage.Fact(it.optString("name"), it.optString("value")) },
            limits = json.optJSONArray("limits").map {
                Usage.Limit(it.optString("name"), it.optDouble("percent", 0.0), if (it.has("resetsAt") && !it.isNull("resetsAt")) it.optDouble("resetsAt") else null,
                    it.optString("level") in setOf("high", "full"))
            },
            note = json.text("note").takeIf { json.has("note") }, day = period("day"), week = period("week"),
        )
    }

    fun agents(array: JSONArray?): List<Agent> = array.mapHaving("id") {
        Agent(it.getString("id"), it.optString("name", "Agent"), it.optString("task"), it.text("doing").takeIf { _ -> it.has("doing") }, it.optInt("steps"),
            Agent.State.entries.firstOrNull { s -> s.name.lowercase() == it.optString("state") } ?: Agent.State.Done, it.optDouble("startedAt", 0.0))
    }.distinctBy { it.id }

    fun event(text: String): Event? {
        val json = JSONObject(text)
        return when (json.optString("type")) {
            "state" -> Event.State(state(json.getJSONObject("state")))
            "items" -> Event.Items(json.optString("session"), items(json.optJSONArray("items")))
            "draft" -> Event.Draft(json.optString("session"), json.optBoolean("reset"), json.optString("text"))
            "setup" -> json.optJSONObject("setup")?.let { Event.SetupChanged(json.optString("session"), setup(it)) }
            "agents" -> Event.Agents(json.optString("session"), agents(json.optJSONArray("agents")))
            "ping" -> Event.Ping
            else -> null
        }
    }
}
