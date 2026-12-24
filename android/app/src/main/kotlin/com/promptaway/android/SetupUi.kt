package com.promptaway.android

import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.SubcomposeLayout
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import java.text.DateFormat
import java.util.Calendar
import java.util.Date
import kotlinx.coroutines.launch

private enum class Choices { Mode, Model, Agents }

/**
 * The current mode, model and agents, beside the prompt. Each opens its own choices.
 * [agents] is null for a new session, which has none yet.
 */
@Composable
fun SetupChips(setup: Setup?, agents: List<Agent>?, modifier: Modifier = Modifier, onAgent: (String) -> Unit = {}, change: suspend (Picks) -> String?) {
    var open by remember { mutableStateOf<Choices?>(null) }
    // Full names if they fit, otherwise short ones that scroll, as the iPhone app does.
    SubcomposeLayout(modifier) { constraints ->
        val loose = Constraints(maxHeight = constraints.maxHeight)
        val full = subcompose("full") { ChipRow(setup, agents, short = false) { open = it } }.map { it.measure(loose) }
        val fits = (full.maxOfOrNull { it.width } ?: 0) <= constraints.maxWidth
        val shown = if (fits) full else subcompose("short") {
            Row(Modifier.horizontalScroll(rememberScrollState())) { ChipRow(setup, agents, short = true) { open = it } }
        }.map { it.measure(constraints.copy(minWidth = 0)) }
        // At least the room it was given, so the chips start at the left instead of being centred in it.
        val width = (shown.maxOfOrNull { it.width } ?: 0).coerceIn(constraints.minWidth, constraints.maxWidth)
        val height = shown.maxOfOrNull { it.height } ?: 0
        layout(width, height) { shown.forEach { it.place(0, 0) } }
    }
    val which = open
    if (which != null && setup != null) SetupSheet({ open = null }) {
        val note = setup.note
        if (note != null && which != Choices.Agents) {
            Text("Settings", style = MaterialTheme.typography.headlineSmall)
            Text(note, color = palette.soft)
        } else when (which) {
            Choices.Mode -> Modes(setup, change) { open = null }
            Choices.Model -> Models(setup, change)
            Choices.Agents -> AgentList(setup.agents, agents.orEmpty()) { onAgent(it); open = null }
        }
    }
}

/** Agents come first, so they're always in view while they work. */
@Composable
private fun ChipRow(setup: Setup?, agents: List<Agent>?, short: Boolean, open: (Choices) -> Unit) {
    if (setup == null) return
    Row(Modifier.padding(start = 4.dp), Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
        if (agents != null && (setup.note == null || agents.isNotEmpty())) {
            val busy = agents.count { it.state == Agent.State.Working }
            Pressable({ open(Choices.Agents) }, palette.high, palette.ink, Modifier.heightIn(min = 40.dp).semantics { contentDescription = if (busy == 0) "Agents" else "Agents, $busy working" }, 14.dp) {
                Row(Modifier.padding(horizontal = 12.dp), Arrangement.spacedBy(7.dp), Alignment.CenterVertically) {
                    if (busy > 0) StatusMark(Status.Working) else Icon(painterResource(R.drawable.agents), null, Modifier.size(18.dp))
                    if (short) { if (busy > 0) Text("$busy", style = MaterialTheme.typography.labelLarge) }
                    else Text(if (busy == 0) "Agents" else if (busy == 1) "1 agent" else "$busy agents", maxLines = 1, style = MaterialTheme.typography.labelLarge)
                }
            }
        }
        if (setup.note != null) Chip("Settings", "Model, effort and mode") { open(Choices.Model) }
        else {
            Chip(setup.modeName, "Mode: ${setup.modeName}") { open(Choices.Mode) }
            val effort = setup.effortName
            Chip(setup.modelName + (effort?.let { " · $it" } ?: ""), "Model: ${setup.modelName}" + (effort?.let { ", effort: $it" } ?: "")) { open(Choices.Model) }
        }
    }
}

@Composable
private fun Chip(text: String, label: String, onClick: () -> Unit) =
    Pressable(onClick, palette.high, palette.ink, Modifier.heightIn(min = 40.dp).semantics { contentDescription = label }, 14.dp) {
        Text(text, Modifier.padding(horizontal = 12.dp), maxLines = 1, style = MaterialTheme.typography.labelLarge)
    }

