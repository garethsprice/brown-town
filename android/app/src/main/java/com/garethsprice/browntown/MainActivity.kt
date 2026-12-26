package com.garethsprice.browntown

import android.Manifest
import android.accessibilityservice.AccessibilityServiceInfo
import android.animation.ValueAnimator
import android.content.pm.PackageManager
import android.graphics.Color.TRANSPARENT
import android.os.Bundle
import android.view.accessibility.AccessibilityManager
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.absolutePadding
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.core.view.WindowCompat
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.delay
import kotlin.math.min

private val Shrikhand = FontFamily(Font(R.font.shrikhand))

@OptIn(ExperimentalTextApi::class)
private fun jost(weight: Int) =
    Font(R.font.jost, FontWeight(weight), variationSettings = FontVariation.Settings(FontVariation.weight(weight)))
private val Jost = FontFamily(jost(400), jost(500))

/** With no touch for this long while playing, the screen dims itself. */
private const val SLEEPY_AFTER_MS = 15_000L

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge(SystemBarStyle.dark(TRANSPARENT), SystemBarStyle.dark(TRANSPARENT))
        super.onCreate(savedInstanceState)
        Player.load(this)
        setContent {
            Screen { isDay -> WindowCompat.getInsetsController(window, window.decorView).isAppearanceLightStatusBars = isDay }
        }
    }
}

/** Password managers use accessibility services too, but only TalkBack, Switch Access and the like take over keys. */
private fun AccessibilityManager.isOperatingTheScreen() = isTouchExplorationEnabled ||
    getEnabledAccessibilityServiceList(AccessibilityServiceInfo.FEEDBACK_ALL_MASK).any {
        it.capabilities and AccessibilityServiceInfo.CAPABILITY_CAN_REQUEST_FILTER_KEY_EVENTS != 0
    }

/** Shows where a keyboard is. Touch never brings it up. */
@Composable
private fun Modifier.focusRing(color: Color, corner: Dp, outset: Dp): Modifier {
    var isFocused by remember { mutableStateOf(false) }
    return onFocusChanged { isFocused = it.hasFocus }.drawBehind {
        if (!isFocused) return@drawBehind
        val out = outset.toPx()
        drawRoundRect(
            color, Offset(-out, -out), Size(size.width + 2 * out, size.height + 2 * out),
            CornerRadius(corner.toPx()), Stroke(3.dp.toPx()),
        )
    }
}

/** Sizes in the scene's own units, so the type and the picture always fit each other. */
private class Units(val dp: Float, private val textScale: Float, private val density: Density) {
    operator fun invoke(units: Number): Dp = (units.toFloat() * dp).dp

    fun title(units: Number): TextUnit = with(density) { this@Units(units).toSp() }

    /** Small windows shrink the picture, but not the words past reading. */
    private val textUnit = maxOf(dp, 0.85f) / dp

    /** Follows the phone's text size, up to what fits. */
    fun text(units: Number) = title(units.toFloat() * textUnit * textScale)

    /** The phrase has the moon below it, so it can't grow as much. */
    fun phrase(units: Number) = title(units.toFloat() * textUnit * min(textScale, 1.35f))
}

