package com.promptaway.android

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.graphics.SurfaceTexture
import android.view.HapticFeedbackConstants
import android.view.Surface
import android.view.TextureView
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import kotlin.math.hypot
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * The Mac's screen with a keyboard and trackpad below it. Half open on a table, the picture takes the upper half
 * and the deck the lower half, like a small laptop. The connection lives exactly as long as the picture is on screen.
 */
@Composable
fun MacScreen(model: AppModel, fold: androidx.window.layout.FoldingFeature?, close: () -> Unit) {
    val onClose = { close(); model.windows.forget() }
    BackHandler(onBack = onClose)
    val view = LocalView.current
    val density = LocalDensity.current
    var surface by remember { mutableStateOf<Surface?>(null) }
    var stats by remember { mutableStateOf(ScreenStats()) }
    var problem by remember { mutableStateOf<String?>(null) }
    var notice by remember { mutableStateOf<String?>(null) }
    var shape by remember { mutableFloatStateOf(1.54f) }
    var mode by rememberSaveable { mutableStateOf(DeckMode.Keys) }
    var deckShown by rememberSaveable { mutableStateOf(true) }
    var link by remember { mutableStateOf<ScreenLink?>(null) }
    var sound by rememberSaveable { mutableStateOf(model.macSound) }
    val send: (Input) -> Unit = { link?.send(it) }
    val trackpad = remember { Trackpad(density.density) { link?.send(it) } }
    val keys = remember { Keys { link?.send(it) } }
    val windows = model.windows.also { it.send = send }

    // Every pixel for the Mac: the phone's own bars come back with a swipe from the edge.
    DisposableEffect(Unit) {
        val window = view.context.activity()?.window
        val bars = window?.let { WindowCompat.getInsetsController(it, view) }
        bars?.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        bars?.hide(WindowInsetsCompat.Type.systemBars())
        // The panel's fastest refresh rate, so each frame and each pointer move shows sooner.
        val before = window?.attributes?.preferredDisplayModeId ?: 0
        view.display?.let { display ->
            val now = display.mode
            display.supportedModes.filter { it.physicalWidth == now.physicalWidth && it.physicalHeight == now.physicalHeight }.maxByOrNull { it.refreshRate }
                ?.let { fast -> window?.attributes = window.attributes.apply { preferredDisplayModeId = fast.modeId } }
        }
        onDispose {
            bars?.show(WindowInsetsCompat.Type.systemBars())
            window?.attributes = window.attributes.apply { preferredDisplayModeId = before }
        }
    }

    LaunchedEffect(surface) {
        val target = surface ?: return@LaunchedEffect
        // A dropped connection comes back by itself, on a new link. A refusal waits for the person.
        while (true) {
            val made = model.screenLink() ?: return@LaunchedEffect run { problem = "This phone isn’t paired." }
            problem = null
            made.sound = sound
            windows.connecting()
            link = made
            val ended = made.run(target, { w, h -> shape = w.toFloat() / h }, { stats = it }) { row -> if (windows.apps == null && !row.has("apps")) notice = row.optString("notice").ifEmpty { null } else windows.heard(row) }
            link = null
            problem = ended
            if (ended == null || !ended.startsWith("The connection")) break
            delay(1_500)
        }
    }

    LaunchedEffect(windows.note) { if (windows.note != null) { delay(8_000); windows.note = null } }

    var top by remember { mutableFloatStateOf(0f) }
    BoxWithConstraints(Modifier.fillMaxSize().background(Color.Black).onGloballyPositioned { top = it.positionInWindow().y }) {
        // As on a small laptop: the Mac above the fold, the keys or trackpad below it, half open or flat.
        // With the hinge running across the screen the split is exactly on it. Otherwise it's half and half.
        val hinge = fold?.takeIf { it.orientation == androidx.window.layout.FoldingFeature.Orientation.HORIZONTAL }?.bounds
        val deckHeight = when {
            !deckShown -> 0.dp
            mode == DeckMode.Type -> 190.dp
            hinge != null -> with(density) { (maxHeight.toPx() - (hinge.bottom - top)).coerceIn(0f, maxHeight.toPx()).toDp() }
            else -> maxHeight * 0.5f
        }
        // The room a window should fill. It stays the same while typing with the phone's keyboard, so the Mac's window doesn't jump around.
        val room = with(density) {
            val controls = if (!deckShown) 0f else if (hinge != null) (maxHeight.toPx() - (hinge.bottom - top)).coerceIn(0f, maxHeight.toPx()) else maxHeight.toPx() * 0.5f
            PictureArea(maxWidth.value.toInt(), (maxHeight.toPx() - controls).toDp().value.toInt(), maxWidth.toPx().toInt())
        }
        LaunchedEffect(room) { if (windows.view.window != 0L) delay(400); windows.resized(room) }
        val narrow = maxWidth < WIDE_DECK
        Column(Modifier.fillMaxSize().imePadding()) {
            Box(Modifier.weight(1f).fillMaxWidth()) {
                Picture(Modifier.fillMaxSize(), shape, windows.view.window, deckShown, trackpad, send, { surface = it }, problem, notice ?: windows.note, { notice = null; windows.note = null })
                if (problem == null) WindowStatus(windows)
                androidx.compose.animation.AnimatedVisibility(model.mac?.locked == true, Modifier.align(Alignment.BottomCenter), enter = slideInVertically(bouncy()) { it } + fadeIn(), exit = slideOutVertically { it } + fadeOut()) {
                    LockCard(model)
                }
            }
            AnimatedVisibility(deckShown, enter = slideInVertically(bouncy()) { it } + fadeIn(), exit = slideOutVertically { it } + fadeOut()) {
                DeckView(mode, { mode = it }, windows, narrow, send, trackpad, keys, stats, { deckShown = false }, onClose, sound, { sound = it; model.macSound = it; link?.sound = it },
                    Modifier.fillMaxWidth().height(deckHeight).windowInsetsPadding(WindowInsets.safeDrawing.only(androidx.compose.foundation.layout.WindowInsetsSides.Horizontal + androidx.compose.foundation.layout.WindowInsetsSides.Bottom)))
            }
        }
        if (!deckShown) Row(Modifier.align(Alignment.BottomCenter).padding(bottom = 14.dp).clip(RoundedCornerShape(22.dp)).background(Deck.top.copy(alpha = 0.88f))
            .pointerInput(Unit) { awaitEachGesture { awaitFirstDown(); view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK); deckShown = true } }
            .semantics { contentDescription = "Show controls" }.padding(18.dp, 9.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
            GlyphIcon(Glyph.Show, Deck.ink, 18.dp)
            Text("Controls", color = Deck.ink, fontSize = 14.sp, fontWeight = FontWeight.Medium)
        }
        WindowList(windows)
    }
}