/** As tall as its content, up to the whole screen. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SetupSheet(onClose: () -> Unit, content: @Composable ColumnScope.() -> Unit) =
    ModalBottomSheet(onClose, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = palette.surface) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(20.dp, 8.dp, 20.dp, 16.dp).navigationBarsPadding(), Arrangement.spacedBy(12.dp), content = content)
    }

@Composable
private fun Modes(setup: Setup, change: suspend (Picks) -> String?, done: () -> Unit) {
    val scope = rememberCoroutineScope()
    var problem by remember { mutableStateOf<String?>(null) }
    Text("Mode", Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineSmall)
    Grouped {
        setup.usableModes.forEach { mode ->
            Pick(mode.name, mode.detail, mode.id == setup.mode) {
                if (mode.id == setup.mode) return@Pick done()
                scope.launch { problem = change(Picks(mode = mode.id)); if (problem == null) done() }
            }
        }
    }
    Problem(problem)
}

@Composable
private fun Models(setup: Setup, change: suspend (Picks) -> String?) {
    val scope = rememberCoroutineScope()
    var problem by remember { mutableStateOf<String?>(null) }
    var showOlder by remember { mutableStateOf(false) }
    fun pick(picks: Picks) { scope.launch { problem = change(picks) } }
    // The one in use always shows, even if it's an older one.
    val main = setup.models.filter { !it.older || it.id == setup.model }
    val older = setup.models.filter { it.older && it.id != setup.model }
    Text("Model", Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineSmall)
    Grouped(Modifier.animateContentSize(bouncy())) {
        main.forEach { m -> Pick(m.name, m.detail, m.id == setup.model) { if (m.id != setup.model) pick(Picks(model = m.id)) } }
        if (older.isNotEmpty()) {
            if (showOlder) older.forEach { m -> Pick(m.name, m.detail, m.id == setup.model) { if (m.id != setup.model) pick(Picks(model = m.id)) } }
            else Row(Modifier.fillMaxWidth().clickable { showOlder = true }.heightIn(min = 52.dp).padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("Older models", Modifier.weight(1f))
                Icon(painterResource(R.drawable.down), null, Modifier.size(16.dp), tint = palette.soft)
            }
        }
    }
    val levels = setup.usableEfforts
    if (levels.isNotEmpty()) {
        Column(Modifier.padding(top = 6.dp)) {
            Text("Effort", Modifier.semantics { heading() }, style = MaterialTheme.typography.titleMedium)
            Text("Higher effort thinks longer and uses more of your plan.", color = palette.soft, style = MaterialTheme.typography.bodySmall)
        }
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(3.dp)) {
            levels.forEachIndexed { index, level ->
                val on = level.id == setup.effort
                val start by animateDpAsState(if (on || index == 0) 20.dp else 6.dp, bouncy(), label = "start")
                val end by animateDpAsState(if (on || index == levels.lastIndex) 20.dp else 6.dp, bouncy(), label = "end")
                Box(Modifier.weight(1f).heightIn(min = 48.dp).clip(RoundedCornerShape(start, end, end, start)).background(if (on) palette.dusk else palette.low)
                    .clickable(role = Role.RadioButton) { if (!on) pick(Picks(effort = level.id)) }.semantics { selected = on }.padding(horizontal = 4.dp), Alignment.Center) {
                    Text(level.name, color = if (on) palette.onDusk else palette.ink, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        fontWeight = if (on) FontWeight.SemiBold else FontWeight.Medium, style = MaterialTheme.typography.bodyMedium)
                }
            }
        }
    }
    Problem(problem)
}

@Composable
private fun AgentList(offered: List<Setup.Option>, running: List<Agent>, ask: (String) -> Unit) {
    Text("Agents", Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineSmall)
    val busy = running.filter { it.state == Agent.State.Working }
    val over = running.filter { it.state != Agent.State.Working }.asReversed()
    if (busy.isNotEmpty()) { Section("Working now"); Grouped { busy.forEach { Run(it) } } }
    if (over.isNotEmpty()) { Section("Finished"); Grouped { over.forEach { Run(it) } } }
    if (offered.isNotEmpty()) {
        Column {
            Section("Ask an agent")
            Text("Claude also picks agents by itself. Tap one to use it for your next prompt.", color = palette.soft, style = MaterialTheme.typography.bodySmall)
        }
        Grouped {
            offered.forEach { agent ->
                Column(Modifier.fillMaxWidth().clickable(onClickLabel = "Add it to your prompt") { ask(agent.id) }.heightIn(min = 56.dp).padding(16.dp, 8.dp), Arrangement.Center) {
                    Text(agent.name, fontWeight = FontWeight.SemiBold)
                    if (agent.detail.isNotEmpty()) Text(agent.detail, color = palette.soft, maxLines = 2, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodySmall)
                }
            }
        }
    }
}

@Composable
private fun Section(name: String) = Text(name, Modifier.padding(top = 4.dp).semantics { heading() }, color = palette.soft, style = MaterialTheme.typography.titleSmall)

@Composable
private fun Run(agent: Agent) {
    val steps = when (agent.steps) { 0 -> ""; 1 -> ", 1 step"; else -> ", ${agent.steps} steps" }
    val state = when (agent.state) {
        Agent.State.Working -> agent.doing ?: "Starting"
        Agent.State.Done -> "Done$steps"
        Agent.State.Failed -> "Failed$steps"
        Agent.State.Stopped -> "Stopped$steps"
    }
    Row(Modifier.fillMaxWidth().padding(16.dp, 10.dp).semantics(mergeDescendants = true) {}, Arrangement.spacedBy(14.dp)) {
        StatusMark(if (agent.state == Agent.State.Working) Status.Working else Status.Idle, Modifier.padding(top = 6.dp))
        Column {
            Text(agent.name, fontWeight = FontWeight.SemiBold)
            Text(agent.task, maxLines = 2, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodyMedium)
            Text(state, color = if (agent.state == Agent.State.Failed) palette.bad else palette.soft, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodySmall)
        }
    }
}

/** The person's skills, while a word starting with "/" is typed. The best match is at the top. [pick] gets "/name". */
@Composable
fun Skills(found: List<Setup.Command>, modifier: Modifier = Modifier, pick: (String) -> Unit) {
    val list = rememberLazyListState()
    // Back to the top when the best match changes.
    LaunchedEffect(found.firstOrNull()?.name) { list.scrollToItem(0) }
    LazyColumn(modifier.fillMaxWidth().heightIn(max = 286.dp).clip(RoundedCornerShape(20.dp)).background(palette.low).semantics { contentDescription = "Skills" }, list) {
        items(found, { it.name }) { command ->
            Column(Modifier.fillMaxWidth().clickable(onClickLabel = "Add it to your prompt") { pick("/${command.name}") }.heightIn(min = 52.dp).padding(16.dp, 6.dp), Arrangement.Center) {
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text("/${command.name}", fontWeight = FontWeight.SemiBold, maxLines = 1)
                    if (command.hint.isNotEmpty()) Text(command.hint, color = palette.soft, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodySmall)
                }
                if (command.detail.isNotEmpty()) Text(command.detail, color = palette.soft, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodySmall)
            }
        }
    }
}

