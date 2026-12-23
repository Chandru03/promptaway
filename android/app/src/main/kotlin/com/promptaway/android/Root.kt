package com.promptaway.android

import android.Manifest
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.res.painterResource
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import androidx.window.layout.FoldingFeature
import kotlinx.coroutines.delay

/** What the hinge asks of the layout. Flat screens and the cover screen are [None]. */
sealed interface Posture {
    data object None : Posture
    /** Half open like a book: keep both panes clear of the hinge. Widths in pixels. */
    data class Book(val left: Int, val gap: Int) : Posture
    /** Half open on a table: read on the upright half, type on the flat half. */
    data class Tabletop(val top: Int) : Posture
}

fun posture(fold: FoldingFeature?): Posture = when {
    fold == null || fold.state != FoldingFeature.State.HALF_OPENED -> Posture.None
    fold.orientation == FoldingFeature.Orientation.VERTICAL -> Posture.Book(fold.bounds.left, fold.bounds.width())
    else -> Posture.Tabletop(fold.bounds.top)
}

@Composable
fun Root(model: AppModel, fold: FoldingFeature?) {
    val snackbar = remember { SnackbarHostState() }
    LaunchedEffect(model) { for (text in model.messages) snackbar.showSnackbar(text) }
    val notify = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { }
    LaunchedEffect(model.askToNotify) { if (model.askToNotify) { model.didAskToNotify(); notify.launch(Manifest.permission.POST_NOTIFICATIONS) } }
    Box(Modifier.fillMaxSize().background(palette.surface)) {
        if (model.pairing == null || model.link != null) PairScreen(model) else if (model.screenOpen) MacScreen(model, posture(fold)) { model.screenOpen = false } else Panes(model, posture(fold))
        SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter).windowInsetsPadding(WindowInsets.safeDrawing).padding(bottom = 72.dp))
    }
}

@Composable
private fun Panes(model: AppModel, posture: Posture) = Column(Modifier.fillMaxSize()) {
    val offline = offlineShown(model)
    AnimatedVisibility(offline) { OfflineBanner(model) }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val sides = WindowInsets.safeDrawing.only(if (offline) WindowInsetsSides.Horizontal + WindowInsetsSides.Bottom else WindowInsetsSides.Horizontal + WindowInsetsSides.Vertical)
        val open = model.openId
        val density = LocalDensity.current
        // The cover screen is 475 dp wide. The inner screen is 932 dp, or 704 dp when turned.
        val two = maxWidth >= 680.dp && !(posture is Posture.Tabletop && open != null)
        if (two) {
            val book = posture as? Posture.Book
            val list = if (book != null) with(density) { book.left.toDp() } else if (maxWidth >= 840.dp) 344.dp else 296.dp
            Row(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing.only(if (offline) WindowInsetsSides.Bottom else WindowInsetsSides.Vertical))) {
                // Half open like a book, each side of the hinge keeps its own pane.
                val hidden = model.listHidden && book == null
                val shown by animateDpAsState(if (hidden) 0.dp else list, spring(stiffness = Spring.StiffnessMediumLow), label = "list")
                // The list keeps its full width and slides out, so its text never rewraps on the way.
                if (shown > 0.dp) Box(Modifier.width(shown).fillMaxHeight().clipToBounds()) {
                    Home(model, Modifier.wrapContentWidth(Alignment.End, unbounded = true).width(list).fillMaxHeight().windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Start)),
                        twoPane = true, onHide = if (book == null) ({ model.hideList(true) }) else null)
                }
                if (book != null) Spacer(Modifier.width(with(density) { book.gap.toDp() }))
                val edges = if (hidden) WindowInsetsSides.Horizontal else WindowInsetsSides.End
                Box(Modifier.weight(1f).fillMaxHeight().windowInsetsPadding(WindowInsets.safeDrawing.only(edges)), Alignment.TopCenter) {
                    if (open == null) Inbox(model) else Chat(model, open, onBack = null, Modifier.padding(start = if (hidden) 56.dp else 0.dp))
                    if (hidden) ShowList(model, Modifier.align(Alignment.TopStart).padding(8.dp, 8.dp))
                }
            }
        } else {
            BackHandler(open != null) { model.open(null) }
            AnimatedContent(open, Modifier.fillMaxSize(), label = "pane", contentKey = { it != null }, transitionSpec = {
                val way = if (targetState != null) 1 else -1
                (slideInHorizontally(bouncy()) { way * it / 5 } + fadeIn()) togetherWith (slideOutHorizontally { -way * it / 8 } + fadeOut())
            }) { id ->
                if (id == null) Home(model, Modifier.fillMaxSize().windowInsetsPadding(sides), twoPane = false)
                else Chat(model, id, onBack = { model.open(null) }, Modifier.windowInsetsPadding(sides), (posture as? Posture.Tabletop)?.top)
            }
        }
    }
}

/** Brings the list back. A lamp dot says that a session you can't see is waiting for you. */
@Composable
private fun ShowList(model: AppModel, modifier: Modifier) = Box(modifier) {
    val waiting = model.mac?.sessions.orEmpty().any { it.id != model.openId && (it.status == Status.NeedsYou || it.status == Status.WaitingAtMac) }
    IconButton({ model.hideList(false) }) { Icon(painterResource(R.drawable.panel), if (waiting) "Show sessions. One needs you" else "Show sessions") }
    if (waiting) Box(Modifier.align(Alignment.TopEnd).padding(7.dp).size(11.dp).clip(CircleShape).background(palette.lamp))
}

/** Waits a moment, so a quick reconnect when the app opens doesn't flash a warning. */
@Composable
private fun offlineShown(model: AppModel): Boolean {
    var shown by remember { mutableStateOf(false) }
    LaunchedEffect(model.online) { if (model.online) shown = false else { delay(2_000); shown = true } }
    return shown
}

@Composable
private fun OfflineBanner(model: AppModel) {
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { }
    val waiting = model.unsent.count { it.failed == null }
    Row(Modifier.fillMaxWidth().background(palette.lampTint).windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal)).padding(20.dp, 10.dp),
        Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        val text = if (model.needsNetworkPermission) "Android is blocking your local network, so this phone can’t reach your Mac." else
            "Can’t reach your Mac. Retrying." + when (waiting) { 0 -> ""; 1 -> " Your prompt is saved and will send when it’s back."; else -> " $waiting prompts are saved and will send when it’s back." }
        Text(text, Modifier.weight(1f), color = palette.onLamp)
        if (model.needsNetworkPermission) Pill("Allow", tone = Tone.Lamp) { ask.launch(Manifest.permission.ACCESS_LOCAL_NETWORK) }
    }
}
