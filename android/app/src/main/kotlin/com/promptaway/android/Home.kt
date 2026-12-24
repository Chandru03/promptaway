package com.promptaway.android

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Intent
import android.os.Build
import android.provider.Settings
import android.content.pm.PackageManager
import androidx.core.net.toUri
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch

/** Material 3 grouped rows: round at the ends of the group, tight between rows. */
private fun grouped(first: Boolean, last: Boolean) =
    RoundedCornerShape(if (first) 22.dp else 6.dp, if (first) 22.dp else 6.dp, if (last) 22.dp else 6.dp, if (last) 22.dp else 6.dp)

private fun ago(seconds: Double): String {
    val gap = System.currentTimeMillis() / 1000 - seconds.toLong()
    return when { gap < 60 -> "now"; gap < 3600 -> "${gap / 60} min"; gap < 86_400 -> "${gap / 3600} h"; else -> "${gap / 86_400} d" }
}

private const val CLOSED = "Closed on your Mac"
private val groups = listOf(
    "Needs you" to setOf(Status.NeedsYou, Status.WaitingAtMac), "Working" to setOf(Status.Working), "Ready for a prompt" to setOf(Status.Idle), CLOSED to setOf(Status.Idle),
)

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun Home(model: AppModel, modifier: Modifier, twoPane: Boolean, onHide: (() -> Unit)? = null) {
    var starting by rememberSaveable { mutableStateOf(false) }
    val mac = model.mac
    Box(modifier) {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp, 12.dp, 16.dp, 96.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            item("head") { Header(model, onHide) }
            if (mac != null) for ((name, kinds) in groups) {
                val rows = mac.sessions.filter { it.status in kinds && it.closed == (name == CLOSED) }
                if (rows.isEmpty()) continue
                item(name) {
                    Text(name, Modifier.padding(4.dp, 18.dp, 4.dp, 6.dp).semantics { heading() }, color = palette.soft, style = MaterialTheme.typography.titleSmall)
                }
                itemsIndexed(rows, { _, s -> s.id }, { _, _ -> "session" }) { index, session ->
                    SessionRow(session, session.id in model.unread, index == 0, index == rows.lastIndex, twoPane && model.openId == session.id, Modifier.animateItem()) { model.open(session.id) }
                }
            }
            if (mac != null && mac.sessions.isEmpty()) item("none") {
                Text("No Claude Code sessions are open. Start one on your Mac and it will appear here.", Modifier.padding(4.dp, 24.dp), color = palette.soft)
            }
        }
        // Not over the list while someone types beside it.
        if (!mac?.sessions.isNullOrEmpty() && !WindowInsets.isImeVisible) Pressable({ starting = true }, palette.lamp, palette.onLampFill, Modifier.align(Alignment.BottomEnd).padding(16.dp).height(60.dp), 20.dp) {
            Icon(painterResource(R.drawable.plus), null, Modifier.padding(start = 18.dp).size(22.dp))
            Text("New session", Modifier.padding(start = 10.dp, end = 22.dp), style = MaterialTheme.typography.labelLarge)
        }
    }
    if (starting && mac != null) NewSession(model, mac.sessions.map { it.path }.distinct(), { starting = false }) { folder, text, picks -> starting = false; model.send(null, folder, text, picks) }
}