// Plan usage

/** The plan's limits, like the window `/usage` opens on the Mac. The limits come first, and what used them a few seconds later. */
@Composable
fun UsageSheet(model: AppModel, session: String?, onClose: () -> Unit) {
    var usage by remember { mutableStateOf<Usage?>(null) }
    var problem by remember { mutableStateOf<String?>(null) }
    var looking by remember { mutableStateOf(true) }
    var tries by remember { mutableIntStateOf(0) }
    LaunchedEffect(tries) {
        problem = null; looking = true
        model.usage(session, details = false).fold({ if (usage == null) usage = it }, { problem = it.message; looking = false; return@LaunchedEffect })
        // The limits are already on screen, so a failure here only leaves out the rest.
        model.usage(session, details = true).onSuccess { usage = it }
        looking = false
    }
    SetupSheet(onClose) { UsageView(usage, problem, looking) { tries++ } }
}

@Composable
private fun UsageView(usage: Usage?, problem: String?, looking: Boolean, retry: () -> Unit) = Column(Modifier.fillMaxWidth().animateContentSize(), Arrangement.spacedBy(14.dp)) {
    var weekly by remember { mutableStateOf(false) }
    Text("Plan usage", Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineSmall)
    when {
        usage != null -> {
            usage.note?.let { note ->
                Text(note, color = palette.soft)
                if (!looking) Pill("Try again", onClick = retry)
            }
            if (usage.limits.isNotEmpty()) Card(18.dp) { usage.limits.forEach { Bar(it) } }
            if (usage.day != null || usage.week != null) {
                val period = if (weekly) usage.week else usage.day
                Column {
                    Section("What’s using it")
                    Text("Approximate, and only sessions on this Mac. Shares overlap.", color = palette.soft, style = MaterialTheme.typography.bodySmall)
                }
                Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(3.dp)) {
                    PeriodChoice("Last day", !weekly, Modifier.weight(1f)) { weekly = false }
                    PeriodChoice("Last week", weekly, Modifier.weight(1f)) { weekly = true }
                }
                if (period != null && (period.tips.isNotEmpty() || period.groups.isNotEmpty())) {
                    if (period.tips.isNotEmpty()) Card(14.dp) { period.tips.forEach { Share(it) } }
                    period.groups.forEach { group ->
                        Section(group.name)
                        Card(10.dp) { group.items.forEach { Share(it) } }
                    }
                } else Text("Nothing stands out in this period.", color = palette.soft)
            } else if (looking) Text("Looking at what’s using it", color = palette.soft, style = MaterialTheme.typography.bodyMedium)
            if (usage.account.isNotEmpty()) {
                Section("Account")
                Card(10.dp) {
                    usage.account.forEach { fact ->
                        Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, Arrangement.spacedBy(16.dp)) {
                            Text(fact.name, color = palette.soft, style = MaterialTheme.typography.bodyMedium)
                            Text(fact.value, Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.MiddleEllipsis, textAlign = androidx.compose.ui.text.style.TextAlign.End, style = MaterialTheme.typography.bodyMedium)
                        }
                    }
                }
            }
        }
        problem != null -> { Text(problem, color = palette.soft); Pill("Try again", onClick = retry) }
        else -> Text("Asking Claude on your Mac", color = palette.soft)
    }
}

