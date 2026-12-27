package com.garethsprice.browntown

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioRouting
import android.media.AudioTrack
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.util.Log
import kotlin.concurrent.thread
import kotlin.random.Random

/**
 * One run of the noise, from fade in to fade out. Make a new one for each run.
 * With a [follower] it also listens to the room; without, it plays steadily at [steadyLevel] dB.
 */
class NoiseEngine(
    private val context: Context,
    private val follower: RoomFollower?,
    private val steadyLevel: Float,
    tone: Float,
    private val onRoom: (target: Float, isLearning: Boolean) -> Unit,
    private val onDeaf: () -> Unit,
    private val onFailure: () -> Unit,
) {
    @Volatile var tone = tone
        set(value) {
            if (value == field) return
            field = value
            follower?.relearn()
        }

    @Volatile private var isOn = true
    @Volatile private var isCut = false
    @Volatile private var target = RoomFollower.START_LEVEL

    /** Throws if the speaker, or the microphone when following the room, can't start. */
    fun start() {
        val microphone = if (follower != null) openMicrophone() else null
        val speaker = try {
            openSpeaker()
        } catch (e: Exception) {
            microphone?.release()
            throw e
        }
        // Moving to other headphones or speakers changes what the microphone hears of us.
        speaker.addOnRoutingChangedListener(
            AudioRouting.OnRoutingChangedListener { follower?.relearn() }, Handler(Looper.getMainLooper()),
        )
        thread(name = "noise") { play(speaker) }
        if (microphone != null && follower != null) {
            thread(name = "room") { listen(microphone, follower) }
        }
    }

    fun fadeOut() {
        isOn = false
    }

    /** Stops at once, with no fade. */
    fun cut() {
        isCut = true
        isOn = false
    }

    // Playing

    private fun openSpeaker(): AudioTrack {
        val bytesPerSecond = RATE * 2 * Float.SIZE_BYTES
        val listening = follower != null
        val track = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build(),
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setSampleRate(RATE)
                    .setEncoding(AudioFormat.ENCODING_PCM_FLOAT)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
                    .build(),
            )
            // Steady noise can sit in a big buffer all night, which saves battery.
            // Following the room needs a short one to react in time.
            .setBufferSizeInBytes(if (listening) bytesPerSecond / 8 else bytesPerSecond / 2)
            .setPerformanceMode(
                if (listening) AudioTrack.PERFORMANCE_MODE_NONE else AudioTrack.PERFORMANCE_MODE_POWER_SAVING,
            )
            .build()
        check(track.state == AudioTrack.STATE_INITIALIZED) { "The speaker isn't available." }
        return track
    }

    private fun play(track: AudioTrack) {
        Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
        val rate = RATE.toDouble()
        // Separate noise in each ear sounds wide on headphones.
        val left = BrownNoiseGenerator(rate, Random.nextLong(), tone)
        val right = BrownNoiseGenerator(rate, Random.nextLong(), tone)
        val listening = follower != null
        val leftGaps = GapFilter(rate)
        val rightGaps = GapFilter(rate)
        val curve = GentleCurve(RoomFollower.START_LEVEL)
        var volume = if (listening) linearGain(RoomFollower.START_LEVEL) else linearGain(steadyLevel)
        val fade = Fade(rate, FADE_SECONDS)
        var currentTone = tone
        val block = FloatArray(BLOCK * 2)
        var failed = false

        track.play()
        while (!isCut && (isOn || fade.gain > 0)) {
            if (tone != currentTone) {
                currentTone = tone
                left.setTone(currentTone)
                right.setTone(currentTone)
            }
            // Follow the curve once per block, in a straight line between points.
            var step = 0f
            if (listening) {
                step = (linearGain(curve.advance(target, BLOCK / rate)) - volume) / BLOCK
            }
            for (i in 0 until BLOCK) {
                var l = left.next()
                var r = right.next()
                SoundWindow.add(l, r)
                if (listening) {
                    l = leftGaps.process(l)
                    r = rightGaps.process(r)
                    volume += step
                }
                val gain = fade.next(isOn) * volume
                block[2 * i] = l * gain
                block[2 * i + 1] = r * gain
            }
            val written = track.write(block, 0, block.size, AudioTrack.WRITE_BLOCKING)
            if (written < 0) {
                Log.w(TAG, "Speaker failed: $written")
                failed = isOn
                isOn = false
                break
            }
        }
        if (isCut) track.pause() else runCatching { track.stop() }
        track.release()
        if (failed) onFailure()
    }

    // Listening

    @SuppressLint("MissingPermission") // The caller checks, and handles the exception.
    private fun openMicrophone(): AudioRecord {
        val audio = context.getSystemService(AudioManager::class.java)
        // Raw sound if the phone offers it: automatic gain would hide changes in level.
        val raw = audio.getProperty(AudioManager.PROPERTY_SUPPORT_AUDIO_SOURCE_UNPROCESSED) == "true"
        val record = AudioRecord.Builder()
            .setAudioSource(
                if (raw) MediaRecorder.AudioSource.UNPROCESSED else MediaRecorder.AudioSource.VOICE_RECOGNITION,
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setSampleRate(RATE)
                    .setEncoding(AudioFormat.ENCODING_PCM_FLOAT)
                    .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                    .build(),
            )
            .setBufferSizeInBytes(RATE * Float.SIZE_BYTES / 2)
            .build()
        try {
            // The phone's own microphone, so Bluetooth headphones stay in high quality.
            audio.getDevices(AudioManager.GET_DEVICES_INPUTS)
                .firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_MIC }
                ?.let { record.preferredDevice = it }
            record.startRecording()
            check(record.recordingState == AudioRecord.RECORDSTATE_RECORDING) { "The microphone is busy." }
            return record
        } catch (e: Exception) {
            record.release()
            throw e
        }
    }

    /** Turns microphone samples into a target level. The samples go no further. */
    private fun listen(record: AudioRecord, follower: RoomFollower) {
        val meter = RoomMeter(RATE.toDouble())
        val samples = FloatArray(RATE / 10)
        val audio = context.getSystemService(AudioManager::class.java)
        var phoneVolume = audio.getStreamVolume(AudioManager.STREAM_MUSIC)
        while (isOn) {
            val count = record.read(samples, 0, samples.size, AudioRecord.READ_BLOCKING)
            if (count < 0) {
                Log.w(TAG, "Microphone failed: $count")
                if (isOn) onFailure()
                break
            }
            if (count == 0) continue
            val volumeNow = audio.getStreamVolume(AudioManager.STREAM_MUSIC)
            if (volumeNow != phoneVolume) {
                phoneVolume = volumeNow
                follower.relearn()
            }
            target = follower.update(meter.process(samples, count), count.toDouble() / RATE)
            if (isOn) onRoom(target, follower.isLearning)
            if (isOn && follower.isDeaf) {
                Log.w(TAG, "The microphone delivers only silence")
                onDeaf()
                break
            }
        }
        runCatching { record.stop() }
        record.release()
    }

    private companion object {
        const val TAG = "BrownTown"
        const val RATE = 48_000
        const val BLOCK = 960 // 20 ms
        const val FADE_SECONDS = 0.6
    }
}
