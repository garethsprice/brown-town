package com.garethsprice.browntown

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.sqrt
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The same checks as the iOS tests, so the two versions behave alike. */
class SoundTest {
    private val rate = 48_000.0

    private fun samples(tone: Float, seconds: Int): FloatArray {
        val noise = BrownNoiseGenerator(rate, 42, tone)
        repeat(48_000) { noise.next() }
        return FloatArray(48_000 * seconds) { noise.next() }
    }

    private fun power(x: FloatArray, frequency: Double): Double {
        val size = 4_800
        val k = 2 * cos(2 * PI * frequency / rate)
        var total = 0.0
        for (start in 0 until x.size - size step size) {
            var s1 = 0.0
            var s2 = 0.0
            for (i in 0 until size) {
                val s0 = x[start + i] * (0.5 - 0.5 * cos(2 * PI * i / size)) + k * s1 - s2
                s2 = s1
                s1 = s0
            }
            total += s1 * s1 + s2 * s2 - k * s1 * s2
        }
        return total
    }

    @Test fun loudnessStaysTheSameAcrossTones() {
        for (tone in listOf(0f, 0.25f, 0.5f, 1f)) {
            val x = samples(tone, 60)
            assertEquals(0.2, sqrt(x.sumOf { it.toDouble() * it } / x.size), 0.02)
            assertTrue(x.all { abs(it) <= 1 })
        }
    }

    @Test fun fallsSixDecibelsPerOctave() {
        val x = samples(Tone.STANDARD, 60)
        assertEquals(6.0, 10 * log10(power(x, 500.0) / power(x, 4_000.0)) / 3, 0.5)
    }

    @Test fun changingToneDoesNotClick() {
        val noise = BrownNoiseGenerator(rate, 7, 0f)
        var last = 0f
        for (i in 0 until 480_000) {
            if (i % 512 == 0) noise.setTone((i / 512 % 2).toFloat())
            val sample = noise.next()
            assertTrue(abs(sample - last) < 0.165f)
            last = sample
        }
    }

    @Test fun microphoneBarelyHearsOurOwnNoise() {
        val x = samples(Tone.STANDARD, 10)
        val gaps = GapFilter(rate)
        val plain = RoomMeter(rate).process(x)
        val cut = RoomMeter(rate).process(FloatArray(x.size) { gaps.process(x[it]) })
        for (i in plain.indices) assertTrue("${plain[i] - cut[i]}", plain[i] - cut[i] > 22)
    }

    /** Plays into a made-up room and feeds the microphone back in. */
    private fun simulate(seconds: Int, echo: Float, room: (Double) -> Float): FloatArray {
        val noise = BrownNoiseGenerator(rate, 11)
        val outside = BrownNoiseGenerator(rate, 99, 1f)
        val gaps = GapFilter(rate)
        val meter = RoomMeter(rate)
        val follower = RoomFollower()
        val curve = GentleCurve(RoomFollower.START_LEVEL)
        var target = RoomFollower.START_LEVEL
        val mic = FloatArray(4_800)
        return FloatArray(seconds * 10) { step ->
            val level = curve.advance(target, 0.1)
            val gain = linearGain(level) * echo
            val outsideGain = room(step / 10.0) / BrownNoiseGenerator.TARGET_RMS
            for (i in mic.indices) mic[i] = gaps.process(noise.next()) * gain + outside.next() * outsideGain
            target = follower.update(meter.process(mic), 0.1)
            level
        }
    }

    @Test fun steadyRoomLeavesVolumeAlone() {
        for (level in simulate(60, 0.1f) { 0.003f }) assertEquals(RoomFollower.START_LEVEL, level, 1.5f)
    }

    @Test fun suddenNoiseIsCoveredQuicklyThenEasesOff() {
        val levels = simulate(110, 0.1f) { if (it >= 10 && it < 15) 0.06f else 0.003f }
        assertTrue(levels[115] > -5)
        assertTrue(levels[300] > -5)
        assertEquals(RoomFollower.START_LEVEL, levels.last(), 1.5f)
        for (i in 1 until levels.size) {
            assertTrue("rises smoothly", levels[i] - levels[i - 1] < 2)
            assertTrue("falls gently", levels[i - 1] - levels[i] < 0.1)
        }
    }

    @Test fun neverChasesItsOwnSound() {
        for (echo in listOf(0.3f, 1f)) {
            val levels = simulate(150, echo) { if (it >= 10 && it < 13) 0.2f else 0.0001f }
            assertTrue(levels[130] > -6)
            assertTrue(levels.last() < RoomFollower.START_LEVEL + 2)
        }
    }

    @Test fun mutedMicrophoneChangesNothing() {
        val levels = simulate(40, 0f) { if (it < 20) 0.003f else 0f }
        for (level in levels) assertEquals(RoomFollower.START_LEVEL, level, 1.5f)
    }
}