@Composable
private fun PeriodChoice(name: String, on: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val corner by animateDpAsState(if (on) 20.dp else 10.dp, bouncy(), label = "corner")
    Box(modifier.heightIn(min = 44.dp).clip(RoundedCornerShape(corner)).background(if (on) palette.dusk else palette.low).clickable(role = Role.RadioButton, onClick = onClick)
        .semantics { selected = on }, Alignment.Center) {
        Text(name, color = if (on) palette.onDusk else palette.ink, fontWeight = if (on) FontWeight.SemiBold else FontWeight.Medium, style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
private fun Bar(limit: Usage.Limit) = Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, Arrangement.spacedBy(6.dp)) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(limit.name, Modifier.weight(1f), fontWeight = FontWeight.SemiBold)
        Text("${Math.round(limit.percent)}%", color = if (limit.high) palette.bad else palette.ink, fontWeight = FontWeight.SemiBold)
    }
    Box(Modifier.fillMaxWidth().height(8.dp).clip(CircleShape).background(palette.high)) {
        if (limit.percent > 0) Box(Modifier.fillMaxWidth((limit.percent / 100).toFloat().coerceIn(0.02f, 1f)).height(8.dp).clip(CircleShape).background(if (limit.high) palette.bad else palette.dusk))
    }
    limit.resetsAt?.let { Text(resets(Date((it * 1000).toLong())), color = palette.soft, style = MaterialTheme.typography.bodySmall) }
}

/** In the phone's own time zone and format. */
private fun resets(date: Date): String {
    val clock = DateFormat.getTimeInstance(DateFormat.SHORT).format(date)
    fun day(of: Date) = Calendar.getInstance().apply { setTime(of) }.let { it.get(Calendar.YEAR) * 1000 + it.get(Calendar.DAY_OF_YEAR) }
    val today = day(date) == day(Date())
    if (today || date.time - System.currentTimeMillis() < 6 * 3_600_000L) return "Resets at $clock"
    val day = java.text.SimpleDateFormat(android.text.format.DateFormat.getBestDateTimePattern(java.util.Locale.getDefault(), "EEE d MMM"), java.util.Locale.getDefault()).format(date)
    return "Resets $day at $clock"
}

@Composable
private fun Share(share: Usage.Share) = Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, Arrangement.spacedBy(12.dp)) {
    Column(Modifier.weight(1f)) {
        Text(share.name, style = MaterialTheme.typography.bodyMedium)
        if (share.detail.isNotEmpty()) Text(share.detail, color = palette.soft, style = MaterialTheme.typography.bodySmall)
    }
    Text("${Math.round(share.percent)}%", fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodyMedium)
}

// Parts

@Composable
private fun Card(gap: androidx.compose.ui.unit.Dp, content: @Composable ColumnScope.() -> Unit) =
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(palette.low).padding(16.dp), Arrangement.spacedBy(gap), content = content)

@Composable
private fun Grouped(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) =
    Column(modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(palette.low), content = content)

@Composable
private fun Pick(name: String, detail: String, on: Boolean, onClick: () -> Unit) =
    Row(Modifier.fillMaxWidth().clickable(role = Role.RadioButton, onClick = onClick).semantics(mergeDescendants = true) { selected = on }.heightIn(min = 56.dp).padding(16.dp, 8.dp),
        Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
        RadioButton(on, null, Modifier.width(20.dp))
        Column(Modifier.weight(1f)) {
            Text(name, fontWeight = FontWeight.SemiBold)
            if (detail.isNotEmpty()) Text(detail, color = palette.soft, style = MaterialTheme.typography.bodySmall)
        }
    }

@Composable
private fun Problem(text: String?) {
    if (text != null) Text(text, Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(palette.badTint).padding(14.dp, 10.dp), color = palette.bad, style = MaterialTheme.typography.bodyMedium)
}
