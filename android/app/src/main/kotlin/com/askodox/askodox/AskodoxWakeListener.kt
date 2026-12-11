package com.askodox.askodox

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.core.content.ContextCompat

/**
 * "Hey Asko" while the ASKODOX chat is on screen (owner 2026-12-08: "only while I am in the chat, never in the
 * background"). Android's own speech recogniser (on the phone when it can, free) listens in short rounds; every word
 * heard goes to Dart, which decides whether it was "Hey Asko". Flutter starts it only while the Home chat is in front
 * and idle, and stops it when the page / app changes, the screen locks, a voice turn starts or the reply speaks.
 * Nothing is recorded or kept; no service, no notification, nothing runs when ASKODOX is not on screen.
 */
object AskodoxWakeListener {
    private val main = Handler(Looper.getMainLooper())
    private var recognizer: SpeechRecognizer? = null
    private var running = false
    private var lang = "en"
    private var onWords: ((String, Boolean) -> Unit)? = null
    private var onLevel: ((Float) -> Unit)? = null
    private var onFail: ((Int) -> Unit)? = null
    private var preferOffline = true
    private var silenceMs = 1500L
    private var lastPartial = ""
    private var lastLevelAt = 0L
    private var fails = 0

    /** Each round gets a number; a late callback from an older recogniser (after stop / start) is ignored. */
    private var generation = 0

    fun available(context: Context): Boolean =
        SpeechRecognizer.isRecognitionAvailable(context) &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    /**
     * Starts listening rounds; false when the phone has no recogniser or the mic is not allowed.
     * The chat mic (speed fix 4, 2026-12-11) uses the same rounds to show words while the person speaks: it passes
     * [level] (mic loudness for the bars) and [error] (so Dart can fall back to the old recording) and asks for the
     * phone's best recogniser rather than the offline one.
     */
    fun start(
        context: Context,
        language: String,
        offline: Boolean = true,
        silence: Long = 1500L,
        level: ((Float) -> Unit)? = null,
        error: ((Int) -> Unit)? = null,
        words: (String, Boolean) -> Unit,
    ): Boolean {
        if (!available(context)) return false
        lang = language
        onWords = words
        onLevel = level
        onFail = error
        preferOffline = offline
        silenceMs = silence
        if (running) return true
        running = true
        fails = 0
        main.post { round(context.applicationContext) }
        return true
    }

    /**
     * The chat mic's Stop: no new rounds, and the round in progress gives its final words (more exact than the words
     * shown while speaking) before Dart calls [stop].
     */
    fun finish() {
        running = false
        main.post { try { recognizer?.stopListening() } catch (_: Exception) {} }
    }

    fun stop() {
        running = false
        generation++
        onWords = null
        onLevel = null
        onFail = null
        main.removeCallbacksAndMessages(null)
        main.post { release() }
    }

    private fun release() {
        try { recognizer?.cancel() } catch (_: Exception) {}
        try { recognizer?.destroy() } catch (_: Exception) {}
        recognizer = null
    }

    private fun locale(code: String): String = when (code) {
        "te" -> "te-IN"; "hi" -> "hi-IN"; "ta" -> "ta-IN"; "kn" -> "kn-IN"; "ml" -> "ml-IN"; "mr" -> "mr-IN"
        "bn" -> "bn-IN"; "gu" -> "gu-IN"; "pa" -> "pa-IN"; "ur" -> "ur-IN"; "or" -> "or-IN"
        else -> "en-IN"
    }

    private fun again(context: Context, delayMs: Long) {
        if (!running) return
        main.postDelayed({ round(context) }, delayMs)
    }

    private fun round(context: Context) {
        if (!running) return
        release()
        val gen = ++generation
        val r = try { SpeechRecognizer.createSpeechRecognizer(context) } catch (_: Exception) { null }
        if (r == null) { running = false; onFail?.invoke(-1); return }
        recognizer = r
        lastPartial = ""
        r.setRecognitionListener(object : RecognitionListener {
            override fun onReadyForSpeech(params: Bundle?) { if (gen == generation) fails = 0 }
            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(rmsdB: Float) {
                if (gen != generation) return
                val now = android.os.SystemClock.uptimeMillis()
                if (now - lastLevelAt < 100) return // about 10 a second is plenty for the bars
                lastLevelAt = now
                onLevel?.invoke(rmsdB)
            }
            override fun onBufferReceived(buffer: ByteArray?) {}
            override fun onEndOfSpeech() {}
            override fun onEvent(eventType: Int, params: Bundle?) {}
            override fun onPartialResults(partialResults: Bundle?) {
                if (gen != generation) return
                val text = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                if (!text.isNullOrBlank()) { lastPartial = text; onWords?.invoke(text, false) }
            }
            override fun onResults(results: Bundle?) {
                if (gen != generation) return
                val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                // Some phones end a round with an empty result after showing words: the last words shown count.
                val heard = if (!text.isNullOrBlank()) text else lastPartial
                if (heard.isNotBlank()) onWords?.invoke(heard, true)
                lastPartial = ""
                again(context, 250)
            }
            override fun onError(error: Int) {
                if (gen != generation) return
                // No speech / timeout = a quiet room: listen again. Busy / other errors: back off, stop after many.
                val quiet = error == SpeechRecognizer.ERROR_NO_MATCH || error == SpeechRecognizer.ERROR_SPEECH_TIMEOUT
                if (!quiet) { fails++; onFail?.invoke(error) }
                if (lastPartial.isNotBlank()) { onWords?.invoke(lastPartial, true); lastPartial = "" }
                if (error == SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS || fails > 6) {
                    running = false
                    release()
                    onFail?.invoke(-1)
                    return
                }
                again(context, if (quiet) 300L else 1500L * fails)
            }
        })
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale(lang))
            .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            .putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, preferOffline)
            .putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            .putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, silenceMs)
            .putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS, silenceMs)
        try { r.startListening(intent) } catch (_: Exception) { fails++; again(context, 1500) }
    }
}