@Composable
private fun Header(model: AppModel, onHide: (() -> Unit)?) {
    val mac = model.mac
    val ready = mac?.readiness ?: Readiness()
    val context = LocalContext.current
    var menu by remember { mutableStateOf(false) }
    var leaving by remember { mutableStateOf(false) }
    var usage by remember { mutableStateOf(false) }
    if (usage) UsageSheet(model, null) { usage = false }
    Row(Modifier.fillMaxWidth().padding(4.dp, 8.dp, 0.dp, 4.dp), Arrangement.spacedBy(if (onHide == null) 16.dp else 12.dp), Alignment.CenterVertically) {
        LitWindow(ready, model.online, if (onHide == null) 60.dp else 48.dp)
        Column(Modifier.weight(1f)) {
            Text(mac?.macName ?: "Your Mac", maxLines = 2, overflow = TextOverflow.Ellipsis, style = if (onHide == null) MaterialTheme.typography.headlineSmall else MaterialTheme.typography.titleMedium)
            Text(
                when {
                    !model.online -> if (mac == null) "Connecting" else "Reconnecting"
                    !ready.power && !ready.awake -> "Running on battery. May go to sleep"
                    !ready.power -> "Running on battery"
                    !ready.awake -> "May go to sleep"
                    else -> "Awake and connected"
                }, color = palette.soft, style = MaterialTheme.typography.bodyMedium)
        }
        if (onHide != null) IconButton(onHide, Modifier.offset(x = 12.dp)) { Icon(painterResource(R.drawable.panel), "Hide sessions") }
        Box {
            IconButton({ menu = true }) { Icon(painterResource(R.drawable.more), "More") }
            DropdownMenu(menu, { menu = false }) {
                DropdownMenuItem({ Text("Plan usage") }, { menu = false; usage = true })
                if (!Watch.allowed(context)) DropdownMenuItem({ Text("Turn on notifications") }, {
                    menu = false
                    // Android shows its own question only once or twice. After that, only its settings can change it.
                    context.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName))
                })
                if (Watch.allowed(context) && !Watch.canShowLive(context)) DropdownMenuItem({ Text("Show agents in the status bar") }, {
                    menu = false
                    val app = Intent().putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                    // Not every phone has the page for Live Updates alone.
                    try { context.startActivity(app.setAction(Settings.ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS)) }
                    catch (_: ActivityNotFoundException) { context.startActivity(app.setAction(Settings.ACTION_APP_NOTIFICATION_SETTINGS)) }
                })
                DropdownMenuItem({ Text("Show Mac screen") }, { menu = false; model.screenOpen = true })
                if (model.passwordSaved) DropdownMenuItem({ Text("Forget your Mac’s password") }, { menu = false; model.forgetPassword() })
                DropdownMenuItem({ Text("Unpair this phone") }, { menu = false; leaving = true })
            }
        }
    }
    if (leaving) AlertDialog({ leaving = false }, { TextButton({ leaving = false; model.forget() }) { Text("Unpair") } },
        dismissButton = { TextButton({ leaving = false }) { Text("Cancel") } }, title = { Text("Unpair this phone?") },
        text = { Text("Unsent prompts are deleted. To block this phone completely, also remove it under Phones on your Mac.") })
}

@Composable
private fun SessionRow(session: Session, unread: Boolean, first: Boolean, last: Boolean, chosen: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val p = palette
    val needs = session.status == Status.NeedsYou || session.status == Status.WaitingAtMac
    val back by animateColorAsState(if (chosen) p.duskTint else if (needs) p.lampTint else p.low, label = "row")
    val front = if (chosen) p.onTint else if (needs) p.onLamp else p.ink
    val quiet = if (chosen || needs) front.copy(alpha = 0.8f) else p.soft
    Row(modifier.fillMaxWidth().clip(grouped(first, last)).background(back).clickable(onClick = onClick).heightIn(min = 68.dp).padding(16.dp, 10.dp),
        Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
        StatusMark(session.status)
        Column(Modifier.weight(1f)) {
            Text(session.title, color = front, maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.SemiBold)
            Text(
                session.project + when {
                    session.status == Status.WaitingAtMac -> ", waiting for an answer on your Mac"
                    session.status == Status.NeedsYou -> ", waiting for your answer"
                    session.agents == 1 -> ", 1 agent working"
                    session.agents > 1 -> ", ${session.agents} agents working"
                    unread -> if (session.outcome == "failed") ", stopped with an error" else ", done"
                    session.fromPhone -> ", started from your phone"
                    else -> ""
                }, color = quiet, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodyMedium)
        }
        Text(ago(session.updatedAt), color = quiet, style = MaterialTheme.typography.bodySmall)
    }
}

