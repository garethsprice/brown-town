package com.garethsprice.browntown

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

// "Match the room": the noise gets louder when the room does.
//
// The microphone hears our own noise too, and reacting to that would turn it up
// for ever. So we cut narrow gaps in the noise (GapFilter) and listen only inside
// those gaps (RoomMeter). What the microphone hears there is the room.
//
// A port of ios/BrownTownCore. Keep the two in step.

/** Rumble and bass through a wall, voices, and sharper sounds. */
private val LISTENING_BANDS = doubleArrayOf(170.0, 640.0, 2_300.0)

/** A second-order filter. */
class Biquad private constructor(
    private val b0: Double, private val b1: Double, private val b2: Double,
    private val a1: Double, private val a2: Double,
) {
    private var z1 = 0.0
    private var z2 = 0.0

    fun process(x: Double): Double {
        val y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    companion object {
        fun bandPass(center: Double, q: Double, rate: Double): Biquad {
            val w = 2 * PI * center / rate
            val alpha = sin(w) / (2 * q)
            val a0 = 1 + alpha
            return Biquad(alpha / a0, 0.0, -alpha / a0, -2 * cos(w) / a0, (1 - alpha) / a0)
        }

        fun notch(center: Double, q: Double, rate: Double): Biquad {
            val w = 2 * PI * center / rate
            val alpha = sin(w) / (2 * q)
            val a0 = 1 + alpha
            return Biquad(1 / a0, -2 * cos(w) / a0, 1 / a0, -2 * cos(w) / a0, (1 - alpha) / a0)
        }
    }
}

/** Cuts the listening bands out of one channel of noise. */
class GapFilter(sampleRate: Double) {
    // Two notches side by side make a gap with a flat bottom.
    private val notches = LISTENING_BANDS.flatMap { center ->
        listOf(0.97, 1.03).map { Biquad.notch(center * it, 2.0, sampleRate) }
    }.toTypedArray()

    fun process(x: Float): Float {
        var y = x.toDouble()
        for (notch in notches) y = notch.process(y)
        return y.toFloat()
    }
}

/** Measures how loud the room is in each listening band, in decibels. */
class RoomMeter(sampleRate: Double) {
    private class Band(center: Double, rate: Double) {
        val first = Biquad.bandPass(center, 9.0, rate)
        val second = Biquad.bandPass(center, 9.0, rate)
        // Low bands are narrower, so they need longer for a steady reading.
        val smoothing = 1 - exp(-1 / (rate * if (center < 300) 0.6 else 0.25))
        var power = 0.0
    }

    private val bands = LISTENING_BANDS.map { Band(it, sampleRate) }

    fun process(samples: FloatArray, count: Int = samples.size): FloatArray {
        // Exact zeros come from a muted microphone, never from a real room.
        if ((0 until count).all { samples[it] == 0f }) return FloatArray(bands.size) { SILENCE }
        return FloatArray(bands.size) { i ->
            val band = bands[i]
            for (n in 0 until count) {
                val y = band.second.process(band.first.process(samples[n].toDouble()))
                band.power += band.smoothing * (y * y - band.power)
            }
            max(SILENCE, (10 * log10(band.power + 1e-12)).toFloat())
        }
    }

    companion object {
        const val SILENCE = -120f
    }
}

/** Decides how loud the noise should be, from what the room is doing. */
class RoomFollower {
    private var elapsed = 0.0
    private var check = EchoCheck()
    private var settle = SETTLE_SECONDS
    /** Time left for our own sound to ease down after a relearn. */
    private var easing = 0.0
    private var silentFor = 0.0
    private val learned = mutableListOf<FloatArray>()
    private var usual: FloatArray? = null
    private var target = START_LEVEL

    private class Reading(val level: Float, var age: Double = 0.0)

    private val recent = ArrayDeque<Reading>()

    val isLearning get() = usual == null

    /** The microphone has delivered nothing at all for a while. */
    val isDeaf get() = silentFor >= DEAF_SECONDS

    /**
     * Call when our own sound changes: the phone's volume, or the tone. What leaks
     * back into the gaps changes too, and must not pass for a change in the room.
     */
    @Synchronized
    fun relearn() {
        // If we had turned up, ease back down first, or we'd learn our own echo.
        if (target > START_LEVEL + 1) easing = HOLD_SECONDS
        settle = max(easing, SETTLE_SECONDS)
        elapsed = 0.0
        learned.clear()
        usual = null
        recent.clear()
        check = EchoCheck()
        target = START_LEVEL
    }

    /** Returns the level to move towards, in dB below full level. */
    @Synchronized
    fun update(room: FloatArray, seconds: Double): Float {
        easing = max(0.0, easing - seconds)
        // Silence means the system has muted the microphone, not a quiet room.
        if (room.all { it <= RoomMeter.SILENCE + 1 }) {
            silentFor += seconds
            if (isLearning) {
                elapsed = 0.0
                learned.clear()
            }
            return target
        }
        silentFor = 0.0
        val usual = usual ?: return learn(room, seconds)

        val change = room.indices.maxOf { room[it] - usual[it] }
        val beyond = if (change > 0) max(0f, change - DEAD_BAND) else min(0f, change + DEAD_BAND)
        val wanted = (START_LEVEL + SLOPE * beyond).coerceIn(QUIETEST, LOUDEST)

        recent.forEach { it.age += seconds }
        // Older and quieter readings can never be the maximum again.
        recent.removeAll { it.age > HOLD_SECONDS || it.level <= wanted }
        recent.addLast(Reading(wanted))
        val before = target
        target = recent.first().level
        if (target <= START_LEVEL + 1 || target > before + 1) {
            check = EchoCheck()
            return target
        }
        return when (check.update(change, seconds)) {
            EchoCheck.Verdict.CARRY_ON -> target
            EchoCheck.Verdict.DIP -> target - EchoCheck.DIP
            EchoCheck.Verdict.IT_WAS_US -> {
                relearn()
                target
            }
        }
    }

    private fun learn(room: FloatArray, seconds: Double): Float {
        elapsed += seconds
        if (elapsed > settle) learned += room
        if (elapsed >= settle + LEARN_SECONDS) {
            // A low reading, not the average, so one bump doesn't count as normal.
            usual = FloatArray(room.size) { band ->
                learned.map { it[band] }.sorted()[learned.size / 3]
            }
            learned.clear()
        }
        return target
    }

    companion object {
        /**
         * Starts well below full level to leave room to rise. It never goes above
         * full level, so it is never louder than the steady mode at the same volume.
         */
        const val START_LEVEL = -12f
        const val QUIETEST = -16f
        const val LOUDEST = 0f

        private const val SETTLE_SECONDS = 1.5
        private const val LEARN_SECONDS = 2.0
        /** Remembers the loudest recent moment, so it doesn't pump between snores. */
        private const val HOLD_SECONDS = 20.0
        /** How long a dead microphone may deliver nothing before we give up on it. */
        private const val DEAF_SECONDS = 10.0
        /** Ignores changes this small (dB). */
        private const val DEAD_BAND = 4f
        /** Must stay below 1, so hearing a little of itself can't build up for ever. */
        private const val SLOPE = 0.75f
    }
}

/**
 * Finds out whether a lasting "loud room" is really our own echo, which can grow
 * without us knowing: a speaker's own volume knob, or a phone that got moved.
 *
 * It dips our level a little. If the room gets quieter too, it was us.
 */
private class EchoCheck {
    enum class Verdict { CARRY_ON, DIP, IT_WAS_US }

    private var due = FIRST_AFTER
    private var time = 0.0
    private var before = Average()
    private var after = Average()

    private class Average {
        private var sum = 0f
        private var count = 0
        val value get() = sum / max(count, 1)

        fun add(x: Float) {
            sum += x
            count++
        }
    }

    fun update(change: Float, seconds: Double): Verdict {
        time += seconds
        if (time < due) {
            if (time > due - AVERAGE_SECONDS) before.add(change)
            return Verdict.CARRY_ON
        }
        if (time < due + DIP_SECONDS) {
            if (time > due + DIP_SECONDS - AVERAGE_SECONDS) after.add(change)
            return Verdict.DIP
        }
        if (before.value - after.value > DIP / 2) return Verdict.IT_WAS_US
        time = 0.0
        due = AGAIN_AFTER
        before = Average()
        after = Average()
        return Verdict.CARRY_ON
    }

    companion object {
        const val DIP = 4f
        private const val FIRST_AFTER = 120.0
        /** Real noise can last for hours, so don't keep dipping through it. */
        private const val AGAIN_AFTER = 900.0
        private const val DIP_SECONDS = 30.0
        private const val AVERAGE_SECONDS = 5.0
    }
}

/** Moves the level along a smooth S-curve: about a second up, most of a minute down. */
class GentleCurve(level: Float) {
    var level = level
        private set
    private var speed = 0.0

    /** A critically damped spring, solved exactly, so any step size is stable. */
    fun advance(target: Float, seconds: Double): Float {
        val rising = target > level
        if (!rising) speed = min(speed, 0.0) // Turning round mustn't overshoot.
        val w = 1 / if (rising) 0.3 else 10.0
        val distance = (level - target).toDouble()
        val pull = speed + w * distance
        val decay = exp(-w * seconds)
        level = target + ((distance + pull * seconds) * decay).toFloat()
        speed = (speed - w * pull * seconds) * decay
        return level
    }
}

fun linearGain(decibels: Float): Float = 10f.pow(decibels / 20)
