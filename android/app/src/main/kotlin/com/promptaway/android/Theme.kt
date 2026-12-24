package com.promptaway.android

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.material3.ripple
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay

/** The same colours as Theme.swift and web/app.css: an office window left lit at dusk. */
@Immutable data class Palette(
    val surface: Color, val low: Color, val high: Color, val ink: Color, val soft: Color, val line: Color,
    val dusk: Color, val onDusk: Color, val duskTint: Color, val onTint: Color, val panel: Color,
    val lampTint: Color, val onLamp: Color, val bad: Color, val badTint: Color,
) {
    val lamp get() = Color(0xFFFFC247)
    val onLampFill get() = Color(0xFF3D2A00)
}

private val Day = Palette(
    surface = Color(0xFFF6F7FC), low = Color(0xFFECEFF9), high = Color(0xFFDDE2F3), ink = Color(0xFF1A2140), soft = Color(0xFF565E80), line = Color(0xFFC6CCE3),
    dusk = Color(0xFF3B4E8C), onDusk = Color.White, duskTint = Color(0xFFD9E0FF), onTint = Color(0xFF16255C), panel = Color(0xFF3B4E8C),
    lampTint = Color(0xFFFFE7B3), onLamp = Color(0xFF3D2A00), bad = Color(0xFFA8261C), badTint = Color(0xFFFFDAD5),
)
private val Night = Palette(
    surface = Color(0xFF131830), low = Color(0xFF1D2444), high = Color(0xFF2A3360), ink = Color(0xFFE8EBFA), soft = Color(0xFFAAB2D6), line = Color(0xFF38426F),
    dusk = Color(0xFFB6C4FF), onDusk = Color(0xFF1B2C66), duskTint = Color(0xFF33437F), onTint = Color(0xFFDDE3FF), panel = Color(0xFF33437F),
    lampTint = Color(0xFF4A3810), onLamp = Color(0xFFFFE2A3), bad = Color(0xFFFFB4A9), badTint = Color(0xFF5B1A14),
)

val LocalPalette = staticCompositionLocalOf { Day }
val palette: Palette @Composable get() = LocalPalette.current

/** Google Sans, trimmed by scripts/make-font.py. Scripts it leaves out use the phone's own font. */
@OptIn(ExperimentalTextApi::class)
private fun sans(weight: FontWeight) = Font(R.font.google_sans, weight, variationSettings = FontVariation.Settings(FontVariation.weight(weight.weight)))
val Sans = FontFamily(sans(FontWeight.Normal), sans(FontWeight.Medium), sans(FontWeight.SemiBold), sans(FontWeight.Bold))

fun <T> bouncy() = spring<T>(dampingRatio = 0.62f, stiffness = Spring.StiffnessMediumLow)

@Composable
fun PromptawayTheme(content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    val p = if (dark) Night else Day
    val base = if (dark) darkColorScheme() else lightColorScheme()
    val colors = base.copy(
        primary = p.dusk, onPrimary = p.onDusk, primaryContainer = p.duskTint, onPrimaryContainer = p.onTint, secondary = p.dusk, onSecondary = p.onDusk,
        background = p.surface, onBackground = p.ink, surface = p.surface, onSurface = p.ink, onSurfaceVariant = p.soft, surfaceVariant = p.low,
        surfaceContainerLowest = p.surface, surfaceContainerLow = p.surface, surfaceContainer = p.low, surfaceContainerHigh = p.low, surfaceContainerHighest = p.high,
        outline = p.soft, outlineVariant = p.line, error = p.bad, errorContainer = p.badTint, onErrorContainer = p.bad, inverseSurface = p.ink, inverseOnSurface = p.surface,
    )
    val type = Typography().run {
        fun TextStyle.sans() = copy(fontFamily = Sans, letterSpacing = 0.sp)
        copy(
            displayLarge = displayLarge.sans(), displayMedium = displayMedium.sans(), displaySmall = displaySmall.sans(),
            headlineLarge = headlineLarge.sans().copy(fontWeight = FontWeight.Bold, fontSize = 32.sp, lineHeight = 38.sp),
            headlineMedium = headlineMedium.sans(),
            headlineSmall = headlineSmall.sans().copy(fontWeight = FontWeight.Bold, fontSize = 24.sp, lineHeight = 30.sp),
            titleLarge = titleLarge.sans(),
            titleMedium = titleMedium.sans().copy(fontWeight = FontWeight.SemiBold, fontSize = 17.sp),
            titleSmall = titleSmall.sans().copy(fontWeight = FontWeight.SemiBold, fontSize = 15.sp),
            bodyLarge = bodyLarge.sans(), bodyMedium = bodyMedium.sans(), bodySmall = bodySmall.sans(),
            labelLarge = labelLarge.sans(), labelMedium = labelMedium.sans(), labelSmall = labelSmall.sans(),
        )
    }
    CompositionLocalProvider(LocalPalette provides p) {
        MaterialTheme(colorScheme = colors, typography = type) {
            CompositionLocalProvider(LocalContentColor provides p.ink, content = content)
        }
    }
}