@Composable
private fun Screen(onDaylight: (Boolean) -> Unit) {
    val state by Player.state.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val isActive = state.isPlaying || state.isWaiting

    var isAsleep by remember { mutableStateOf(false) }
    var touches by remember { mutableIntStateOf(0) }
    LifecycleStartEffect(Unit) {
        touches++ // Coming back to the app counts as a touch.
        onStopOrDispose { }
    }
    val accessibility = remember { context.getSystemService(AccessibilityManager::class.java) }
    LaunchedEffect(isActive, state.matchesRoom, touches) {
        isAsleep = false
        // TalkBack and Switch Access don't send touches, so they couldn't brighten it again.
        if (isActive && !accessibility.isOperatingTheScreen()) {
            delay(SLEEPY_AFTER_MS)
            isAsleep = true
        }
    }

    val isRoomDark = rememberIsRoomDark()
    val scene = remember { TownScene() }
    val input by rememberUpdatedState(
        TownScene.Input(
            isNight = isActive, isPlaying = state.isPlaying, isAsleep = isAsleep,
            isRoomDark = isRoomDark, tone = state.tone,
            loudness = if (state.isListening) (1 - state.target / RoomFollower.START_LEVEL).coerceIn(0f, 1f) else 0f,
            isStill = !ValueAnimator.areAnimatorsEnabled(),
        ),
    )
    var frame by remember { mutableIntStateOf(0) }
    var night by remember { mutableFloatStateOf(if (isActive) 1f else 0f) }
    var tone by remember { mutableFloatStateOf(state.tone) }
    var dusk by remember { mutableFloatStateOf(1f) }
    LaunchedEffect(Unit) {
        var last = 0L
        while (true) withFrameNanos { now ->
            // Thirty frames a second is plenty for something this slow, and saves battery.
            if (now - last < if (input.isStill) 200_000_000 else 30_000_000) return@withFrameNanos
            scene.step(if (last == 0L) 0f else min(0.1f, (now - last) / 1e9f), input)
            last = now
            night = scene.night
            tone = scene.tone
            dusk = scene.dusk
            frame++
        }
    }
    val isDay = night < 0.5f && dusk < 0.5f
    LaunchedEffect(isDay) { onDaylight(isDay) }

    BoxWithConstraints(
        Modifier
            .fillMaxSize()
            .onPreviewKeyEvent {
                touches++
                false
            }
            .pointerInput(Unit) {
                awaitEachGesture {
                    // Any touch wakes the screen. The one that wakes it does nothing else.
                    val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                    val wasAsleep = isAsleep
                    if (wasAsleep) down.consume()
                    touches++
                    do {
                        val event = awaitPointerEvent(PointerEventPass.Initial)
                        if (wasAsleep) event.changes.forEach { it.consume() }
                    } while (event.changes.any { it.pressed })
                    touches++
                }
            },
    ) {
        val isWide = maxWidth > maxHeight
        val fontScale = LocalDensity.current.fontScale
        val unit = if (isWide) min(maxHeight.value / 440, maxWidth.value / 760) else min(maxWidth.value / 390, maxHeight.value / 760)
        val u = Units(unit, fontScale.coerceIn(0.85f, 2f), LocalDensity.current)
        val width = maxWidth.value / unit
        val height = maxHeight.value / unit
        val insets = WindowInsets.safeDrawing.asPaddingValues()
        val top = max(insets.calculateTopPadding() + u(18), u(if (isWide) 24 else 58))
        val bottom = insets.calculateBottomPadding() + u(if (isWide) 8 else 22)
        val direction = LocalLayoutDirection.current
        val left = max(insets.calculateLeftPadding(direction) + u(8), u(28))
        val right = max(insets.calculateRightPadding(direction) + u(8), u(28))
        val textTop = top.value / unit
        val moon = if (isWide) Offset(width - right.value / unit - 122, height * 0.3f) else Offset(width - 100, height * 0.424f)
        val density = LocalDensity.current.density
        var controlsTop by remember { mutableFloatStateOf(Float.MAX_VALUE) }
        val layout = TownScene.Layout(
            width, height,
            textRight = if (isWide) 560f else 350f, textTop = textTop - 8,
            textBottom = textTop + if (isWide) 140 else 240, moon = moon,
            controlsTop = controlsTop / (unit * density),
        )
        val palette = Palette.of(tone, night, dusk)

        Canvas(Modifier.fillMaxSize()) {
            frame // Redraw on every step.
            scene.draw(this, unit * density, layout)
        }

        val veil by animateFloatAsState(if (isAsleep) 0.28f else if (isRoomDark) 0.8f else 1f, tween(2_000), label = "veil")
        Column(
            Modifier.absolutePadding(left = left, right = right, top = top).graphicsLayer { alpha = veil },
            Arrangement.spacedBy(u(if (isWide) 6 else 16)),
        ) {
            Text(
                if (isWide) "Brown Town" else "Brown\nTown",
                Modifier.semantics { heading() },
                color = palette.ink,
                style = TextStyle(
                    fontFamily = Shrikhand, fontSize = u.title(if (isWide) 68 else 84), lineHeight = 0.88.em,
                    platformStyle = PlatformTextStyle(includeFontPadding = false),
                    lineHeightStyle = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.None),
                    letterSpacing = (-0.018).em,
                ),
            )
            Text(
                state.phrase,
                // Closes up the space the display face leaves below its letters.
                Modifier.offset(y = u(if (isWide) -16 else -34)).widthIn(max = u(if (isWide) 480 else 290)),
                color = palette.ink,
                style = TextStyle(
                    fontFamily = Jost, fontSize = u.phrase(18), lineHeight = 1.28.em, lineBreak = LineBreak.Heading,
                ),
            )
        }

        Box(
            Modifier
                .offset(u(moon.x - 56), u(moon.y - 56))
                .size(u(112))
                .focusRing(palette.ink, corner = u(56), outset = 0.dp)
                .clip(CircleShape)
                .clickable(role = Role.Button) { Player.toggle(context) }
                .semantics { contentDescription = if (isActive) "Stop brown noise" else "Play brown noise" },
        )

        val setTone = { tone: Float ->
            touches++ // A slow drag, or a switch or keyboard, keeps the screen awake too.
            Player.setTone(context, tone)
        }
        val controls = Modifier.align(Alignment.BottomStart).fillMaxWidth()
            .onGloballyPositioned { controlsTop = it.positionInParent().y }
            .absolutePadding(left = left, right = right, bottom = bottom).graphicsLayer { alpha = veil }
        if (isWide) {
            Row(controls, Arrangement.spacedBy(u(48)), Alignment.Top) {
                ToneSlider(u, state.tone, palette, Modifier.weight(1f), setTone)
                RoomSwitch(u, state, palette, Modifier.weight(1f))
            }
        } else {
            Column(controls, Arrangement.spacedBy(u(6))) {
                ToneSlider(u, state.tone, palette, onChange = setTone)
                RoomSwitch(u, state, palette)
            }
        }
    }
}

