package com.promptaway.android

import android.view.HapticFeedbackConstants
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import org.json.JSONObject

/** A window on the Mac. [state] says why it can't be seen there right now, in the Mac's words. */
data class MacWindow(val id: Long, val title: String, val detail: String = "", val state: String? = null)
/** An app whose windows can be shown by themselves. [note] says why there are none. */
data class MacApp(val id: String, val name: String, val windows: List<MacWindow> = emptyList(), val note: String? = null)
/** What the picture shows: one window, or with [window] 0 the whole screen. [again]: a window with a problem may still be brought back. */
data class MacView(val window: Long = 0, val app: String = "", val title: String = "", val detail: String = "", val problem: String? = null, val again: Boolean = false)
/** The room for the picture: in dp, and its width in pixels. */
data class PictureArea(val w: Int, val h: Int, val px: Int)

/**
 * Chooses between the Mac's whole screen and a single window of VS Code or Chrome. The Mac does the work: it brings the window forward,
 * gives it the shape of this phone's picture, and puts it back afterwards. An older Mac app says nothing about windows, and then [apps]
 * stays null and no buttons show.
 *
 * It belongs to [AppModel], because folding the phone builds the screen anew.
 */
class WindowPicker {
    /** Where requests go: the connection that's open now. */
    var send: (Input) -> Unit = {}
    var apps by mutableStateOf<List<MacApp>?>(null); private set
    var view by mutableStateOf(MacView()); private set
    /** The app whose windows are listed for choosing. */
    var list by mutableStateOf<MacApp?>(null); private set
    /** The name of what was chosen, until it shows. */
    var opening by mutableStateOf<String?>(null); private set
    var note by mutableStateOf<String?>(null)
    /** The app that was tapped, while the Mac looks up its windows. */
    private var asked: String? = null
    private var wanted = 0L
    private var area: PictureArea? = null

    /** A new connection. What was chosen before is asked for again, once the Mac says that it can. */
    fun connecting() { apps = null; asked = null; opening = null; list = null }

    /** The app's only window opens at once. With more, they're listed. Tapping the app that's showing lists its others. */
    fun tap(app: String) { note = null; asked = app; send(Input("windows")) }

    fun choose(window: MacWindow) {
        list = null; note = null
        if (window.id == view.window && view.problem == null) return
        wanted = window.id; opening = window.title
        show()
    }

    fun whole() {
        list = null; note = null; asked = null; opening = null; wanted = 0
        if (view.window != 0L) show()
    }

    fun again() { if (view.window != 0L) { wanted = view.window; opening = view.title; show() } }
    fun closeList() { list = null }

    /** The Mac's screen was closed. The next time starts with the whole screen. */
    fun forget() { connecting(); wanted = 0; view = MacView(); note = null }

    /** The picture has another shape, because the phone was folded or the controls were hidden. The window follows. */
    fun resized(now: PictureArea) {
        if (now == area) return
        area = now
        if (wanted != 0L && apps != null && view.problem == null) show()
    }

    private fun show() { val a = area ?: return; send(Input("show", c = wanted, x = a.w.toDouble(), y = a.h.toDouble(), k = a.px)) }

    fun heard(row: JSONObject) {
        val first = apps == null
        apps(row)?.let { all ->
            apps = all
            list = list?.let { open -> all.firstOrNull { it.id == open.id && it.windows.isNotEmpty() } }
            asked?.let { id ->
                asked = null
                val app = all.firstOrNull { it.id == id } ?: return@let
                when {
                    app.windows.isEmpty() -> note = app.note
                    app.windows.size == 1 -> choose(app.windows[0])
                    else -> list = app
                }
            }
            if (first && wanted != 0L) return show()     // back after a dropped connection
        }
        view(row)?.let { view = it; opening = null; if (it.window != 0L || wanted == 0L || !first) wanted = it.window }
        row.optString("notice").takeIf { it.isNotEmpty() }?.let { note = it; opening = null }
    }

