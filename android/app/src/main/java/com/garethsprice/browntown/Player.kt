package com.garethsprice.browntown

import android.content.Context
import android.content.Intent
import androidx.core.content.ContextCompat
import androidx.core.content.edit
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlin.math.roundToInt

data class PlayerState(
    val isPlaying: Boolean = false,
    /** Interrupted or retrying, and due to carry on by itself. Stop cancels it. */
    val isWaiting: Boolean = false,
    val phrase: String = READY,
    val tone: Float = Tone.STANDARD,
    /** The setting. [isListening] says whether the microphone is really in use. */
    val matchesRoom: Boolean = false,
    val isListening: Boolean = false,
    val isLearning: Boolean = true,
    val target: Float = RoomFollower.START_LEVEL,
    val notice: String? = null,
    /** Whether Match the room has ever been on. After that it needs no explaining. */
    val knowsRoom: Boolean = false,
) {
    /** One short line, or nothing. */
    val roomStatus: String
        get() {
            val change = (target - RoomFollower.START_LEVEL).roundToInt()
            return when {
                notice != null -> notice
                !matchesRoom -> if (knowsRoom) "" else ROOM_EXPLAINED
                !isListening -> "Starts listening when you press play."
                isLearning -> "Learning how your room sounds…"
                change > 0 -> "Room got louder. Playing $change dB louder."
                change < 0 -> "Room got quieter. Playing ${-change} dB softer."
                else -> "Listening. Set your volume now."
            }
        }
}

const val READY = "Tap the sun to drift off."
const val ROOM_EXPLAINED = "Uses the microphone to play louder when the room gets louder. Nothing is recorded."

/** What the screen shows and asks for. [NoiseService] does the playing. */
object Player {
    private val mutableState = MutableStateFlow(PlayerState())
    val state: StateFlow<PlayerState> = mutableState.asStateFlow()

    private var isLoaded = false

    fun load(context: Context) {
        if (isLoaded) return
        isLoaded = true
        val saved = settings(context)
        update {
            it.copy(
                tone = saved.getFloat("tone", Tone.STANDARD),
                matchesRoom = saved.getBoolean("matchesRoom", false),
                knowsRoom = saved.getBoolean("knowsRoom", saved.contains("matchesRoom")),
            )
        }
    }

    fun update(change: (PlayerState) -> PlayerState) = mutableState.update(change)

    fun toggle(context: Context) {
        if (state.value.isPlaying || state.value.isWaiting) send(context, NoiseService.STOP) else play(context)
    }

    fun setTone(context: Context, tone: Float) {
        update { it.copy(tone = tone) }
        settings(context).edit { putFloat("tone", tone) }
    }

    fun setMatchesRoom(context: Context, on: Boolean) {
        update { it.copy(matchesRoom = on, notice = null, knowsRoom = true) }
        settings(context).edit {
            putBoolean("matchesRoom", on)
            putBoolean("knowsRoom", true)
        }
        if (state.value.isPlaying) play(context) // Starts again in the new mode.
    }

    private fun play(context: Context) =
        ContextCompat.startForegroundService(context, intent(context, NoiseService.PLAY))

    private fun send(context: Context, action: String) {
        context.startService(intent(context, action))
    }

    fun intent(context: Context, action: String): Intent =
        Intent(context, NoiseService::class.java).setAction(action)

    private fun settings(context: Context) =
        context.applicationContext.getSharedPreferences("settings", Context.MODE_PRIVATE)
}
