package com.promptaway.android

import android.view.HapticFeedbackConstants
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import android.content.Intent
import android.speech.RecognizerIntent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.ui.platform.LocalContext
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * The deck under the Mac's screen. Always dark, whatever the phone's theme, so the screen above it stays the brightest thing.
 * A key lights lamp-yellow while it's pressed, like a pane of the window in Promptaway's icon, then fades back.
 */
object Deck {
    val top = Color(0xFF141A36)
    val bottom = Color(0xFF0A0D1E)
    val key = Color(0xFF2B335C)
    val keyDim = Color(0xFF232A4F)
    val plate = Color(0xFF1B2144)
    val plateLow = Color(0xFF151A37)
    val edge = Color(0x1AFFFFFF)
    val ink = Color(0xFFE8EBFA)
    val soft = Color(0xFF8E97C2)
    val modOn = Color(0xFF3A4C8C)
    val onMod = Color(0xFFE2E7FF)
    val lamp = Color(0xFFFFC247)
    val onLamp = Color(0xFF3D2A00)
    val pad = Color(0xFF151B39)
    val padEdge = Color(0xFF2A3360)
    val glow = Color(0xFFB6C4FF)
}

enum class DeckMode { Keys, Trackpad, Type }

/** From this width the window buttons fit beside the others. Below it they get a row of their own. */
val WIDE_DECK = 860.dp

@Composable
fun DeckView(mode: DeckMode, onMode: (DeckMode) -> Unit, windows: WindowPicker, narrow: Boolean, send: (Input) -> Unit, trackpad: Trackpad, keys: Keys, stats: ScreenStats,
             onHide: () -> Unit, onClose: () -> Unit, sound: Boolean = true, onSound: (Boolean) -> Unit = {}, modifier: Modifier = Modifier) {
    var more by remember { mutableStateOf(false) }
    // The phone's own voice typing: what you say is typed on the Mac, in any language the phone understands.
    val voice = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        result.data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()?.let { send(Input("text", s = it)) }
    }
    val context = LocalContext.current
    fun speak() {
        val ask = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(RecognizerIntent.EXTRA_PROMPT, "Speak, and it’s typed on your Mac")
        if (ask.resolveActivity(context.packageManager) != null) voice.launch(ask) else onMode(DeckMode.Type)
    }
    Column(modifier.background(Brush.verticalGradient(listOf(Deck.top, Deck.bottom))).padding(horizontal = 8.dp).padding(top = 2.dp, bottom = 8.dp)) {
        Toolbar(mode, onMode, windows, narrow, send, more, { more = !more }, ::speak)
        // Not while the phone's own keyboard takes half of the cover screen.
        if (narrow && windows.apps != null && mode != DeckMode.Type) Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(4.dp), Alignment.CenterVertically) {
            SourceSwitch(windows)
            WindowName(windows, Modifier.weight(1f))
        }
        Box(Modifier.weight(1f).fillMaxWidth()) {
            when (mode) {
                DeckMode.Keys -> Keyboard(keys, Modifier.fillMaxSize())
                DeckMode.Trackpad -> TrackpadView(trackpad, send, Modifier.fillMaxSize())
                DeckMode.Type -> TypeBar(narrow, send, { onMode(DeckMode.Keys) }, Modifier.fillMaxWidth().align(Alignment.TopCenter))
            }
            if (more) MorePanel(send, stats, { more = false }, onHide, onClose, sound, onSound, Modifier.align(Alignment.TopEnd))
        }
    }
}

// Toolbar: modes on the left, the voice button in the middle, Return and app switching on the right, as on Nimvo.