    companion object {
        fun apps(row: JSONObject): List<MacApp>? = row.optJSONArray("apps")?.let { all ->
            (0 until all.length()).map { all.getJSONObject(it) }.map { app ->
                val windows = app.optJSONArray("windows")
                MacApp(app.optString("id"), app.optString("name"), (0 until (windows?.length() ?: 0)).map { windows!!.getJSONObject(it) }.map {
                    MacWindow(it.optLong("id"), it.optString("title"), it.optString("detail"), it.optString("state").ifEmpty { null })
                }, app.optString("note").ifEmpty { null })
            }
        }
        fun view(row: JSONObject): MacView? = row.optJSONObject("view")?.let {
            MacView(it.optLong("window"), it.optString("app"), it.optString("title"), it.optString("detail"), it.optString("problem").ifEmpty { null }, it.optBoolean("again"))
        }
    }
}

/** A little window pane that's lit for what the picture shows, as in Promptaway's icon. */
@Composable
private fun Pane(lit: Boolean, modifier: Modifier = Modifier) {
    val color by animateColorAsState(if (lit) Deck.lamp else Color.Transparent, label = "pane")
    Box(modifier.size(11.dp, 9.dp).clip(RoundedCornerShape(2.5.dp)).background(color).border(1.3.dp, if (lit) Deck.lamp else Deck.soft, RoundedCornerShape(2.5.dp)))
}

/** Whole screen, VS Code or Chrome. 48 dp to touch, a little less to look at. */
@Composable
fun SourceSwitch(picker: WindowPicker, modifier: Modifier = Modifier) {
    val view = LocalView.current
    @Composable
    fun Choice(name: String, label: String, on: Boolean, onClick: () -> Unit) {
        val back by animateColorAsState(if (on) Deck.modOn else Color.Transparent, label = "choice")
        Box(Modifier.height(48.dp).semantics(mergeDescendants = true) { contentDescription = label; selected = on; role = Role.Tab }
            .clickable(interactionSource = null, indication = null) { view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP); onClick() }, Alignment.Center) {
            Row(Modifier.height(36.dp).clip(RoundedCornerShape(18.dp)).background(back).padding(horizontal = 11.dp), Arrangement.spacedBy(7.dp), Alignment.CenterVertically) {
                Pane(on)
                Text(name, color = if (on) Deck.onMod else Deck.ink, fontSize = 13.5.sp, fontWeight = FontWeight.Medium, maxLines = 1, softWrap = false)
            }
        }
    }
    Box(modifier, Alignment.Center) {
        Box(Modifier.matchParentSize().padding(vertical = 4.dp).clip(RoundedCornerShape(20.dp)).background(Deck.plate).border(1.dp, Deck.edge, RoundedCornerShape(20.dp)))
        Row(Modifier.padding(horizontal = 2.dp)) {
            Choice("Screen", "Whole screen", picker.view.window == 0L) { picker.whole() }
            picker.apps.orEmpty().forEach { app -> Choice(app.name, app.name, picker.view.window != 0L && picker.view.app == app.id) { picker.tap(app.id) } }
        }
    }
}

