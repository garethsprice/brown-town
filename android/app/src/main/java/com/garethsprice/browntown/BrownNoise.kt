package com.garethsprice.browntown

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sqrt

// A port of ios/BrownTownCore. Keep the two in step.

/** Endless brown noise for one channel: white noise through a leaky integrator. */
class BrownNoiseGenerator(private val sampleRate: Double, seed: Long, tone: Float = Tone.STANDARD) {
    private var random = if (seed == 0L) 0x1E3779B97F4A7C15L else seed
    private var level = 0f
    private var leak = 0f
    private var inputGain = 0f

    init {
        setTone(tone)
    }

    /** Doesn't click: only the filter's coefficients move, never its output. */
    fun setTone(tone: Float) {
        val a = exp(-2 * PI * Tone.cornerFrequency(tone) / sampleRate)
        leak = a.toFloat()
        // Uniform noise in -1..1 has a variance of 1/3.
        inputGain = (TARGET_RMS * sqrt(3 * (1 - a * a))).toFloat()
    }

    fun next(): Float {
        random = random xor (random shl 13)
        random = random xor (random ushr 7)
        random = random xor (random shl 17)
        val white = (random shr 32).toInt() / 2_147_483_648f
        level = leak * level + inputGain * white
        return softLimit(level)
    }

    companion object {
        /** Output level (RMS, full scale = 1). Leaves about 14 dB for peaks. */
        const val TARGET_RMS = 0.2f

        /** Leaves normal samples alone and rounds off rare peaks, within -1..1. */
        fun softLimit(x: Float): Float {
            val size = abs(x)
            if (size <= 0.8f) return x
            val over = (size - 0.8f) / 0.2f
            val limited = 0.8f + 0.2f * (over / (1 + over))
            return if (x < 0) -limited else limited
        }
    }
}

/** Tone runs from 0 (deepest) to 1 (brightest, for small speakers). */
object Tone {
    const val STANDARD = 0.25f

    fun cornerFrequency(tone: Float): Double =
        15 * (400.0 / 15.0).pow(tone.coerceIn(0f, 1f).toDouble())
}

/** A fade between silence and full level, one step per sample. */
class Fade(sampleRate: Double, seconds: Double) {
    var gain = 0f
        private set
    private val step = (1 / (sampleRate * seconds)).toFloat()

    fun next(on: Boolean): Float {
        gain = if (on) min(1f, gain + step) else max(0f, gain - step)
        return gain * gain // Sounds more even than a straight line.
    }
}