/**
 * The picture. With the deck showing: tap clicks there, a long press right-clicks, one finger scrolls like a page,
 * and two fingers zoom and move the picture. With the deck hidden, the whole picture is a trackpad.
 */
@Composable
private fun Picture(modifier: Modifier, shape: Float, shown: Long, deckShown: Boolean, trackpad: Trackpad, send: (Input) -> Unit, onSurface: (Surface?) -> Unit,
                    problem: String?, notice: String?, onNoticeSeen: () -> Unit) {
    val view = LocalView.current
    val density = LocalDensity.current.density
    val scope = rememberCoroutineScope()
    var zoom by remember { mutableFloatStateOf(1f) }
    var pan by remember { mutableStateOf(Offset.Zero) }
    LaunchedEffect(shown) { zoom = 1f; pan = Offset.Zero }
    BoxWithConstraints(modifier.clipToBounds(), Alignment.Center) {
        val box = with(LocalDensity.current) { Offset(maxWidth.toPx(), maxHeight.toPx()) }
        // Where the Mac's screen sits inside this box, before zooming.
        val frame = if (box.x / box.y > shape) Rect(Offset((box.x - box.y * shape) / 2, 0f), androidx.compose.ui.geometry.Size(box.y * shape, box.y))
                    else Rect(Offset(0f, (box.y - box.x / shape) / 2), androidx.compose.ui.geometry.Size(box.x, box.x / shape))
        fun clamp(z: Float, p: Offset) = Offset(p.x.coerceIn(box.x - box.x * z, 0f), p.y.coerceIn(box.y - box.y * z, 0f))
        fun toMac(at: Offset): Offset? {
            val local = (at - pan) / zoom
            val x = (local.x - frame.left) / frame.width; val y = (local.y - frame.top) / frame.height
            return if (x in 0f..1f && y in 0f..1f) Offset(x, y) else null
        }
        var lastTap by remember { mutableStateOf(0L to Offset.Zero) }
        var taps by remember { mutableStateOf(0) }
        Box(Modifier.fillMaxSize().graphicsLayer { scaleX = zoom; scaleY = zoom; translationX = pan.x; translationY = pan.y; transformOrigin = TransformOrigin(0f, 0f) }, Alignment.Center) {
            AndroidView({ context ->
                TextureView(context).apply {
                    keepScreenOn = true
                    surfaceTextureListener = object : TextureView.SurfaceTextureListener {
                        var made: Surface? = null
                        override fun onSurfaceTextureAvailable(texture: SurfaceTexture, width: Int, height: Int) { made = Surface(texture); onSurface(made) }
                        override fun onSurfaceTextureSizeChanged(texture: SurfaceTexture, width: Int, height: Int) {}
                        override fun onSurfaceTextureDestroyed(texture: SurfaceTexture): Boolean { onSurface(null); made?.release(); return true }
                        override fun onSurfaceTextureUpdated(texture: SurfaceTexture) {}
                    }
                }
            }, Modifier.aspectRatio(shape))
        }
        Box(Modifier.fillMaxSize().semantics { contentDescription = "Your Mac’s screen" }.pointerInput(deckShown, frame, shape) {
            if (!deckShown) {
                // The picture is the trackpad.
                awaitEachGesture {
                    val first = awaitFirstDown(requireUnconsumed = false)
                    val ticker = scope.launch { while (true) { delay(50); trackpad.tick(android.os.SystemClock.uptimeMillis()) } }
                    trackpad.down(first.id.value, first.position.x, first.position.y, first.uptimeMillis)
                    try {
                        while (true) {
                            val event = awaitPointerEvent()
                            for (change in event.changes) {
                                when {
                                    change.pressed && !change.previousPressed -> trackpad.down(change.id.value, change.position.x, change.position.y, change.uptimeMillis)
                                    change.pressed -> trackpad.move(change.id.value, change.position.x, change.position.y, change.uptimeMillis)
                                    change.previousPressed -> trackpad.up(change.id.value, change.uptimeMillis)
                                }
                                change.consume()
                            }
                            if (event.changes.none { it.pressed }) break
                        }
                    } finally { ticker.cancel() }
                }
                return@pointerInput
            }
            awaitEachGesture {
                val first = awaitFirstDown(requireUnconsumed = false)
                var last = first.position
                var moved = false; var multi = false; var held = false
                val slop = 8 * density
                val press = scope.launch {
                    delay(500)
                    toMac(first.position)?.let { at -> held = true; send(Input("to", at.x.toDouble(), at.y.toDouble())); send(Input.click(right = true)); view.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS) }
                }
                var end = first.uptimeMillis
                while (true) {
                    val event = awaitPointerEvent()
                    val down = event.changes.filter { it.pressed }
                    end = event.changes.maxOf { it.uptimeMillis }
                    if (down.isEmpty()) break
                    if (down.size >= 2) {
                        multi = true; press.cancel()
                        val change = event.calculateZoom(); val centroid = event.calculateCentroid()
                        val next = (zoom * change).coerceIn(1f, 4f)
                        pan = clamp(next, centroid - (centroid - pan) * (next / zoom) + event.calculatePan())
                        zoom = next
                    } else if (!multi) {
                        val at = down[0].position
                        if (!moved && hypot(at.x - first.position.x, at.y - first.position.y) > slop) { moved = true; press.cancel() }
                        if (moved) {
                            val d = at - last
                            if (zoom > 1.01f) pan = clamp(zoom, pan + d) else send(Input("scroll", d.x / density * 2.2, d.y / density * 2.2))
                        }
                        last = at
                    }
                    event.changes.forEach { it.consume() }
                }
                press.cancel()
                if (!moved && !multi && !held && end - first.uptimeMillis < 450) {
                    toMac(first.position)?.let { at ->
                        val (when_, where) = lastTap
                        taps = if (first.uptimeMillis - when_ < 350 && hypot(where.x - at.x, where.y - at.y) < 0.02f) minOf(taps + 1, 3) else 1
                        lastTap = first.uptimeMillis to at
                        send(Input("to", at.x.toDouble(), at.y.toDouble())); send(Input.click(count = taps))
                        view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
                    }
                }
            }
        })
        if (zoom > 1.01f) Row(Modifier.align(Alignment.TopEnd).padding(10.dp).clip(RoundedCornerShape(18.dp)).background(Deck.top.copy(alpha = 0.85f))
            .pointerInput(Unit) { awaitEachGesture { awaitFirstDown(); zoom = 1f; pan = Offset.Zero } }.padding(12.dp, 7.dp), Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
            GlyphIcon(Glyph.Fit, Deck.ink, 16.dp); Text("Fit", color = Deck.ink, fontSize = 13.sp)
        }
        val message = problem ?: notice
        if (message != null) Text(message, Modifier.align(Alignment.TopCenter).padding(14.dp).widthIn(max = 560.dp).clip(RoundedCornerShape(16.dp))
            .background(Deck.lamp).pointerInput(Unit) { awaitEachGesture { awaitFirstDown(); onNoticeSeen() } }.padding(16.dp, 10.dp),
            color = Deck.onLamp, fontSize = 14.sp)
        else if (problem == null && shape == 1.54f && zoom == 1f) Text("Connecting to your Mac’s screen", Modifier.align(Alignment.Center), color = Deck.soft, fontSize = 14.sp)
    }
}

