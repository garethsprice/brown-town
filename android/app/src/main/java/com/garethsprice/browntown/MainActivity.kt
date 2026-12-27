package com.garethsprice.browntown

import android.Manifest
import android.accessibilityservice.AccessibilityServiceInfo
import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.pm.PackageManager
import android.graphics.Color.TRANSPARENT
import android.os.Bundle
import android.view.KeyEvent
import android.view.accessibility.AccessibilityManager
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.Crossfade
import androidx.compose.animation.animateContentSize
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
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.absolutePadding
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBarsIgnoringVisibility
import androidx.compose.foundation.layout.union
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
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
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
import androidx.core.view.WindowInsetsCompat
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlin.math.max
import kotlin.math.min
import kotlinx.coroutines.delay

private val Shrikhand = FontFamily(Font(R.font.shrikhand))

@OptIn(ExperimentalTextApi::class)
private fun jost(weight: Int) =
    Font(R.font.jost, FontWeight(weight), variationSettings = FontVariation.Settings(FontVariation.weight(weight)))
private val Jost = FontFamily(jost(400), jost(500))

/** With no touch for this long while playing, the screen dims itself. */
private const val SLEEPY_AFTER_MS = 15_000L

/** Whether the screen has dimmed itself, and what has happened to stop it. */
private class Wakefulness {
    var isAsleep by mutableStateOf(false)
    var touches by mutableIntStateOf(0)
        private set
    var wakes by mutableIntStateOf(0)
        private set

    /** True if this is what woke it, in which case it should do nothing else. */
    fun touch(): Boolean {
        val wasAsleep = isAsleep
        isAsleep = false
        touches++
        if (wasAsleep) wakes++
        return wasAsleep
    }
}

class MainActivity : ComponentActivity() {
    private val wakefulness = Wakefulness()
    private var isWakingKey = false

