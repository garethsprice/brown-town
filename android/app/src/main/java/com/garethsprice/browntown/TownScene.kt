package com.garethsprice.browntown

import android.graphics.Paint
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.toArgb
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.random.Random

/**
 * The town. It works in units: a phone is about 390 wide, whatever its pixels.
 * [step] moves time on and [draw] paints the result.
 */
class TownScene {
    /** 0 at sunset, 1 at night. */
    var night = 0f
        private set
    var tone = Tone.STANDARD
        private set

    /** 0 in a light room, 1 in a dark one. */
    var dusk = 1f
        private set
    private var loudness = 0f
    private var dim = 0f
    private var static = 0f
    private var time = 0f
    private var playedFor = 0f
    private var isNew = true

    class Input(
        val isNight: Boolean,
        val isPlaying: Boolean,
        val isAsleep: Boolean,
        val isRoomDark: Boolean,
        val tone: Float,
        /** How far Match the room has turned us up, 0 to 1. */
        val loudness: Float,
        val isStill: Boolean,
    )

    fun step(seconds: Float, input: Input) {
        if (isNew) {
            // Opened while it was already playing: the town is asleep by now.
            night = if (input.isNight) 1f else 0f
            static = if (input.isPlaying) 1f else 0f
            tone = input.tone
            dusk = if (input.isRoomDark) 1f else 0f
            if (input.isPlaying) playedFor = 60f
            isNew = false
        }
        fun ease(from: Float, to: Float, speed: Float) =
            if (input.isStill) to else from + (to - from) * (1 - exp(-seconds * speed))
        if (!input.isStill) time += seconds * (0.35f + 0.65f * night)
        playedFor = if (input.isNight) playedFor + seconds else 0f
        night = ease(night, if (input.isNight) 1f else 0f, 1.5f)
        dim = ease(dim, if (input.isAsleep) 1f else 0f, 0.9f)
        tone = ease(tone, input.tone, 6f)
        dusk = ease(dusk, if (input.isRoomDark) 1f else 0f, 1.5f)
        loudness = ease(loudness, input.loudness, if (input.loudness > loudness) 3f else 0.7f)
        static = ease(static, if (input.isPlaying && playedFor > 1.5f) 1f else 0f, 0.7f)
        listen(seconds, input)
    }

    // The sky

    private class Grain(val x: Float, val y: Float, val size: Float, val isStar: Boolean, val phase: Float) {
        var level = 0f
        var sparkle = 0f
        var nextSparkle = 0f
    }

    private var grains = emptyList<Grain>()
    private var skyWidth = 0f
    private var skyHeight = 0f
    private val across = FloatArray(SoundWindow.SIZE)
    private val down = FloatArray(SoundWindow.SIZE)
    private var sampleAge = 0f
    private var sampledTone = -1f

    private fun scatter(width: Float, height: Float) {
        skyWidth = width
        skyHeight = height
        val random = Random(77)
        val gap = 9f
        grains = buildList {
            for (row in 0..(height * 0.62f / gap).toInt()) for (column in 0..(width / gap).toInt()) {
                add(
                    Grain(
                        (column + random.nextFloat()) * gap, (row + random.nextFloat()) * gap,
                        0.6f + random.nextFloat() * random.nextFloat() * 1.3f,
                        random.nextFloat() < 0.04f, random.nextFloat() * 6.3f,
                    ),
                )
            }
        }
    }

    /**
     * Turns the stars into static, the way a television does: by scanning a noisy signal
     * over the picture. The signal is what's playing, the left ear across and the right ear
     * down, slowed until it drifts. Deeper noise makes bigger clouds, brighter noise finer ones.
     */
    private fun listen(seconds: Float, input: Input) {
        if (static < 0.01f) return
        sampleAge += seconds
        if (sampledTone < 0 || sampleAge > 7 || (abs(input.tone - sampledTone) > 0.02f && sampleAge > 0.3f)) {
            SoundWindow.copyInto(across, down)
            sampledTone = input.tone
            sampleAge = 0f
        }
        val drift = if (input.isStill) 0f else sampleAge * 9
        val follow = if (input.isStill) 1f else 1 - exp(-seconds * 1.8f)
        for (grain in grains) {
            val l = across.mirrored((grain.x + 0.4f * grain.y + drift) * 2)
            val r = down.mirrored((grain.y - 0.3f * grain.x + 130 + drift) * 2)
            val sound = ((l + r) / (1.41f * BrownNoiseGenerator.TARGET_RMS) * 0.5f + 0.5f).coerceIn(0.1f, 1f)
            if (!input.isStill && time > grain.nextSparkle) {
                grain.sparkle = Random.nextFloat()
                grain.nextSparkle = time + 0.15f + Random.nextFloat() * 0.6f
            }
            grain.level += (sound * (0.55f + 0.75f * grain.sparkle) - grain.level) * follow
        }
    }

    private fun FloatArray.mirrored(at: Float): Float {
        val i = abs(at.toInt()) % (2 * size - 2)
        return this[if (i < size) i else 2 * size - 2 - i]
    }

