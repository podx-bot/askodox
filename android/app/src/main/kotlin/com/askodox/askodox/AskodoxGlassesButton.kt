package com.askodox.askodox

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.KeyEvent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Glasses Mode (owner 2026-12-03): the play / pause key of ANY Bluetooth glasses, earbuds or neckband becomes
 * the ASKODOX "listen" button. No glasses SDK: the device sends the ordinary media key, and ASKODOX holds a media
 * session so Android hands that key to us.
 *
 *  - Only while the person turned the mode ON in the app AND ASKODOX is on screen (Flutter cannot record in the
 *    background; MainActivity already cancels a recording when the app leaves the screen). Leaving the screen
 *    releases the session, so the key plays / pauses music in other apps again.
 *  - Android gives the media key to the app that played sound last; arming plays half a second of silence so
 *    ASKODOX is that app (every spoken reply keeps it that way).
 *  - Keys: play / pause / play-pause / headset hook (one press; repeats and presses < 600 ms apart are dropped).
 *    Next / previous track are left alone.
 *  - Nothing is recorded or sent here: Dart decides what a press does (listen, "I'm done", stop speaking).
 */
object AskodoxGlassesButton {
    private const val CHANNEL = "com.askodox.app/glasses"
    private const val GAP_MS = 600L
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var session: MediaSession? = null
    private var enabled = false
    private var inFront = false
    private var lastPress = 0L
    private var presses = 0

    fun register(activity: Activity, messenger: BinaryMessenger) {
        val ch = MethodChannel(messenger, CHANNEL)
        channel = ch
        val context = activity.applicationContext
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "setEnabled" -> {
                    enabled = call.argument<Boolean>("on") == true
                    if (enabled && inFront) arm(context) else disarm()
                    result.success(status())
                }
                "status" -> result.success(status())
                else -> result.notImplemented()
            }
        }
    }

    private fun status(): Map<String, Any> = mapOf(
        "enabled" to enabled,
        "armed" to (session?.isActive == true),
        "presses" to presses,
    )

    fun onResume(context: Context) {
        inFront = true
        if (enabled) arm(context.applicationContext)
    }

    fun onPause() {
        inFront = false
        disarm()
    }

    fun onDestroy() {
        disarm()
        channel = null
    }

    /** MainActivity.dispatchKeyEvent: a wired / Bluetooth key that reached the window first. True = taken. */
    fun onKey(event: KeyEvent): Boolean {
        if (!enabled || !inFront || !isListenKey(event.keyCode)) return false
        if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) press("window")
        return true
    }

    private fun isListenKey(code: Int): Boolean = when (code) {
        KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, KeyEvent.KEYCODE_MEDIA_PLAY, KeyEvent.KEYCODE_MEDIA_PAUSE,
        KeyEvent.KEYCODE_HEADSETHOOK -> true
        else -> false
    }

    private fun press(source: String) {
        val now = SystemClock.elapsedRealtime()
        if (now - lastPress < GAP_MS) return
        lastPress = now
        presses++
        main.post { channel?.invokeMethod("press", mapOf("source" to source, "count" to presses)) }
    }

    private fun arm(context: Context) {
        val s = session ?: MediaSession(context, "AskodoxGlasses").also { created ->
            created.setCallback(object : MediaSession.Callback() {
                override fun onMediaButtonEvent(intent: Intent): Boolean {
                    val key = keyOf(intent) ?: return false
                    if (!isListenKey(key.keyCode)) return false
                    if (key.action == KeyEvent.ACTION_DOWN && key.repeatCount == 0) press("session")
                    return true
                }

                // Some Bluetooth stacks call these directly instead of sending a key.
                override fun onPlay() = press("play")
                override fun onPause() = press("pause")
            }, main)
            session = created
        }
        @Suppress("DEPRECATION")
        s.setFlags(MediaSession.FLAG_HANDLES_MEDIA_BUTTONS or MediaSession.FLAG_HANDLES_TRANSPORT_CONTROLS)
        s.setPlaybackState(
            PlaybackState.Builder()
                .setActions(PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_PLAY_PAUSE)
                .setState(PlaybackState.STATE_PLAYING, 0L, 1f)
                .build(),
        )
        s.isActive = true
        playSilence()
    }

    private fun disarm() {
        val s = session ?: return
        try {
            s.isActive = false
            s.release()
        } catch (_: Exception) {
        }
        session = null
    }

    private fun keyOf(intent: Intent): KeyEvent? =
        if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(Intent.EXTRA_KEY_EVENT, KeyEvent::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(Intent.EXTRA_KEY_EVENT)
        }

    /** Half a second of silence as media sound, so Android routes the next media key to ASKODOX. */
    private fun playSilence() {
        Thread {
            var track: AudioTrack? = null
            try {
                val rate = 16000
                val samples = ShortArray(rate / 2)
                track = AudioTrack.Builder()
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                            .build(),
                    )
                    .setAudioFormat(
                        AudioFormat.Builder()
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .setSampleRate(rate)
                            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                            .build(),
                    )
                    .setTransferMode(AudioTrack.MODE_STATIC)
                    .setBufferSizeInBytes(samples.size * 2)
                    .build()
                track.write(samples, 0, samples.size)
                track.play()
                Thread.sleep(600)
            } catch (_: Exception) {
            } finally {
                try {
                    track?.stop()
                } catch (_: Exception) {
                }
                track?.release()
            }
        }.start()
    }
}