@Composable
private fun Toolbar(mode: DeckMode, onMode: (DeckMode) -> Unit, windows: WindowPicker, narrow: Boolean, send: (Input) -> Unit, more: Boolean, onMore: () -> Unit, onVoice: () -> Unit) {
    Box(Modifier.fillMaxWidth().height(54.dp)) {
        Row(Modifier.align(Alignment.CenterStart), Arrangement.spacedBy(2.dp), Alignment.CenterVertically) {
            Bare(Glyph.Keyboard, "Keyboard", mode == DeckMode.Keys) { onMode(DeckMode.Keys) }
            Bare(Glyph.Trackpad, "Trackpad", mode == DeckMode.Trackpad) { onMode(DeckMode.Trackpad) }
            Bare(null, "Type with this phone’s keyboard", mode == DeckMode.Type, text = "Aa") { onMode(if (mode == DeckMode.Type) DeckMode.Keys else DeckMode.Type) }
            if (!narrow && windows.apps != null) SourceSwitch(windows, Modifier.padding(start = 10.dp))
        }
        Lit({ Modifier.size(46.dp).clip(CircleShape) }, Deck.ink, "Speak to type", Modifier.align(Alignment.Center), onVoice) { front -> GlyphIcon(Glyph.Mic, { lerp(Deck.bottom, Deck.onLamp, front()) }, 24.dp) }
        Row(Modifier.align(Alignment.CenterEnd), Arrangement.spacedBy(2.dp), Alignment.CenterVertically) {
            if (!narrow) WindowName(windows, Modifier.widthIn(max = 250.dp))
            // While one window shows, the Mac brings it back before each key, so ⌘ tab would lead nowhere.
            Bare(Glyph.Apps, if (windows.view.window == 0L) "Switch apps" else "Switch windows") { if (windows.view.window == 0L) send(Input.key(48, "cmd")) else windows.tap(windows.view.app) }
            Bare(Glyph.Return, "Return") { send(Input.key(36)) }
            Bare(Glyph.More, "More", more, onClick = onMore)
        }
    }
}

/** A button that lights lamp-yellow while pressed, like a key. [shape] gives its size and clip. */
@Composable
private fun Lit(shape: () -> Modifier, back: Color, name: String, modifier: Modifier = Modifier, onClick: () -> Unit, content: @Composable (front: () -> Float) -> Unit) {
    val view = LocalView.current
    val scope = rememberCoroutineScope()
    val light = remember { Animatable(0f) }
    Box(modifier.then(shape()).drawBehind { drawRect(lerp(back, Deck.lamp, light.value)) }
        .semantics { contentDescription = name; role = Role.Button }
        .pointerInput(onClick) {
            awaitEachGesture {
                awaitFirstDown()
                scope.launch(start = CoroutineStart.UNDISPATCHED) { light.snapTo(1f) }
                view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                val up = waitForUpOrCancellation()
                scope.launch { light.animateTo(0f, tween(300, easing = FastOutSlowInEasing)) }
                if (up != null) onClick()
            }
        }, Alignment.Center) { content { light.value } }
}

/** A toolbar icon with no plate, as on Nimvo. A chosen mode sits on a soft dusk circle. */
@Composable
private fun Bare(glyph: Glyph?, name: String, on: Boolean = false, text: String? = null, onClick: () -> Unit) =
    Lit({ Modifier.size(44.dp).clip(CircleShape) }, if (on) Deck.modOn else Color.Transparent, name, onClick = onClick) { light ->
        val front = { lerp(if (on) Deck.onMod else Deck.ink, Deck.onLamp, light()) }
        if (glyph != null) GlyphIcon(glyph, front, 22.dp) else BasicText(text!!, style = TextStyle(fontSize = 16.sp, fontWeight = FontWeight.SemiBold, fontFamily = Sans), color = front)
    }