val Mono = TextStyle(fontFamily = FontFamily.Monospace, fontSize = 13.sp, lineHeight = 19.sp)

enum class Tone { Main, Lamp, Quiet, Plain }

/** Corners tighten while pressed, then spring back, as on the Mac. */
@Composable
fun Pill(text: String, modifier: Modifier = Modifier, tone: Tone = Tone.Quiet, enabled: Boolean = true, onClick: () -> Unit) {
    val p = palette
    val (back, front) = when (tone) {
        Tone.Main -> p.dusk to p.onDusk
        Tone.Lamp -> p.lamp to p.onLampFill
        Tone.Quiet -> p.high to p.ink
        Tone.Plain -> p.surface to p.ink
    }
    Pressable(onClick, back, front, modifier.defaultMinSize(minHeight = 48.dp), 24.dp, enabled) {
        androidx.compose.material3.Text(text, Modifier.padding(horizontal = 20.dp), style = MaterialTheme.typography.labelLarge)
    }
}

@Composable
fun Pressable(onClick: () -> Unit, back: Color, front: Color, modifier: Modifier = Modifier, corner: Dp = 24.dp, enabled: Boolean = true, content: @Composable RowScope.() -> Unit) {
    val touch = remember { MutableInteractionSource() }
    val pressed by touch.collectIsPressedAsState()
    val radius by animateDpAsState(if (pressed) corner / 2 else corner, bouncy(), label = "corner")
    val shape = RoundedCornerShape(radius.coerceAtLeast(0.dp))
    CompositionLocalProvider(LocalContentColor provides front) {
        Row(modifier.alpha(if (enabled) 1f else 0.4f).clip(shape).background(back).clickable(touch, ripple(), enabled, role = Role.Button, onClick = onClick),
            Arrangement.Center, Alignment.CenterVertically, content)
    }
}

/** The signature element. Each pane is one condition for leaving the Mac: awake, plugged in, restarts itself, reachable. */
@Composable
fun LitWindow(ready: Readiness, on: Boolean, size: Dp, modifier: Modifier = Modifier) {
    val p = palette
    val lit = listOf(ready.awake, ready.power, ready.restart, ready.reachable).map { it && on }
    val glow = lit.map { animateFloatAsState(if (it) 1f else 0f, bouncy(), label = "pane") }
    Box(modifier.size(size).clip(RoundedCornerShape(size * 0.32f)).background(p.panel).padding(size * 0.12f)) {
        val path = remember { Path() }
        Canvas(Modifier.matchParentSize()) {
            val gap = this.size.width * 0.1f
            val side = (this.size.width - gap) / 2
            glow.forEachIndexed { index, state ->
                val value = state.value
                val at = Offset(if (index % 2 == 0) 0f else side + gap, if (index < 2) 0f else side + gap)
                val outer = CornerRadius(side * 0.5f)
                val inner = CornerRadius(side * (0.24f - 0.1f * value).coerceAtLeast(0f))
                path.rewind()
                path.addRoundRect(RoundRect(at.x, at.y, at.x + side, at.y + side,
                    topLeftCornerRadius = if (index == 0) outer else inner, topRightCornerRadius = if (index == 1) outer else inner,
                    bottomRightCornerRadius = if (index == 3) outer else inner, bottomLeftCornerRadius = if (index == 2) outer else inner))
                scale(0.94f + 0.06f * value, Offset(at.x + side / 2, at.y + side / 2)) {
                    drawPath(path, androidx.compose.ui.graphics.lerp(Color.White.copy(alpha = 0.2f), p.lamp, value.coerceIn(0f, 1f)))
                }
            }
        }
    }
}

/**
 * Turns a quarter, then rests. A constantly spinning mark would redraw up to 120 times a second
 * for as long as Claude works, which is the most battery this app could waste.
 */
@Composable
fun StatusMark(status: Status, modifier: Modifier = Modifier) {
    val p = palette
    val turn = remember { Animatable(0f) }
    if (status == Status.Working) LaunchedEffect(Unit) {
        while (true) {
            turn.animateTo(turn.value + 90f, spring(0.7f, Spring.StiffnessMedium, 0.5f))
            delay(1_800)
        }
    }
    Canvas(modifier.size(14.dp)) {
        when (status) {
            Status.Working -> rotate(turn.value) { drawRoundRect(p.dusk, cornerRadius = CornerRadius(4.dp.toPx())) }
            Status.Idle -> drawRoundRect(p.line, size = Size(size.width, size.height), cornerRadius = CornerRadius(5.dp.toPx()))
            else -> drawCircle(p.lamp)
        }
    }
}