    private val dots = Paint(Paint.ANTI_ALIAS_FLAG).apply { strokeCap = Paint.Cap.ROUND }
    private val batches = Array(BRIGHTNESSES * SIZES) { FloatArray(256) }
    private val counts = IntArray(BRIGHTNESSES * SIZES)

    /** Thousands of dots a frame, so draw them in batches of the same brightness and size. */
    private fun DrawScope.drawSky(palette: Palette, layout: Layout) {
        val dark = ((night - 0.4f) / 0.6f).coerceIn(0f, 1f)
        if (dark == 0f) return
        counts.fill(0)
        for (grain in grains) {
            val overText = grain.x < layout.textRight && grain.y > layout.textTop && grain.y < layout.textBottom
            val star = if (grain.isStar && !overText) 0.55f + 0.3f * sin(time * 0.8f + grain.phase) else 0f
            val noise = grain.level * grain.level * 1.7f * (1 + 0.3f * loudness) * if (overText) 0.22f else 1f
            val alpha = dark * (star * (1 - static) + max(noise, star * 0.8f) * static)
            if (alpha < 0.03f) continue
            val brightness = min(BRIGHTNESSES - 1, (alpha * BRIGHTNESSES).toInt())
            val size = min(SIZES - 1, ((grain.size - 0.6f) / 1.3f * SIZES).toInt())
            val batch = brightness * SIZES + size
            val at = counts[batch]
            if (at + 2 > batches[batch].size) batches[batch] = batches[batch].copyOf(at * 2)
            batches[batch][at] = grain.x
            batches[batch][at + 1] = grain.y
            counts[batch] = at + 2
        }
        val canvas = drawContext.canvas.nativeCanvas
        dots.color = palette.moon.toArgb()
        for (batch in counts.indices) {
            if (counts[batch] == 0) continue
            dots.alpha = ((batch / SIZES + 0.5f) / BRIGHTNESSES * 255).toInt()
            dots.strokeWidth = 2 * (0.75f + batch % SIZES * 0.36f) * (1 + 0.35f * loudness)
            canvas.drawPoints(batches[batch], 0, counts[batch], dots)
        }
    }

    // The picture

    /** Where things go, in units. */
    class Layout(
        val width: Float, val height: Float,
        val textRight: Float, val textTop: Float, val textBottom: Float,
        val moon: Offset,
        /** The nearest hill rises to sit behind the controls, however tall the text makes them. */
        val controlsTop: Float,
    )

    private val path = Path()

    fun draw(scope: DrawScope, unit: Float, layout: Layout) = with(scope) {
        if (layout.width != skyWidth || layout.height != skyHeight) scatter(layout.width, layout.height)
        val palette = Palette.of(tone, night, dusk)
        scale(unit, unit, Offset.Zero) {
            val w = layout.width
            val h = layout.height
            drawRect(palette.sky[0], size = Size(w, h))
            for (i in 1..3) {
                val top = SKY_LINES[i] * h
                land(w, h, palette.sky[i]) { x -> top + sin(x * 0.012f + i * 2 + time * 0.12f) * 7 }
            }
            drawSky(palette, layout)
            drawMoon(palette, layout.moon)
            drawTown(palette, layout)
            if (dim > 0.01f) drawRect(Color(0xFF0C0502), size = Size(w, h), alpha = 0.62f * dim)
        }
    }

    private inline fun DrawScope.land(w: Float, h: Float, color: Color, line: (Float) -> Float) {
        path.rewind()
        path.moveTo(0f, h)
        var x = 0f
        while (x < w + 5) {
            path.lineTo(x, line(x))
            x += 5
        }
        path.lineTo(w + 5, h)
        path.close()
        drawPath(path, color)
    }

    /** The sun you tap becomes the moon. */
    private fun DrawScope.drawMoon(palette: Palette, at: Offset) {
        drawCircle(palette.moon, MOON_RADIUS, at)
        if (night > 0.01f) {
            path.rewind()
            path.addOval(androidx.compose.ui.geometry.Rect(at, MOON_RADIUS + 1))
            clipPath(path) {
                // The shadow slides in from the left.
                drawCircle(
                    lerp(palette.moon, palette.sky[1], min(1f, night * 1.6f)), MOON_RADIUS - 3,
                    at + Offset(-20 - (1 - night) * 80, -10f),
                )
            }
        }
        val fade = 1 - night * 2
        if (fade > 0) {
            path.rewind()
            path.moveTo(at.x - 8, at.y - 13)
            path.lineTo(at.x + 14, at.y)
            path.lineTo(at.x - 8, at.y + 13)
            path.close()
            val color = lerp(palette.hills[0], palette.roof, dusk)
            drawPath(path, color, fade)
            drawPath(path, color, fade, Stroke(5f, join = StrokeJoin.Round))
        }
    }