/** Everything else, out of the way until needed. */
@Composable
private fun MorePanel(send: (Input) -> Unit, stats: ScreenStats, onDone: () -> Unit, onHide: () -> Unit, onClose: () -> Unit, sound: Boolean, onSound: (Boolean) -> Unit, modifier: Modifier) {
    Column(modifier.padding(top = 4.dp).widthIn(max = 380.dp).clip(RoundedCornerShape(24.dp)).background(Deck.top).border(1.dp, Deck.padEdge, RoundedCornerShape(24.dp)).padding(14.dp),
        Arrangement.spacedBy(8.dp)) {
        fun act(input: Input) = { send(input); onDone() }
        Row(Modifier.horizontalScroll(rememberScrollState()), Arrangement.spacedBy(6.dp)) {
            Chip("esc", "Escape", onClick = act(Input.key(53)))
            Chip(null, "Spotlight", glyph = Glyph.Search, onClick = act(Input.key(49, "cmd")))
            Chip(null, "Mission Control", glyph = Glyph.Mission, onClick = act(Input.key(126, "ctrl")))
            Chip(null, "Lock screen", glyph = Glyph.Lock, onClick = act(Input.key(12, "cmd", "ctrl")))
        }
        Row(Modifier.horizontalScroll(rememberScrollState()), Arrangement.spacedBy(6.dp)) {
            Chip("⌘ C", "Copy", onClick = act(Input.key(8, "cmd")))
            Chip("⌘ V", "Paste", onClick = act(Input.key(9, "cmd")))
            Chip("⌘ Z", "Undo", onClick = act(Input.key(6, "cmd")))
            Chip("⌘ W", "Close window", onClick = act(Input.key(13, "cmd")))
        }
        Row(Modifier.horizontalScroll(rememberScrollState()), Arrangement.spacedBy(6.dp)) {
            Chip(if (sound) "Mac sound on" else "Mac sound off", "Mac sound", on = sound, glyph = if (sound) Glyph.VolumeUp else Glyph.Mute) { onSound(!sound) }
            Chip("Hide controls", "Hide controls") { onDone(); onHide() }
            Chip("Close", "Close Mac screen") { onDone(); onClose() }
        }
        if (stats.fps > 0) Text("${stats.fps} frames a second · ${stats.delay.coerceAtLeast(0)} ms · ${"%.1f".format(stats.kbps / 1000.0)} Mbit/s",
            Modifier.padding(start = 4.dp), color = Deck.soft, fontSize = 12.sp)
    }
}

/** A labelled button in the panel. It lights like a key, so everything on the deck feels the same under a finger. */
@Composable
private fun Chip(text: String?, name: String, on: Boolean = false, glyph: Glyph? = null, onClick: () -> Unit) =
    Lit({ Modifier.height(40.dp).clip(RoundedCornerShape(20.dp)) }, if (on) Deck.modOn else Deck.key, name, onClick = onClick) { light ->
        val front = { lerp(if (on) Deck.onMod else Deck.ink, Deck.onLamp, light()) }
        Box(Modifier.padding(horizontal = if (text == null) 11.dp else 14.dp)) {
            if (glyph != null) GlyphIcon(glyph, front, 20.dp) else BasicText(text!!, style = TextStyle(fontSize = 14.sp, fontWeight = FontWeight.Medium, fontFamily = Sans), color = front, maxLines = 1)
        }
    }

// Keyboard

/**
 * The keys sit on one rounded plate, like a MacBook's keyboard deck. On a wide screen it's the full Mac keyboard.
 * On the cover screen it's a phone-sized one with bigger keys, and a 123 key for numbers and symbols.
 */