/** Which window is shown. Tapping it lists the app's others. */
@Composable
fun WindowName(picker: WindowPicker, modifier: Modifier = Modifier) {
    val now = picker.view
    if (now.window == 0L) return Box(modifier)
    val more = (picker.apps?.firstOrNull { it.id == now.app }?.windows?.size ?: 0) > 1
    val view = LocalView.current
    Row(modifier.height(48.dp).clip(RoundedCornerShape(16.dp)).then(if (more) Modifier.clickable { view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP); picker.tap(now.app) } else Modifier)
        .semantics(mergeDescendants = true) { contentDescription = "Showing ${now.title}" + if (more) ". Choose another window" else "" }
        .padding(horizontal = 10.dp), Arrangement.spacedBy(4.dp), Alignment.CenterVertically) {
        Column(Modifier.weight(1f, fill = false)) {
            Text(now.title, color = Deck.ink, fontSize = 14.sp, lineHeight = 17.sp, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (now.detail.isNotEmpty()) Text(now.detail, color = Deck.soft, fontSize = 12.sp, lineHeight = 15.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (more) GlyphIcon(Glyph.Hide, Deck.soft, 18.dp)
    }
}

/** An app's windows, over the controls. */
@Composable
fun BoxScope.WindowList(picker: WindowPicker) {
    val open = picker.list
    // Kept while it slides away.
    var last by remember { mutableStateOf(open) }
    if (open != null) last = open
    if (open != null) BackHandler { picker.closeList() }
    AnimatedVisibility(open != null, Modifier.matchParentSize(), enter = fadeIn(), exit = fadeOut()) {
        Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.5f)).semantics { contentDescription = "Close the list" }.pointerInput(Unit) { detectTapGestures { picker.closeList() } })
    }
    AnimatedVisibility(open != null, Modifier.align(Alignment.BottomCenter), enter = slideInVertically(bouncy()) { it } + fadeIn(), exit = slideOutVertically { it } + fadeOut()) {
        val app = last ?: return@AnimatedVisibility
        Column(Modifier.windowInsetsPadding(WindowInsets.safeDrawing).padding(12.dp).widthIn(max = 520.dp).fillMaxWidth().clip(RoundedCornerShape(26.dp)).background(Deck.top)
            .border(1.dp, Deck.padEdge, RoundedCornerShape(26.dp)).padding(8.dp)) {
            Text("${app.name} windows", Modifier.padding(12.dp, 10.dp, 12.dp, 8.dp).semantics { heading() }, color = Deck.ink, fontSize = 18.sp, fontWeight = FontWeight.SemiBold)
            Column(Modifier.heightIn(max = 340.dp).verticalScroll(rememberScrollState())) {
                app.windows.forEach { window ->
                    val on = window.id == picker.view.window
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(if (on) Deck.key else Color.Transparent).clickable { picker.choose(window) }
                        .heightIn(min = 60.dp).padding(14.dp, 8.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
                        Pane(on)
                        Column(Modifier.weight(1f)) {
                            Text(window.title, color = Deck.ink, fontSize = 16.sp, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            if (window.detail.isNotEmpty()) Text(window.detail, color = Deck.soft, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        (if (on) "Showing" else window.state)?.let { Text(it, color = Deck.soft, fontSize = 13.sp, maxLines = 1) }
                    }
                }
            }
        }
    }
}

/** Over the picture: that something is opening, or why the window can't be seen and what to do about it. */
@Composable
fun BoxScope.WindowStatus(picker: WindowPicker) {
    val opening = picker.opening
    var slow by remember { mutableStateOf(false) }
    LaunchedEffect(opening) { slow = false; if (opening != null) { delay(300); slow = true } }
    AnimatedVisibility(slow && opening != null, Modifier.align(Alignment.TopCenter).padding(12.dp), enter = fadeIn(), exit = fadeOut()) {
        Text("Opening ${opening.orEmpty()}", Modifier.widthIn(max = 420.dp).clip(RoundedCornerShape(18.dp)).background(Deck.top.copy(alpha = 0.92f)).padding(16.dp, 9.dp),
            color = Deck.ink, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
    val now = picker.view
    val problem = now.problem ?: return
    Box(Modifier.matchParentSize().background(Deck.bottom.copy(alpha = 0.86f)).pointerInput(Unit) { detectTapGestures { } }, Alignment.Center) {
        Column(Modifier.padding(20.dp).widthIn(max = 460.dp), Arrangement.spacedBy(14.dp), Alignment.CenterHorizontally) {
            Text(problem, color = Deck.ink, fontSize = 17.sp, fontWeight = FontWeight.Medium, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (now.again) DeckButton("Show it again", true) { picker.again() }
                else DeckButton("Other windows", true) { picker.tap(now.app) }
                DeckButton("Whole screen", false) { picker.whole() }
            }
        }
    }
}