    // Here rather than in the screen, which only hears keys once something has focus.
    @SuppressLint("RestrictedApi") // Activity makes this public; only the library's copy is marked.
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (wakefulness.touch()) isWakingKey = true
        // All of that press, however long it's held. Volume, Back and so on still do their job.
        val isSwallowed = isWakingKey && !event.isSystem
        if (event.action == KeyEvent.ACTION_UP) isWakingKey = false
        return isSwallowed || super.dispatchKeyEvent(event)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge(SystemBarStyle.dark(TRANSPARENT), SystemBarStyle.dark(TRANSPARENT))
        super.onCreate(savedInstanceState)
        Player.load(this)
        setContent {
            Screen(wakefulness) { isDay, isAsleep ->
                with(WindowCompat.getInsetsController(window, window.decorView)) {
                    isAppearanceLightStatusBars = isDay
                    // Only the status bar. Hiding the navigation bar makes Android show a bright notice.
                    if (isAsleep) hide(WindowInsetsCompat.Type.statusBars()) else show(WindowInsetsCompat.Type.statusBars())
                }
            }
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
    fun phrase(units: Number) = title(phraseUnits(units))

    fun phraseUnits(units: Number) = (units.toFloat() * textUnit * min(textScale, 1.1f))
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Screen(wakefulness: Wakefulness, onLight: (isDay: Boolean, isAsleep: Boolean) -> Unit) {
    val state by Player.state.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val isActive = state.isPlaying || state.isWaiting

    val isAsleep = wakefulness.isAsleep
    val accessibility = remember { context.getSystemService(AccessibilityManager::class.java) }
    LifecycleStartEffect(Unit) {
        wakefulness.touch() // Coming back to the app counts as a touch.
        // So does turning on TalkBack, which has to bring the words back.
        val onChange = AccessibilityManager.TouchExplorationStateChangeListener { wakefulness.touch() }
        accessibility.addTouchExplorationStateChangeListener(onChange)
        onStopOrDispose { accessibility.removeTouchExplorationStateChangeListener(onChange) }
    }
    LaunchedEffect(isActive, state.matchesRoom, wakefulness.touches) {
        wakefulness.isAsleep = false
        // TalkBack and Switch Access don't send touches, so they couldn't brighten it again.
        if (isActive && !accessibility.isOperatingTheScreen()) {
            delay(SLEEPY_AFTER_MS)
            wakefulness.isAsleep = true
        }
    }

    // How to stop is worth saying after a wake-up, and only then.
    var isHinting by remember { mutableStateOf(false) }
    LaunchedEffect(wakefulness.wakes) {
        isHinting = true
        delay(6_000)
        isHinting = false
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
    var quiet by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(Unit) {
        var last = 0L
        while (true) {
            // All night long, so fewer frames once nobody is looking.
            if (wakefulness.isAsleep) delay(40)
            withFrameNanos { now ->
                // Thirty frames a second is plenty for something this slow, and saves battery.
                if (now - last < if (input.isStill) 200_000_000 else 30_000_000) return@withFrameNanos
                scene.step(if (last == 0L) 0f else min(if (input.isStill) 1f else 0.1f, (now - last) / 1e9f), input)
                last = now
                night = scene.night
                tone = scene.tone
                dusk = scene.dusk
                quiet = scene.quiet
                frame++
            }
        }
    }
    val isDay = night < 0.5f && dusk < 0.5f
    LaunchedEffect(isDay, isAsleep) { onLight(isDay, isAsleep) }

    BoxWithConstraints(
        Modifier
            .fillMaxSize()
            .pointerInput(Unit) {
                awaitEachGesture {
                    // Any touch wakes the screen. The one that wakes it does nothing else.
                    val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                    val wasAsleep = wakefulness.touch()
                    if (wasAsleep) down.consume()
                    do {
                        val event = awaitPointerEvent(PointerEventPass.Initial)
                        if (wasAsleep) event.changes.forEach { it.consume() }
                    } while (event.changes.any { it.pressed })
                    wakefulness.touch()
                }
            },
    ) {
        val isWide = maxWidth > maxHeight
        val fontScale = LocalDensity.current.fontScale
        val unit = if (isWide) min(maxHeight.value / 440, maxWidth.value / 760) else min(maxWidth.value / 390, maxHeight.value / 760)
        val u = Units(unit, fontScale.coerceIn(0.85f, 2f), LocalDensity.current)
        val width = maxWidth.value / unit
        val height = maxHeight.value / unit
        // Hiding the status bar mustn't move anything.
        val insets = WindowInsets.systemBarsIgnoringVisibility.union(WindowInsets.displayCutout).asPaddingValues()
        val top = max(insets.calculateTopPadding() + u(18), u(if (isWide) 24 else 58))
        val bottom = insets.calculateBottomPadding() + u(if (isWide) 8 else 22)
        val direction = LocalLayoutDirection.current
        val left = max(insets.calculateLeftPadding(direction) + u(8), u(28))
        val right = max(insets.calculateRightPadding(direction) + u(8), u(28))
        val textTop = top.value / unit
        // Room for the longest launch line, which takes three.
        var phraseTop by remember { mutableFloatStateOf(0f) }
        val phraseBottom = phraseTop / (unit * LocalDensity.current.density) + 3 * 1.26f * u.phraseUnits(20)
        val moon = if (isWide) Offset(width - right.value / unit - 122, height * 0.3f) else Offset(width - 100, max(height * 0.436f, phraseBottom + 50))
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

        val veil by animateFloatAsState(if (isAsleep) 0f else if (isRoomDark) 0.8f else 1f, tween(2_000), label = "veil")
        // If a call or a fault stops the noise, say so even on a sleeping screen.
        val pause by animateFloatAsState(if (state.isWaiting) 0.6f else 0f, tween(2_000), label = "pause")
        Column(
            Modifier.absolutePadding(left = left, right = right, top = top).graphicsLayer { alpha = max(veil, pause) },
            Arrangement.spacedBy(u(if (isWide) 6 else 16)),
        ) {
            Text(
                if (isWide) "Brown Town" else "Brown\nTown",
                Modifier.semantics { heading() },
                color = lerp(palette.ink, palette.quietInk, quiet),
                style = TextStyle(
                    fontFamily = Shrikhand, fontSize = u.title(if (isWide) 68 else 84), lineHeight = 0.88.em,
                    platformStyle = PlatformTextStyle(includeFontPadding = false),
                    lineHeightStyle = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.None),
                    letterSpacing = (-0.018).em,
                ),
            )
            val line = when {
                !state.isPlaying -> state.phrase
                quiet > 0.99f -> if (isHinting) "Tap the moon to stop." else ""
                else -> state.phrase
            }
            Crossfade(
                line,
                // Closes up the space the display face leaves below its letters.
                Modifier.offset(y = u(if (isWide) -16 else -34)).widthIn(max = u(if (isWide) 480 else 334))
                    .onGloballyPositioned { phraseTop = it.positionInRoot().y },
                tween(900), label = "phrase",
            ) {
                Text(
                    it, color = palette.ink,
                    style = TextStyle(
                        fontFamily = Jost, fontSize = u.phrase(20), lineHeight = 1.26.em, lineBreak = LineBreak.Heading,
                    ),
                )
            }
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
            wakefulness.touch() // A slow drag, or a switch or keyboard, keeps the screen awake too.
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

    Column(modifier.focusRing(Cream, corner = 12.dp, outset = 6.dp).toggleable(state.matchesRoom, role = Role.Switch, onValueChange = ::set)
        .semantics { if (state.roomStatus.isEmpty()) contentDescription = "Match the room. $ROOM_EXPLAINED" }) {
        Row(Modifier.fillMaxWidth().heightIn(min = maxOf(u(40), 44.dp)), verticalAlignment = Alignment.CenterVertically) {
            Label(u, "Match the room", Modifier.weight(1f), weight = 500)
            DrawnSwitch(u, state.matchesRoom, palette)
        }
        // Keeps its line when empty, so nothing jumps when the words change.
        Label(u, state.roomStatus, Modifier.animateContentSize().graphicsLayer { alpha = 0.85f }, size = 15)
    }
}

/** Matches the slider: a cream line and a round thumb. */
@Composable
private fun DrawnSwitch(u: Units, isOn: Boolean, palette: Palette) {
    val on by animateFloatAsState(if (isOn) 1f else 0f, tween(220), label = "switch")
    Box(
        Modifier.size(u(46), u(26)).drawBehind {
            val line = u(2).toPx()
            val inset = Offset(line / 2, line / 2)
            val track = Size(size.width - line, size.height - line)
            val corner = CornerRadius(track.height / 2)
            drawRoundRect(Cream, inset, track, corner, alpha = on)
            drawRoundRect(Cream, inset, track, corner, Stroke(line))
            val end = size.height / 2
            drawCircle(
                lerp(Cream, palette.hills[3], on), u(8).toPx(),
                Offset(end + (size.width - 2 * end) * on, end),
            )
        },
    )
}