@Composable
private fun Keyboard(keys: Keys, modifier: Modifier) = BoxWithConstraints(modifier.padding(top = 2.dp)) {
    val compact = maxWidth < 560.dp
    var symbols by remember { mutableStateOf(false) }
    Box(Modifier.fillMaxSize().clip(RoundedCornerShape(22.dp)).background(Brush.verticalGradient(listOf(Deck.plate, Deck.plateLow)))
        .border(1.dp, Deck.edge, RoundedCornerShape(22.dp)).padding(7.dp)) {
        BoxWithConstraints(Modifier.fillMaxSize()) {
            val gap = if (compact) 6.dp else 5.dp
            if (compact) {
                val rows = if (symbols) MacLayout.compactSymbols else MacLayout.compactLetters
                val unit = (maxWidth - gap * 10) / 11f
                val rowHeight = ((maxHeight - gap * 3) / 4f).coerceIn(36.dp, 72.dp)
                Column(Modifier.fillMaxSize(), Arrangement.spacedBy(gap, Alignment.CenterVertically)) {
                    rows.forEach { row ->
                        Row(Modifier.height(rowHeight), Arrangement.spacedBy(gap)) {
                            row.forEach { KeyCap(it, keys, true, Modifier.width(unit * it.width + gap * (it.width - 1)).fillMaxHeight()) { symbols = !symbols } }
                        }
                    }
                }
            } else {
                val unit = (maxWidth - gap * 14) / 14.5f
                // Five full rows and a short one for the function keys, sized to whatever room the deck has.
                val rowHeight = ((maxHeight - gap * 5) / 5.55f).coerceIn(30.dp, 68.dp)
                val fnHeight = rowHeight * 0.55f
                val narrow = unit * 1.5f < 58.dp
                Column(Modifier.fillMaxSize(), Arrangement.spacedBy(gap, Alignment.CenterVertically)) {
                    Row(Modifier.height(fnHeight), Arrangement.spacedBy(gap)) { MacLayout.function.forEach { KeyCap(it, keys, narrow, Modifier.width(unit * it.width + gap * (it.width - 1)).fillMaxHeight()) } }
                    MacLayout.rows.forEach { row ->
                        Row(Modifier.height(rowHeight), Arrangement.spacedBy(gap)) { row.forEach { KeyCap(it, keys, narrow, Modifier.width(unit * it.width + gap * (it.width - 1)).fillMaxHeight()) } }
                    }
                    Row(Modifier.height(rowHeight), Arrangement.spacedBy(gap)) {
                        MacLayout.bottom.forEach { KeyCap(it, keys, narrow, Modifier.width(unit * it.width + gap * (it.width - 1)).fillMaxHeight()) }
                        KeyCap(MacLayout.left, keys, narrow, Modifier.width(unit).fillMaxHeight(0.5f).align(Alignment.Bottom))
                        Column(Modifier.width(unit).fillMaxHeight(), Arrangement.spacedBy(2.dp)) {
                            KeyCap(MacLayout.up, keys, narrow, Modifier.fillMaxWidth().weight(1f))
                            KeyCap(MacLayout.down, keys, narrow, Modifier.fillMaxWidth().weight(1f))
                        }
                        KeyCap(MacLayout.right, keys, narrow, Modifier.width(unit).fillMaxHeight(0.5f).align(Alignment.Bottom))
                    }
                }
            }
        }
    }
}

/**
 * One key. Pressing it changes nothing but this key's own drawing: the light is read only while drawing,
 * so a keystroke never recomposes or re-lays-out the keyboard, and the first frame after the touch already shows it.
 */