/** Fills the right side of the unfolded screen until a session is chosen: everything waiting for an answer, in one place. */
@Composable
fun Inbox(model: AppModel) {
    val approvals = model.mac?.approvals.orEmpty()
    if (approvals.isEmpty()) Column(Modifier.fillMaxSize().padding(40.dp), Arrangement.Center, Alignment.CenterHorizontally) {
        LitWindow(model.mac?.readiness ?: Readiness(), model.online, 148.dp)
        Spacer(Modifier.height(24.dp))
        Text("Nothing needs you", style = MaterialTheme.typography.headlineSmall)
        Text("Choose a session to read it or send a prompt.", Modifier.padding(top = 6.dp), color = palette.soft)
    } else Column(Modifier.widthIn(max = 640.dp).fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp, 20.dp), Arrangement.spacedBy(12.dp)) {
        Text(if (approvals.size == 1) "1 session needs you" else "${approvals.size} requests need you", Modifier.padding(4.dp, 0.dp), style = MaterialTheme.typography.headlineSmall)
        approvals.forEach { AskCard(model, it, showSession = true) }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun NewSession(model: AppModel, folders: List<String>, onClose: () -> Unit, onStart: (String, String, Picks?) -> Unit) {
    var folder by rememberSaveable { mutableStateOf(folders.first()) }
    var text by rememberSaveable { mutableStateOf("") }
    var setup by remember { mutableStateOf<Setup?>(null) }
    var picks by remember { mutableStateOf(Picks()) }
    LaunchedEffect(folder) {
        val found = model.setupFor(folder)
        setup = found
        // Another project can offer something else.
        val wanted = picks.model
        if (wanted != null && found?.models?.none { it.id == wanted } != false) picks = Picks(mode = picks.mode)
    }
    ModalBottomSheet(onClose, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = palette.surface) {
        Column(Modifier.padding(horizontal = 20.dp).padding(bottom = 20.dp).imePadding(), Arrangement.spacedBy(12.dp)) {
            Text("New session", style = MaterialTheme.typography.headlineSmall)
            // Skills take the place of the projects while one is being chosen, so the keyboard leaves room for them.
            val skills = setup?.matches(text).orEmpty().filter { !Setup.isUsage("/${it.name}") }      // that's in the main menu
            if (skills.isNotEmpty()) Skills(skills) { text = Setup.replace(text, "$it ") }
            else Column(Modifier.weight(1f, fill = false).heightIn(max = 220.dp).clip(RoundedCornerShape(20.dp)).background(palette.low).verticalScroll(rememberScrollState())) {
                folders.forEach { path ->
                    Row(Modifier.fillMaxWidth().clickable { folder = path }.heightIn(min = 52.dp).padding(horizontal = 14.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
                        RadioButton(folder == path, null)
                        Column {
                            Text(path.substringAfterLast('/'), fontWeight = FontWeight.SemiBold)
                            Text(path, color = palette.soft, maxLines = 1, overflow = TextOverflow.StartEllipsis, style = MaterialTheme.typography.bodySmall)
                        }
                    }
                }
            }
            Field(text, { text = it }, "What should Claude do?", Modifier.fillMaxWidth(), lines = 3)
            // The room is kept while the Mac looks, so nothing jumps.
            SetupChips(setup?.with(picks), null, Modifier.heightIn(min = 40.dp)) { picks = picks.adding(it); null }
            Pill("Start session", Modifier.fillMaxWidth(), Tone.Main, text.isNotBlank()) { onStart(folder, text, picks.takeIf { !it.isEmpty }) }
        }
    }
}

@Composable
fun Field(value: String, onChange: (String) -> Unit, hint: String, modifier: Modifier = Modifier, lines: Int = 1) {
    // Text changed from outside, such as a skill chosen from a list, puts the cursor at the end.
    var field by remember { mutableStateOf(TextFieldValue(value, TextRange(value.length))) }
    if (field.text != value) field = TextFieldValue(value, TextRange(value.length))
    TextField(field, { field = it; if (it.text != value) onChange(it.text) }, modifier, placeholder = { Text(hint) }, minLines = lines, maxLines = if (lines == 1) 1 else 8, singleLine = lines == 1, shape = RoundedCornerShape(18.dp),
        colors = TextFieldDefaults.colors(focusedContainerColor = palette.low, unfocusedContainerColor = palette.low,
            focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent, unfocusedPlaceholderColor = palette.soft, focusedPlaceholderColor = palette.soft))
}

// Pairing

@Composable
fun PairScreen(model: AppModel) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var pasted by rememberSaveable { mutableStateOf("") }
    var name by rememberSaveable { mutableStateOf(Build.MODEL) }
    var busy by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }
    val link = model.link

    fun pair(link: PairLink) {
        busy = true; problem = null
        scope.launch { problem = model.pair(link, name.ifBlank { Build.MODEL }); busy = false }
    }
    var scanning by rememberSaveable { mutableStateOf(false) }
    val lens = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        scanning = granted
        if (!granted) problem = "Without the camera, you can paste the link from your Mac instead."
    }
    // Checked again on return, because the person may have just installed it.
    var tailscale by remember { mutableStateOf(context.packageManager.getLaunchIntentForPackage(TAILSCALE)) }
    LifecycleResumeEffect(Unit) { tailscale = context.packageManager.getLaunchIntentForPackage(TAILSCALE); onPauseOrDispose { } }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) model.link?.let(::pair) else problem = "Promptaway needs local network access to reach your Mac over Wi-Fi. Tailscale works without it."
    }

    Box(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing), Alignment.Center) {
        Column(Modifier.widthIn(max = 460.dp).verticalScroll(rememberScrollState()).padding(28.dp), Arrangement.spacedBy(16.dp)) {
            LitWindow(Readiness(true, true, true, true), link != null, 88.dp)
            Text(if (model.pairing == null) "Pair this phone" else "Pair again?", style = MaterialTheme.typography.headlineLarge)
            if (link == null) {
                Text("On your Mac, open Promptaway from the menu bar and choose Pair a phone.", color = palette.soft)
                if (scanning) {
                    Scanner({ text ->
                        val scanned = PairLink.parse(text)
                        if (scanned == null) problem = "That isn’t a Promptaway code. Use the one under Phones on your Mac."
                        else if (model.link == null) {
                            scanning = false; problem = null
                            model.link = scanned
                            // Scanning here was the decision. Ask again only when something is still missing.
                            val ready = !model.missingPermission(scanned.host) && (tailscale != null || !PairLink.isTailscale(scanned.host))
                            if (model.pairing == null && ready) pair(scanned)
                        }
                    }, { scanning = false; problem = "The camera couldn’t be opened. Paste the link instead." })
                    Pill("Close camera", Modifier.fillMaxWidth()) { scanning = false; problem = null }
                } else Pill("Scan the code", Modifier.fillMaxWidth(), Tone.Main) {
                    problem = null
                    if (context.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) scanning = true else lens.launch(Manifest.permission.CAMERA)
                }
                Field(pasted, { text ->
                    pasted = text
                    PairLink.parse(text)?.let { model.link = it; pasted = "" }
                }, "Or paste the link from your Mac", Modifier.fillMaxWidth())
                if (pasted.length > 12) Text("That isn’t a Promptaway pairing link. Use Copy link on your Mac.", color = palette.bad, style = MaterialTheme.typography.bodyMedium)
            } else {
                Text("This phone will be able to read your Claude Code sessions and run prompts on the Mac at ${link.host}. Only continue if you just scanned your own Mac’s code." +
                    if (model.pairing == null) "" else " It replaces the Mac this phone is paired with now.", color = palette.soft)
                if (PairLink.isTailscale(link.host) && (tailscale == null || problem != null)) TailscaleStep(tailscale)
                Field(name, { name = it.take(40) }, "Phone name", Modifier.fillMaxWidth())
                Pill(if (busy) "Pairing" else "Pair phone", Modifier.fillMaxWidth(), Tone.Main, !busy) {
                    if (model.missingPermission(link.host)) ask.launch(Manifest.permission.ACCESS_LOCAL_NETWORK) else pair(link)
                }
                Pill(if (model.pairing == null) "Use another code" else "Keep the current Mac", Modifier.fillMaxWidth(), enabled = !busy) { model.link = null; problem = null }
            }
            problem?.let { Text(it, color = palette.bad) }
        }
    }
}

private const val TAILSCALE = "com.tailscale.ipn"

/** The Mac's address only works inside Tailscale, so say what's missing before the person tries and fails. */
@Composable
private fun TailscaleStep(open: Intent?) {
    val context = LocalContext.current
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(palette.lampTint).padding(18.dp), Arrangement.spacedBy(12.dp)) {
        Text(if (open == null) "This phone needs Tailscale" else "Is Tailscale on?", color = palette.onLamp, style = MaterialTheme.typography.titleMedium)
        Text("It’s the private, encrypted link to your Mac. " + (if (open == null) "Install it" else "Open it") + ", sign in to the same account as on your Mac, switch it on, then come back here.",
            color = palette.onLamp, style = MaterialTheme.typography.bodyMedium)
        Pill(if (open == null) "Get Tailscale" else "Open Tailscale", tone = Tone.Plain) {
            val store = Intent(Intent.ACTION_VIEW, "market://details?id=$TAILSCALE".toUri())
            try { context.startActivity(open ?: store) } catch (_: ActivityNotFoundException) {
                context.startActivity(Intent(Intent.ACTION_VIEW, "https://tailscale.com/download/android".toUri()))
            }
        }
    }
}
