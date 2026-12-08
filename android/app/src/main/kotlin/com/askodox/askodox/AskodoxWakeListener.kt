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
    private var fails = 0

    fun available(context: Context): Boolean =
        SpeechRecognizer.isRecognitionAvailable(context) &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    /** Starts listening rounds; false when the phone has no recogniser or the mic is not allowed. */
    fun start(context: Context, language: String, words: (String, Boolean) -> Unit): Boolean {
        if (!available(context)) return false
        lang = language
        onWords = words
        if (running) return true
        running = true
        fails = 0
        main.post { round(context.applicationContext) }
        return true
    }

    fun stop() {
        running = false
        onWords = null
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
        val r = try { SpeechRecognizer.createSpeechRecognizer(context) } catch (_: Exception) { null }
        if (r == null) { running = false; return }
        recognizer = r
        r.setRecognitionListener(object : RecognitionListener {
            override fun onReadyForSpeech(params: Bundle?) { fails = 0 }
            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(rmsdB: Float) {}
            override fun onBufferReceived(buffer: ByteArray?) {}
            override fun onEndOfSpeech() {}
            override fun onEvent(eventType: Int, params: Bundle?) {}
            override fun onPartialResults(partialResults: Bundle?) {
                val text = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                if (!text.isNullOrBlank()) onWords?.invoke(text, false)
            }
            override fun onResults(results: Bundle?) {
                val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                if (!text.isNullOrBlank()) onWords?.invoke(text, true)
                again(context, 250)
            }
            override fun onError(error: Int) {
                // No speech / timeout = a quiet room: listen again. Busy / other errors: back off, stop after many.
                val quiet = error == SpeechRecognizer.ERROR_NO_MATCH || error == SpeechRecognizer.ERROR_SPEECH_TIMEOUT
                if (!quiet) fails++
                if (error == SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS || fails > 6) { running = false; release(); return }
                again(context, if (quiet) 300L else 1500L * fails)
            }
        })
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale(lang))
            .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            .putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            .putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            .putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 1500L)
            .putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS, 1500L)
        try { r.startListening(intent) } catch (_: Exception) { fails++; again(context, 1500) }
    }
}