@Composable
private fun KeyCap(def: KeyDef, keys: Keys, narrow: Boolean, modifier: Modifier, onLayer: () -> Unit = {}) {
    val view = LocalView.current
    val scope = rememberCoroutineScope()
    val light = remember { Animatable(0f) }
    val on = (def.mod != null && keys.isOn(def.mod)) || (def.caps && keys.caps)
    val lockedOn = (def.mod != null && def.mod in keys.locked) || (def.caps && keys.caps)
    val base = if (on) Deck.modOn else if (def.bare) Color.Transparent else if (def.small || def.layer) Deck.keyDim else Deck.key
    val ink = if (on) Deck.onMod else Deck.ink
    val front = { lerp(ink, Deck.onLamp, light.value) }
    val name = when { def.glyph != null -> def.glyph.name; def.label == " " -> "space"; else -> def.label }
    Box(modifier
        .drawBehind {
            val v = light.value
            val corner = CornerRadius((8 - 3 * v).dp.toPx())
            drawRoundRect(lerp(base, Deck.lamp, v), cornerRadius = corner)
            if (!def.bare || v > 0f) drawRoundRect(Brush.verticalGradient(listOf(Deck.edge, Color.Transparent)), cornerRadius = corner, style = Stroke(1.dp.toPx()))
        }
        .semantics { contentDescription = name; role = Role.Button }
        .pointerInput(def) {
            awaitEachGesture {
                awaitFirstDown(requireUnconsumed = false)
                // The key goes out before anything is drawn, and the light starts in this very frame.
                when {
                    def.mod != null -> keys.modDown(def.mod)
                    def.caps -> keys.toggleCaps()
                    def.layer -> onLayer()
                    else -> keys.press(def)
                }
                scope.launch(start = CoroutineStart.UNDISPATCHED) { light.snapTo(1f) }
                view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                // Held down, delete, space and the arrows repeat, as on the Mac.
                val repeater: Job? = if (def.repeats) scope.launch { delay(380); while (isActive) { keys.press(def); delay(40) } } else null
                waitForUpOrCancellation()
                repeater?.cancel()
                if (def.mod != null) keys.modUp(def.mod, System.currentTimeMillis())
                scope.launch { light.animateTo(0f, tween(300, easing = FastOutSlowInEasing)) }
            }
        }, Alignment.Center) {
        when {
            def.glyph != null -> GlyphIcon(def.glyph, front, 18.dp)
            def.upper != null && !def.label[0].isLetter() -> Column(horizontalAlignment = Alignment.CenterHorizontally) {
                val shifted = keys.shifted
                BasicText(def.upper, style = TextStyle(fontSize = 11.sp, lineHeight = 12.sp, fontFamily = Sans), color = { front().copy(alpha = if (shifted) 1f else 0.6f) })
                BasicText(def.label, style = TextStyle(fontSize = 16.sp, lineHeight = 17.sp, fontWeight = FontWeight.Medium, fontFamily = Sans), color = { front().copy(alpha = if (shifted) 0.6f else 1f) })
            }
            // On the cover screen the long names shrink rather than get cut.
            def.small -> BasicText(if (narrow && def.label == "caps lock") "caps" else def.label, Modifier.align(Alignment.BottomStart).padding(if (narrow) 4.dp else 7.dp, 5.dp),
                style = TextStyle(fontSize = if (narrow) 9.sp else 11.sp, fontFamily = Sans), maxLines = 1, softWrap = false, color = front)
            def.label == " " -> Unit
            // Capital letters, as printed on a Mac's keys. What's typed still follows shift and caps lock.
            else -> BasicText(def.label.uppercase(),
                style = TextStyle(fontSize = if (def.mod != null || def.label.length > 1) 17.sp else 19.sp, fontWeight = FontWeight.Medium, textAlign = TextAlign.Center, fontFamily = Sans), color = front)
        }
        if (lockedOn) Box(Modifier.align(Alignment.TopEnd).padding(6.dp).size(5.dp).clip(CircleShape).background(Deck.lamp))
    }
}

// Trackpad