    private fun hill(i: Int, x: Float, layout: Layout): Float {
        val top = if (i == 3) min(HILLS[3] * layout.height, layout.controlsTop) else HILLS[i] * layout.height
        val ripple = sin(x * (0.011f + tone * 0.016f) + PHASE[i] * 2 - time * (0.5f + 0.12f * i))
        return top - sin(x * WAVE[i] + PHASE[i]) * SWELL[i] - ripple * (3 + night * 7 + loudness * 5)
    }

    private fun DrawScope.drawTown(palette: Palette, layout: Layout) {
        val w = layout.width
        var windows = 0
        for (i in 0..3) {
            land(w, layout.height, palette.hills[i]) { x -> hill(i, x, layout) }
            // Wide screens get more town, not a stretched one.
            var left = 0f
            while (left < w) {
                for (home in TOWN) {
                    if (home.hill != i) continue
                    val x = left + home.x
                    translate(x, hill(i, x, layout) + 5) {
                        scale(home.size, home.size, Offset.Zero) {
                            drawHome(home.kind, palette, i) { windows++ }
                        }
                    }
                }
                left += 390
            }
        }
    }

    private fun DrawScope.drawHome(kind: Kind, palette: Palette, hill: Int, count: () -> Int) {
        val wall = lerp(palette.wall, palette.hills[hill], 0.12f + 0.4f * night)
        val roof = palette.roof
        fun shape(color: Color, vararg points: Float) {
            path.rewind()
            path.moveTo(points[0], points[1])
            for (p in 2 until points.size step 2) path.lineTo(points[p], points[p + 1])
            path.close()
            drawPath(path, color)
        }
        fun box(color: Color, x: Float, y: Float, width: Float, height: Float) =
            drawRect(color, Offset(x, y), Size(width, height))
        fun window(x: Float, y: Float, width: Float, height: Float) {
            // Lights go out one by one over about 12 seconds.
            val bedtime = 1.5f + (count() * 7 % 17) * 0.62f
            val lit = max(1 - night, ((bedtime - playedFor) * 1.5f).coerceIn(0f, 1f))
            box(lerp(palette.roof, palette.window, lit), x, y, width, height)
        }
        when (kind) {
            Kind.CABIN -> {
                shape(roof, -25f, 0f, 0f, -50f, 25f, 0f)
                shape(wall, -17f, 0f, 0f, -36f, 17f, 0f)
                window(-7f, -15f, 6f, 9f)
                window(1f, -15f, 6f, 9f)
            }
            Kind.RANCH -> {
                box(roof, 17f, -46f, 7f, 20f)
                box(wall, -28f, -26f, 56f, 30f)
                shape(roof, -34f, -24f, 34f, -37f, 34f, -30f, -34f, -17f)
                window(-20f, -12f, 11f, 9f)
                window(-4f, -13f, 11f, 9f)
                window(12f, -15f, 9f, 9f)
            }
            Kind.TOWER -> {
                box(wall, -13f, -60f, 26f, 64f)
                shape(roof, -17f, -58f, 17f, -68f, 17f, -58f)
                for (floor in 0..2) {
                    window(-8f, -52f + floor * 15, 6f, 8f)
                    window(2f, -52f + floor * 15, 6f, 8f)
                }
            }
            Kind.TREE -> {
                drawRoundRect(palette.tree, Offset(-1.5f, -10f), Size(3f, 14f), CornerRadius(1f))
                drawOval(palette.tree, Offset(-10f, -46f), Size(20f, 40f))
            }
        }
    }

    private enum class Kind { CABIN, RANCH, TOWER, TREE }

    private class Home(val hill: Int, val x: Float, val kind: Kind, val size: Float)

    companion object {
        const val MOON_RADIUS = 46f
        private const val BRIGHTNESSES = 10
        private const val SIZES = 3
        private val SKY_LINES = floatArrayOf(0f, 0.30f, 0.40f, 0.49f)

        // One entry for each hill, far to near.
        private val HILLS = floatArrayOf(0.535f, 0.60f, 0.668f, 0.735f)
        private val SWELL = floatArrayOf(26f, 22f, 16f, 12f)
        private val WAVE = floatArrayOf(0.011f, 0.013f, 0.012f, 0.012f)
        private val PHASE = floatArrayOf(0.4f, 2.6f, 4.6f, 1.2f)

        private val TOWN = listOf(
            Home(0, 52f, Kind.TOWER, 0.62f), Home(0, 88f, Kind.RANCH, 0.6f), Home(0, 118f, Kind.TREE, 0.6f),
            Home(0, 200f, Kind.CABIN, 0.62f), Home(0, 352f, Kind.TREE, 0.7f),
            Home(1, 34f, Kind.TREE, 0.95f), Home(1, 150f, Kind.CABIN, 0.9f), Home(1, 238f, Kind.TOWER, 0.9f),
            Home(1, 287f, Kind.RANCH, 0.9f), Home(1, 334f, Kind.TREE, 0.9f),
            Home(2, 74f, Kind.RANCH, 1.25f), Home(2, 128f, Kind.TREE, 1.2f), Home(2, 222f, Kind.TREE, 1f),
            Home(2, 312f, Kind.CABIN, 1.25f), Home(2, 358f, Kind.TREE, 1.25f),
        )
    }
}