/** Slides up over the lock screen, as in Nimvo: unlock with a fingerprint, or save the password first. */
@Composable
private fun LockCard(model: AppModel) {
    val activity = LocalView.current.context.activity()
    val scope = rememberCoroutineScope()
    var setting by remember { mutableStateOf(false) }
    var password by remember { mutableStateOf("") }
    var message by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    fun unlock() {
        if (activity == null || busy) return
        busy = true; message = null
        scope.launch { message = model.unlockMac(activity)?.ifEmpty { null }; busy = false }
    }
    Column(Modifier.padding(12.dp).widthIn(max = 460.dp).fillMaxWidth().clip(RoundedCornerShape(26.dp)).background(Deck.top.copy(alpha = 0.94f)).padding(20.dp, 18.dp),
        Arrangement.spacedBy(12.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            GlyphIcon(Glyph.Lock, Deck.lamp, 24.dp)
            Text(if (busy) "Unlocking your Mac" else "Your Mac is locked", color = Deck.ink, fontSize = 18.sp, fontWeight = FontWeight.SemiBold)
        }
        when {
            !model.canUnlock -> Text("Unlocking from here works only through Tailscale, so the password is always encrypted on the way.", color = Deck.soft, fontSize = 14.sp)
            setting -> {
                Text("Type your Mac’s login password once. It’s saved only on this phone, and only your fingerprint or the phone’s PIN can read it back. Your Mac types it only at its lock screen and doesn’t keep it.",
                    color = Deck.soft, fontSize = 14.sp)
                Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Deck.key).padding(16.dp, 13.dp)) {
                    if (password.isEmpty()) Text("Mac password", color = Deck.soft, fontSize = 16.sp)
                    androidx.compose.foundation.text.BasicTextField(password, { password = it }, Modifier.fillMaxWidth().semantics { contentDescription = "Mac password" },
                        textStyle = androidx.compose.ui.text.TextStyle(color = Deck.ink, fontSize = 16.sp), singleLine = true, cursorBrush = androidx.compose.ui.graphics.SolidColor(Deck.lamp),
                        visualTransformation = androidx.compose.ui.text.input.PasswordVisualTransformation(),
                        keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(keyboardType = androidx.compose.ui.text.input.KeyboardType.Password, autoCorrectEnabled = false))
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    DeckButton("Not now", false) { setting = false; password = "" }
                    DeckButton("Save with fingerprint", true, password.isNotEmpty()) {
                        if (activity != null) scope.launch {
                            message = model.savePassword(activity, password)
                            if (message == null) { password = ""; setting = false; unlock() }
                        }
                    }
                }
            }
            model.passwordSaved -> DeckButton(if (busy) "Unlocking" else "Unlock with fingerprint", true, !busy, Modifier.fillMaxWidth()) { unlock() }
            else -> DeckButton("Set up unlocking from this phone", true, modifier = Modifier.fillMaxWidth()) { setting = true }
        }
        message?.let { Text(it, color = Deck.lamp, fontSize = 14.sp) }
        if (!setting) Text("After a restart, someone has to sign in at the Mac once.", color = Deck.soft.copy(alpha = 0.7f), fontSize = 12.sp)
    }
}

@Composable
fun DeckButton(text: String, main: Boolean, enabled: Boolean = true, modifier: Modifier = Modifier, onClick: () -> Unit) =
    Box(modifier.height(48.dp).clip(RoundedCornerShape(24.dp)).background(if (main) Deck.lamp.copy(alpha = if (enabled) 1f else 0.4f) else Deck.key)
        .semantics { contentDescription = text }
        .pointerInput(enabled, onClick) { awaitEachGesture { awaitFirstDown(); if (enabled && waitForUpOrCancellation() != null) onClick() } }
        .padding(horizontal = 20.dp), Alignment.Center) {
        Text(text, color = if (main) Deck.onLamp else Deck.ink, fontSize = 15.sp, fontWeight = FontWeight.Medium)
    }

private fun Context.activity(): Activity? = when (this) { is Activity -> this; is ContextWrapper -> baseContext.activity(); else -> null }