@Composable
private fun TrackpadView(trackpad: Trackpad, send: (Input) -> Unit, modifier: Modifier) {
    val view = LocalView.current
    val scope = rememberCoroutineScope()
    val touches = remember { mutableStateListOf<Offset>() }
    var locked by remember { mutableStateOf(trackpad.locked) }
    var glide by remember { mutableStateOf<Job?>(null) }
    LaunchedEffect(trackpad) {
        trackpad.onFeel = {
            view.performHapticFeedback(when (it) { Trackpad.Feel.Tap -> HapticFeedbackConstants.CLOCK_TICK; Trackpad.Feel.Hold -> HapticFeedbackConstants.LONG_PRESS; Trackpad.Feel.Swipe -> HapticFeedbackConstants.CONFIRM })
            locked = trackpad.locked
        }
        // After a quick two-finger scroll the page glides on and slows, as on a Mac.
        trackpad.onFling = { vx, vy ->
            glide?.cancel()
            glide = scope.launch {
                var x = vx; var y = vy
                while (isActive && (kotlin.math.abs(x) + kotlin.math.abs(y)) > 0.03) { send(Input("scroll", x * 16, y * 16)); x *= 0.92; y *= 0.92; delay(16) }
            }
        }
    }
    Row(modifier, Arrangement.spacedBy(8.dp)) {
        Box(Modifier.weight(1f).fillMaxHeight().clip(RoundedCornerShape(22.dp)).background(Deck.pad).border(1.dp, Deck.padEdge, RoundedCornerShape(22.dp))
            .semantics { contentDescription = "Trackpad" }
            .pointerInput(trackpad) {
                awaitEachGesture {
                    val first = awaitFirstDown(requireUnconsumed = false)
                    glide?.cancel()
                    val ticker = scope.launch { while (isActive) { delay(50); trackpad.tick(android.os.SystemClock.uptimeMillis()); locked = trackpad.locked } }
                    trackpad.down(first.id.value, first.position.x, first.position.y, first.uptimeMillis)
                    touches.clear(); touches.add(first.position)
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
                            touches.clear(); event.changes.filter { it.pressed }.forEach { touches.add(it.position) }
                            if (event.changes.none { it.pressed }) break
                        }
                    } finally { ticker.cancel(); touches.clear(); locked = trackpad.locked }
                }
            }) {
            // A soft light under each finger, drawn only while touching.
            Canvas(Modifier.fillMaxSize()) {
                touches.forEach { at ->
                    drawCircle(Brush.radialGradient(listOf(Deck.glow.copy(alpha = 0.32f), Color.Transparent), at, 70.dp.toPx()), 70.dp.toPx(), at)
                }
            }
            if (touches.isEmpty() && !locked) Text("Two fingers scroll · tap with two to right-click · three fingers swipe", Modifier.align(Alignment.BottomCenter).padding(10.dp),
                color = Deck.soft.copy(alpha = 0.55f), fontSize = 11.sp, textAlign = TextAlign.Center)
            if (locked) Text("Holding. Tap to let go", Modifier.align(Alignment.TopCenter).padding(10.dp).clip(RoundedCornerShape(14.dp)).background(Deck.lamp).padding(12.dp, 6.dp),
                color = Deck.onLamp, fontSize = 13.sp, fontWeight = FontWeight.Medium)
        }
        ScrollRail(send, Modifier.width(38.dp).fillMaxHeight())
    }
}

/** A slim strip at the edge for scrolling with one thumb. Its ridges move with the finger. */
@Composable
private fun ScrollRail(send: (Input) -> Unit, modifier: Modifier) {
    var shift by remember { mutableStateOf(0f) }
    var touching by remember { mutableStateOf(false) }
    val density = LocalDensity.current.density
    Box(modifier.clip(RoundedCornerShape(19.dp)).background(if (touching) Deck.key else Deck.pad).border(1.dp, Deck.padEdge, RoundedCornerShape(19.dp))
        .semantics { contentDescription = "Scroll" }
        .pointerInput(Unit) {
            awaitEachGesture {
                var last = awaitFirstDown().position
                touching = true
                while (true) {
                    val change = awaitPointerEvent().changes.firstOrNull() ?: break
                    if (!change.pressed) break
                    val dy = change.position.y - last.y
                    last = change.position
                    shift += dy
                    send(Input("scroll", 0.0, dy / density * 3.0))
                    change.consume()
                }
                touching = false
            }
        }) {
        Canvas(Modifier.fillMaxSize().padding(vertical = 14.dp)) {
            val step = 9.dp.toPx()
            val offset = ((shift % step) + step) % step
            var y = offset
            while (y < size.height) {
                val fade = 1f - kotlin.math.abs(y / size.height - 0.5f) * 1.6f
                drawLine(Deck.soft.copy(alpha = 0.35f * fade.coerceIn(0f, 1f)), Offset(size.width * 0.3f, y), Offset(size.width * 0.7f, y), 1.5.dp.toPx(), StrokeCap.Round)
                y += step
            }
        }
    }
}

// Typing with the phone's own keyboard: any language, suggestions and voice typing.