private fun max(a: Dp, b: Dp) = if (a > b) a else b

private val Cream = Color(0xFFF5E3BE)

@Composable
private fun Label(u: Units, text: String, modifier: Modifier = Modifier, weight: Int = 400, size: Number = 18) {
    Text(
        text, modifier, color = Cream,
        style = TextStyle(
            fontFamily = Jost, fontWeight = FontWeight(weight), fontSize = u.text(size), lineHeight = 1.28.em,
        ),
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ToneSlider(
    u: Units, tone: Float, palette: Palette, modifier: Modifier = Modifier, onChange: (Float) -> Unit,
) {
    Column(modifier) {
        Slider(
            tone, onChange,
            Modifier.fillMaxWidth().height(maxOf(u(44), 48.dp))
                .focusRing(Cream, corner = 12.dp, outset = 6.dp)
                .semantics { contentDescription = "Tone, from deeper to brighter" },
            thumb = { Box(Modifier.size(u(26)).background(palette.accent, CircleShape)) },
            track = {
                Box(
                    Modifier.fillMaxWidth().height(u(2)).drawBehind {
                        // Out to the edges, in line with the words below.
                        val overhang = u(13).toPx()
                        drawRect(Cream, Offset(-overhang, 0f), Size(size.width + 2 * overhang, size.height))
                    },
                )
            },
        )
        Row(Modifier.fillMaxWidth()) {
            Label(u, "Deeper")
            Spacer(Modifier.weight(1f))
            Label(u, "Brighter")
        }
    }
}

@Composable
private fun RoomSwitch(u: Units, state: PlayerState, palette: Palette, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val askForMicrophone = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) {
            Player.setMatchesRoom(context, true)
        } else {
            Player.update { it.copy(notice = "To use this, allow the microphone in Settings > Apps > Brown Town.") }
        }
    }
    fun set(on: Boolean) {
        val allowed = context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        if (on && !allowed) askForMicrophone.launch(Manifest.permission.RECORD_AUDIO) else Player.setMatchesRoom(context, on)
    }

    Column(modifier.focusRing(Cream, corner = 12.dp, outset = 6.dp).toggleable(state.matchesRoom, role = Role.Switch, onValueChange = ::set)) {
        Row(Modifier.fillMaxWidth().heightIn(min = maxOf(u(40), 44.dp)), verticalAlignment = Alignment.CenterVertically) {
            Label(u, "Match the room", Modifier.weight(1f), weight = 500)
            Label(u, if (state.matchesRoom) "On" else "Off", Modifier.clearAndSetSemantics { }, weight = 500)
        }
        // Always two lines tall, so nothing jumps when the words change.
        Label(u, state.roomStatus, Modifier.heightIn(min = u(39)).graphicsLayer { alpha = 0.85f }, size = 15)
    }
}
