package com.garethsprice.browntown

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleService
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlin.math.min

/** Plays until told to stop, with the screen off and controls on the lock screen. */
class NoiseService : LifecycleService() {
    private val main = Handler(Looper.getMainLooper())
    private lateinit var audio: AudioManager
    private lateinit var session: MediaSession
    private lateinit var wakeLock: PowerManager.WakeLock
    private lateinit var focus: AudioFocusRequest

    private var engine: NoiseEngine? = null
    private var resumeAfterInterruption = false
    private var lastFailure = 0L
    private var failures = 0

    /** Whether Android lets us use the microphone for this run, screen off included. */
    private var canListen = false
    private var retry: Runnable? = null

    override fun onCreate() {
        super.onCreate()
        Player.load(this)
        audio = getSystemService(AudioManager::class.java)
        wakeLock = getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "BrownTown:noise")
            .apply { setReferenceCounted(false) }
        focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build(),
            )
            .setOnAudioFocusChangeListener(::onFocusChange, main)
            .build()
        session = MediaSession(this, "BrownTown").apply {
            setCallback(
                object : MediaSession.Callback() {
                    override fun onPlay() = play()
                    override fun onPause() = stop()
                    override fun onStop() = stop()
                },
                main,
            )
            setMetadata(
                MediaMetadata.Builder()
                    .putString(MediaMetadata.METADATA_KEY_TITLE, "Brown Noise")
                    .putString(MediaMetadata.METADATA_KEY_ARTIST, getString(R.string.app_name))
                    .putLong(MediaMetadata.METADATA_KEY_DURATION, -1)
                    .build(),
            )
            isActive = true
        }
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, "Playing", NotificationManager.IMPORTANCE_LOW),
        )
        ContextCompat.registerReceiver(
            this, unplugged, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY),
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        lifecycleScope.launch {
            Player.state.map { it.tone }.distinctUntilChanged().collect { engine?.tone = it }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        super.onStartCommand(intent, flags, startId)
        when (intent?.action) {
            PLAY -> play()
            STOP -> stop()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        cancelRetry()
        engine?.cut()
        engine = null
        unregisterReceiver(unplugged)
        audio.abandonAudioFocusRequest(focus)
        session.release()
        getSystemService(NotificationManager::class.java).cancel(NOTIFICATION)
        wakeLock.release()
        Player.update { it.copy(isPlaying = false, isWaiting = false, isListening = false) }
        super.onDestroy()
    }

    /** Swiping the app away while it's stopped should leave nothing behind. */
    override fun onTaskRemoved(rootIntent: Intent?) {
        if (engine == null && !resumeAfterInterruption && retry == null) stopSelf()
    }

    // Starting and stopping

    private fun play() {
        val wasInterrupted = resumeAfterInterruption
        Player.update {
            it.copy(
                phrase = if (it.isPlaying) it.phrase else LAUNCH_PHRASES.random(),
            )
        }
        // Android insists on this straight after the service starts.
        try {
            canListen = goForeground(Player.state.value.matchesRoom)
        } catch (e: IllegalStateException) {
            Log.w(TAG, "Not allowed to start in the background", e)
            stop()
            Player.update { it.copy(phrase = "Open Brown Town and press play to start.") }
            return
        }
        if (audio.requestAudioFocus(focus) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
            halt()
            Player.update { it.copy(phrase = "Another app is using the sound right now. Try again after.") }
            // Pressing play during a call shouldn't stop us starting again after it.
            if (wasInterrupted) waitForInterruption() else leaveForeground()
            return
        }
        startEngine()
    }

    /** Carries on after something else stopped the sound, trying again if it must. */
    private fun startEngine(retriesLeft: Int = 0) {
        cancelRetry()
        engine?.fadeOut() // Any old run fades out while the new one fades in.
        engine = null
        resumeAfterInterruption = false
        val wantsRoom = Player.state.value.matchesRoom
        // Without the microphone, never louder than what you were hearing.
        val fallback = min(Player.state.value.target, RoomFollower.START_LEVEL)
        // A new run starts quiet, whatever we heard before.
        Player.update { it.copy(target = RoomFollower.START_LEVEL, isLearning = true) }
        var listening = false
        try {
            if (wantsRoom && canListen) {
                listening = try {
                    engine = newEngine(RoomFollower(), RoomFollower.LOUDEST).also { it.start() }
                    true
                } catch (e: Exception) {
                    Log.w(TAG, "No microphone", e)
                    false
                }
            }
            // Sleep comes first: without a microphone, play at a steady level.
            if (!listening) {
                engine = newEngine(null, if (wantsRoom) fallback else RoomFollower.LOUDEST).also { it.start() }
            }
        } catch (e: Exception) {
            Log.e(TAG, "Couldn't start", e)
            engine = null
            halt()
            Player.update { it.copy(phrase = "Couldn't start the noise. ${e.message.orEmpty()}") }
            if (retriesLeft > 0) {
                startAgainLater(1_000L shl (RETRIES - retriesLeft), retriesLeft - 1)
            } else {
                leaveForeground()
            }
            return
        }
        wakeLock.acquire()
        Player.update {
            it.copy(
                isPlaying = true,
                isWaiting = false,
                isListening = listening,
                notice = if (wantsRoom && !listening) {
                    "Can't use the microphone right now, so the volume is staying steady."
                } else {
                    null
                },
            )
        }
        showState()
    }

    /** Only after [halt]. */
    private fun startAgainLater(delay: Long, retriesLeft: Int) {
        retry = Runnable { startEngine(retriesLeft) }.also { main.postDelayed(it, delay) }
        wakeLock.acquire()
        Player.update { it.copy(isWaiting = true, phrase = "The sound dropped out. Trying again…") }
        showState()
    }

    /** Only after [halt]. */
    private fun waitForInterruption() {
        resumeAfterInterruption = true
        Player.update { it.copy(isWaiting = true, phrase = "Paused. Carries on after the call or alarm.") }
        showState()
    }

    private fun cancelRetry() {
        retry?.let(main::removeCallbacks)
        retry = null
    }

    private fun newEngine(follower: RoomFollower?, steadyLevel: Float): NoiseEngine {
        lateinit var made: NoiseEngine
        made = NoiseEngine(
            context = this,
            follower = follower,
            steadyLevel = steadyLevel,
            tone = Player.state.value.tone,
            onRoom = { target, isLearning ->
                Player.update { it.copy(target = target, isLearning = isLearning) }
            },
            onDeaf = {
                main.post {
                    if (engine === made) {
                        canListen = false
                        startEngine(RETRIES)
                    }
                }
            },
            onFailure = { main.post { if (engine === made) recover() } },
        )
        return made
    }

    /** The sound system restarted, or the microphone went away. Carry on if we can. */
    private fun recover() {
        val now = SystemClock.elapsedRealtime()
        val tooSoon = lastFailure > 0 && now - lastFailure < 90_000
        lastFailure = now
        engine?.fadeOut()
        engine = null
        // Failing again straight away: drop the microphone rather than loop.
        failures = if (tooSoon) failures + 1 else 0
        if (failures == 0) return startEngine(RETRIES)
        canListen = false
        halt()
        // It starts but keeps failing, so leave longer and longer gaps.
        startAgainLater(1_000L shl min(failures, RETRIES), RETRIES)
    }

    private fun stop() {
        Player.update { if (it.isWaiting) it.copy(phrase = READY) else it }
        engine?.fadeOut() // It finishes the fade by itself.
        engine = null
        halt()
        Player.update { it.copy(target = RoomFollower.START_LEVEL) }
        audio.abandonAudioFocusRequest(focus)
        leaveForeground()
    }

    /** Ends the sound but stays in the foreground, in case we carry on soon. */
    private fun halt() {
        cancelRetry()
        engine?.cut()
        engine = null
        resumeAfterInterruption = false
        wakeLock.release()
        Player.update { it.copy(isPlaying = false, isWaiting = false, isListening = false, notice = null) }
        showState()
    }

    // Calls, alarms and headphones

    private fun onFocusChange(change: Int) {
        when (change) {
            AudioManager.AUDIOFOCUS_LOSS -> stop()
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> if (engine != null || retry != null) {
                halt()
                waitForInterruption()
            }
            AudioManager.AUDIOFOCUS_GAIN -> if (resumeAfterInterruption) {
                Player.update { it.copy(phrase = LAUNCH_PHRASES.random()) }
                startEngine(RETRIES)
            }
        }
    }

    private val unplugged = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            // Headphones came out: don't play to the whole cabin, even for a fade.
            engine?.cut()
            stop()
        }
    }

    // Notification and lock screen

    /** Returns whether we may use the microphone with the screen off. */
    private fun goForeground(wantsMicrophone: Boolean): Boolean {
        val playback = ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
        val hasPermission = checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED
        if (wantsMicrophone && hasPermission) {
            try {
                val type = if (Build.VERSION.SDK_INT >= 30) {
                    playback or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                } else {
                    playback
                }
                startForeground(NOTIFICATION, notification(true), type)
                return true
            } catch (e: SecurityException) {
                // Android only allows this when started from the screen or a tap.
                Log.w(TAG, "Microphone not allowed in the background", e)
            }
        }
        startForeground(NOTIFICATION, notification(true), playback)
        return false
    }

    private fun leaveForeground() = stopForeground(STOP_FOREGROUND_DETACH)

    @SuppressLint("NotificationPermission") // Media player notifications are exempt.
    private fun showState() {
        val state = Player.state.value
        val isActive = state.isPlaying || state.isWaiting // Either way, offer Stop.
        session.setPlaybackState(
            PlaybackState.Builder()
                .setActions(
                    PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or
                        PlaybackState.ACTION_PLAY_PAUSE or PlaybackState.ACTION_STOP,
                )
                .setState(
                    when {
                        state.isPlaying -> PlaybackState.STATE_PLAYING
                        state.isWaiting -> PlaybackState.STATE_BUFFERING
                        else -> PlaybackState.STATE_PAUSED
                    },
                    PlaybackState.PLAYBACK_POSITION_UNKNOWN, if (state.isPlaying) 1f else 0f,
                )
                .build(),
        )
        getSystemService(NotificationManager::class.java).notify(NOTIFICATION, notification(isActive))
    }

    private fun notification(isPlaying: Boolean): Notification {
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE,
        )
        val action = if (isPlaying) {
            val stop = PendingIntent.getService(this, 1, Player.intent(this, STOP), PendingIntent.FLAG_IMMUTABLE)
            Notification.Action.Builder(Icon.createWithResource(this, R.drawable.ic_pause), "Stop", stop)
        } else {
            val play = PendingIntent.getForegroundService(
                this, 2, Player.intent(this, PLAY), PendingIntent.FLAG_IMMUTABLE,
            )
            Notification.Action.Builder(Icon.createWithResource(this, R.drawable.ic_play), "Play", play)
        }
        return Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_moon)
            .setContentTitle("Brown Noise")
            .setContentText(getString(R.string.app_name))
            .setContentIntent(open)
            .setOngoing(isPlaying)
            .setShowWhen(false)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .addAction(action.build())
            .setStyle(
                Notification.MediaStyle()
                    .setMediaSession(session.sessionToken)
                    .setShowActionsInCompactView(0),
            )
            .build()
    }

    companion object {
        const val PLAY = "com.garethsprice.browntown.PLAY"
        const val STOP = "com.garethsprice.browntown.STOP"
        private const val TAG = "BrownTown"
        private const val CHANNEL = "playing"
        private const val NOTIFICATION = 1
        private const val RETRIES = 6 // About a minute in all.
    }
}