@Composable
private fun TypeBar(narrow: Boolean, send: (Input) -> Unit, onDone: () -> Unit, modifier: Modifier) {
    var text by remember { mutableStateOf("") }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    fun type(enter: Boolean) {
        if (text.isNotEmpty()) send(Input("text", s = text))
        if (enter) send(Input.key(36))
        text = ""
    }
    Column(modifier, Arrangement.spacedBy(8.dp)) {
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
            Box(Modifier.weight(1f).clip(RoundedCornerShape(22.dp)).background(Deck.key).padding(18.dp, 13.dp)) {
                if (text.isEmpty()) Text("Type here, then send it to the Mac", color = Deck.soft, fontSize = 16.sp)
                BasicTextField(text, { text = it }, Modifier.fillMaxWidth().focusRequester(focus).semantics { contentDescription = "Text for the Mac" },
                    textStyle = TextStyle(color = Deck.ink, fontSize = 16.sp, fontFamily = Sans), cursorBrush = SolidColor(Deck.lamp), maxLines = 4,
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send), keyboardActions = KeyboardActions(onSend = { type(false) }))
            }
            Chip("Type", "Type it on the Mac") { type(false) }
            Chip("↵", "Type it and press Return") { type(true) }
        }
        Text(if (narrow) "Nothing is sent until you tap Type." else "Uses this phone’s keyboard, so other languages, suggestions and voice typing work. Nothing is sent until you tap Type.",
            Modifier.padding(horizontal = 8.dp), color = Deck.soft, fontSize = 12.sp)
        Row(Modifier.padding(horizontal = 4.dp), Arrangement.spacedBy(6.dp)) {
            Chip("delete", "Delete") { send(Input.key(51)) }
            Chip("tab", "Tab") { send(Input.key(48)) }
            Chip("Mac keys", "Back to the Mac keyboard", onClick = onDone)
        }
    }
}

// Glyphs, drawn rather than loaded, so they share one stroke and cost nothing to keep.

@Composable
fun GlyphIcon(glyph: Glyph, color: Color, size: Dp, modifier: Modifier = Modifier) = Canvas(modifier.size(size)) { draw(glyph, color) }

@Composable
fun GlyphIcon(glyph: Glyph, color: () -> Color, size: Dp, modifier: Modifier = Modifier) = Canvas(modifier.size(size)) { draw(glyph, color()) }

private fun DrawScope.draw(glyph: Glyph, color: Color) {
    val u = size.minDimension / 24f
    val line = Stroke(1.8f * u, cap = StrokeCap.Round, join = StrokeJoin.Round)
    fun p(x: Float, y: Float) = Offset(x * u, y * u)
    fun path(vararg points: Pair<Float, Float>, close: Boolean = false) = Path().apply {
        points.forEachIndexed { i, (x, y) -> if (i == 0) moveTo(x * u, y * u) else lineTo(x * u, y * u) }
        if (close) close()
    }
    fun rect(x: Float, y: Float, w: Float, h: Float, r: Float, fill: Boolean = false) =
        if (fill) drawRoundRect(color, p(x, y), Size(w * u, h * u), CornerRadius(r * u)) else drawRoundRect(color, p(x, y), Size(w * u, h * u), CornerRadius(r * u), style = line)
    fun sun(rays: Float) {
        drawCircle(color, 3.6f * u, p(12f, 12f), style = line)
        for (i in 0 until 8) {
            val a = Math.toRadians(i * 45.0)
            val c = kotlin.math.cos(a).toFloat(); val s = kotlin.math.sin(a).toFloat()
            drawLine(color, p(12 + c * 6.6f, 12 + s * 6.6f), p(12 + c * (6.6f + rays), 12 + s * (6.6f + rays)), line.width, StrokeCap.Round)
        }
    }
    fun speaker() = drawPath(path(4f to 9.5f, 7.5f to 9.5f, 12f to 5.5f, 12f to 18.5f, 7.5f to 14.5f, 4f to 14.5f, close = true), color, style = line)
    when (glyph) {
        Glyph.Keyboard -> { rect(2.5f, 6f, 19f, 12f, 3f); for (x in listOf(6.5f, 10f, 13.5f, 17f)) drawCircle(color, 0.9f * u, p(x, 10f)); drawLine(color, p(8f, 14.2f), p(16f, 14.2f), line.width, StrokeCap.Round) }
        Glyph.Trackpad -> { rect(3f, 5f, 18f, 14f, 3.5f); drawLine(color, p(3.5f, 15f), p(20.5f, 15f), line.width * 0.8f, StrokeCap.Round); drawLine(color, p(12f, 15f), p(12f, 18.5f), line.width * 0.8f, StrokeCap.Round) }
        Glyph.Search -> { drawCircle(color, 5.6f * u, p(10.5f, 10.5f), style = line); drawLine(color, p(14.7f, 14.7f), p(19.5f, 19.5f), line.width, StrokeCap.Round) }
        Glyph.Mission -> { rect(3f, 4.5f, 8f, 6f, 1.6f); rect(13f, 4.5f, 8f, 6f, 1.6f); rect(3f, 13.5f, 18f, 6f, 1.6f) }
        Glyph.Apps -> { for (x in listOf(5f, 12f, 19f)) for (y in listOf(5f, 12f, 19f)) drawCircle(color, 1.6f * u, p(x, y)) }
        Glyph.BrightDown -> sun(1.4f)
        Glyph.BrightUp -> sun(3f)
        Glyph.Previous -> { drawPath(path(12f to 7f, 6f to 12f, 12f to 17f, close = true), color); drawPath(path(19f to 7f, 13f to 12f, 19f to 17f, close = true), color) }
        Glyph.Next -> { drawPath(path(5f to 7f, 11f to 12f, 5f to 17f, close = true), color); drawPath(path(12f to 7f, 18f to 12f, 12f to 17f, close = true), color) }
        Glyph.Play -> { drawPath(path(5f to 6.5f, 12f to 12f, 5f to 17.5f, close = true), color); rect(14f, 7f, 2.2f, 10f, 1f, fill = true); rect(18f, 7f, 2.2f, 10f, 1f, fill = true) }
        Glyph.Mute -> { speaker(); drawLine(color, p(15f, 9.5f), p(20f, 14.5f), line.width, StrokeCap.Round); drawLine(color, p(20f, 9.5f), p(15f, 14.5f), line.width, StrokeCap.Round) }
        Glyph.VolumeDown -> { speaker(); drawArc(color, -50f, 100f, false, p(11f, 8.5f), Size(6f * u, 7f * u), style = line) }
        Glyph.VolumeUp -> { speaker(); drawArc(color, -50f, 100f, false, p(11f, 8.5f), Size(6f * u, 7f * u), style = line); drawArc(color, -55f, 110f, false, p(11f, 5.5f), Size(10f * u, 13f * u), style = line) }
        Glyph.Hide -> drawPath(path(6f to 9.5f, 12f to 15.5f, 18f to 9.5f), color, style = line)
        Glyph.Show -> drawPath(path(6f to 14.5f, 12f to 8.5f, 18f to 14.5f), color, style = line)
        Glyph.Close -> { drawLine(color, p(7f, 7f), p(17f, 17f), line.width, StrokeCap.Round); drawLine(color, p(17f, 7f), p(7f, 17f), line.width, StrokeCap.Round) }
        Glyph.Fit -> { drawPath(path(4f to 9f, 4f to 4f, 9f to 4f), color, style = line); drawPath(path(15f to 4f, 20f to 4f, 20f to 9f), color, style = line)
            drawPath(path(20f to 15f, 20f to 20f, 15f to 20f), color, style = line); drawPath(path(9f to 20f, 4f to 20f, 4f to 15f), color, style = line) }
        Glyph.Mic -> { rect(9f, 3.5f, 6f, 11f, 3f, fill = true); drawArc(color, 0f, 180f, false, p(5.5f, 7f), Size(13f * u, 11f * u), style = line); drawLine(color, p(12f, 18f), p(12f, 21f), line.width, StrokeCap.Round) }
        Glyph.Return -> { drawPath(path(19f to 5f, 19f to 13f, 6f to 13f), color, style = line); drawPath(path(10f to 9f, 6f to 13f, 10f to 17f), color, style = line) }
        Glyph.More -> { for (x in listOf(6f, 12f, 18f)) drawCircle(color, 1.8f * u, p(x, 12f)) }
        Glyph.Lock -> { rect(5f, 10.5f, 14f, 10f, 2.5f); drawArc(color, 180f, 180f, false, p(8f, 4f), Size(8f * u, 10f * u), style = line); drawCircle(color, 1.3f * u, p(12f, 15.5f)) }
    }
}
