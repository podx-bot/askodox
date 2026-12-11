package com.askodox.askodox

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.google.android.gms.tasks.Tasks
import com.google.android.gms.tflite.java.TfLite
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import org.tensorflow.lite.InterpreterApi
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.sqrt

/**
 * Camera AI (owner 2026-12-11, docs/designs/camera-ai-modes): the ON-PHONE object finder and sound finder.
 *
 * - The TFLite runtime comes from Google Play services (play-services-tflite-java, like the ML Kit models already in
 *   use), so the app does not carry it: the Play download does not grow. Phones without it answer "no_runtime" and the
 *   app keeps its motion-only modes.
 * - The two model files are downloaded by the app on first use (sha256 checked there) and given here by path.
 * - "detect": EfficientDet-Lite0 (COCO) on a 320x320 RGB picture. The model gives 19206 anchors x 90 scores; only
 *   anchors whose best score reaches minScore cross the channel, as [anchor, label, score, ty, tx, th, tw]. The Dart
 *   side decodes the boxes (tested there).
 * - "listen*" / "hear": the microphone (16 kHz mono) into a ring of 15600 samples; "hear" runs YAMNet on the newest
 *   window and returns the asked labels' scores and the loudness. Sound never leaves the phone and is never saved.
 * A call while the model is busy answers "busy" (the app skips that look, nothing queues).
 */
object AskodoxVision {
    private const val CHANNEL = "com.askodox.app/vision"
    private const val PERMISSION_CODE = 5311
    private const val SAMPLE_RATE = 16000
    private const val WINDOW = 15600
    private const val SIDE = 320

    private val lock = Any()
    private var runtime: String? = null // null = not tried, "ok", or the reason it failed
    private val models = mutableMapOf<String, InterpreterApi>()
    private val busy = mutableMapOf<String, AtomicBoolean>()

    private var record: AudioRecord? = null
    private var reader: Thread? = null
    private val ring = ShortArray(WINDOW)
    private var ringAt = 0
    private var ringFilled = 0

    fun register(activity: Activity, messenger: BinaryMessenger) {
        val queue = messenger.makeBackgroundTaskQueue()
        MethodChannel(messenger, CHANNEL, StandardMethodCodec.INSTANCE, queue).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "runtime" -> result.success(ensureRuntime(activity.applicationContext))
                    "load" -> result.success(
                        load(activity.applicationContext, call.argument<String>("kind") ?: "", call.argument<String>("path") ?: ""),
                    )
                    "detect" -> result.success(detect(call.argument<ByteArray>("rgb"), call.argument<Double>("minScore") ?: 0.3))
                    "listenStart" -> result.success(listenStart(activity))
                    "hear" -> result.success(hear(call.argument<List<Int>>("labels") ?: emptyList()))
                    "listenStop" -> {
                        listenStop()
                        result.success(true)
                    }
                    "close" -> {
                        dispose()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.success(mapOf("ok" to false, "error" to (e.message ?: e.javaClass.simpleName)))
            }
        }
    }

    fun dispose() {
        listenStop()
        synchronized(lock) {
            for (m in models.values) {
                try {
                    m.close()
                } catch (_: Exception) {
                }
            }
            models.clear()
        }
    }

    // ------------------------------------------------------------------------------------------ runtime / models

    private fun ensureRuntime(context: Context): String {
        synchronized(lock) {
            if (runtime == "ok") return "ok"
            runtime = try {
                Tasks.await(TfLite.initialize(context), 30, TimeUnit.SECONDS)
                "ok"
            } catch (e: Exception) {
                "no_runtime"
            }
            return runtime!!
        }
    }

    private fun load(context: Context, kind: String, path: String): Map<String, Any?> {
        if (kind != "detect" && kind != "sound") return mapOf("ok" to false, "error" to "kind")
        val rt = ensureRuntime(context)
        if (rt != "ok") return mapOf("ok" to false, "error" to rt)
        val file = File(path)
        if (!file.isFile) return mapOf("ok" to false, "error" to "no_file")
        synchronized(lock) {
            models.remove(kind)?.let {
                try {
                    it.close()
                } catch (_: Exception) {
                }
            }
            val options = InterpreterApi.Options()
                .setRuntime(InterpreterApi.Options.TfLiteRuntime.FROM_SYSTEM_ONLY)
                .setNumThreads(2)
            val model = InterpreterApi.create(file, options)
            models[kind] = model
            busy[kind] = AtomicBoolean(false)
            val outs = (0 until model.outputTensorCount).map { model.getOutputTensor(it).shape().toList() }
            return mapOf("ok" to true, "outputs" to outs)
        }
    }

    private inline fun <T> withModel(kind: String, run: (InterpreterApi) -> T): Any? {
        val model = synchronized(lock) { models[kind] } ?: return "not_loaded"
        val flag = busy[kind] ?: return "not_loaded"
        if (!flag.compareAndSet(false, true)) return "busy"
        try {
            return run(model)
        } finally {
            flag.set(false)
        }
    }

    // ------------------------------------------------------------------------------------------ detect

    private fun detect(rgb: ByteArray?, minScore: Double): Any? {
        if (rgb == null || rgb.size != SIDE * SIDE * 3) return mapOf("ok" to false, "error" to "size")
        return withModel("detect") { model ->
            val input = ByteBuffer.allocateDirect(rgb.size).order(ByteOrder.nativeOrder())
            input.put(rgb)
            input.rewind()
            // which output is the 90 scores and which the 4 box values (read from the shapes, not assumed)
            val shapes = (0 until model.outputTensorCount).map { model.getOutputTensor(it).shape() }
            val scoreAt = shapes.indexOfFirst { it.last() > 4 }
            val boxAt = shapes.indexOfFirst { it.last() == 4 }
            if (scoreAt < 0 || boxAt < 0) return@withModel mapOf("ok" to false, "error" to "outputs")
            val anchors = shapes[scoreAt][1]
            val labels = shapes[scoreAt][2]
            val scores = ByteBuffer.allocateDirect(anchors * labels * 4).order(ByteOrder.nativeOrder())
            val boxes = ByteBuffer.allocateDirect(anchors * 4 * 4).order(ByteOrder.nativeOrder())
            val started = System.nanoTime()
            model.runForMultipleInputsOutputs(arrayOf(input), mapOf(scoreAt to scores, boxAt to boxes))
            val ms = (System.nanoTime() - started) / 1_000_000
            scores.rewind()
            boxes.rewind()
            val s = scores.asFloatBuffer()
            val b = boxes.asFloatBuffer()
            val min = minScore.toFloat()
            val rows = ArrayList<List<Double>>()
            for (a in 0 until anchors) {
                var best = -1f
                var bestLabel = 0
                val base = a * labels
                for (l in 0 until labels) {
                    val v = s.get(base + l)
                    if (v > best) {
                        best = v
                        bestLabel = l
                    }
                }
                if (best >= min) {
                    val o = a * 4
                    rows.add(listOf(a.toDouble(), bestLabel.toDouble(), best.toDouble(),
                        b.get(o).toDouble(), b.get(o + 1).toDouble(), b.get(o + 2).toDouble(), b.get(o + 3).toDouble()))
                    if (rows.size >= 300) break
                }
            }
            mapOf("ok" to true, "rows" to rows, "ms" to ms)
        }
    }

    // ------------------------------------------------------------------------------------------ sound

    @SuppressLint("MissingPermission")
    private fun listenStart(activity: Activity): String {
        if (ContextCompat.checkSelfPermission(activity, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            activity.runOnUiThread {
                ActivityCompat.requestPermissions(activity, arrayOf(Manifest.permission.RECORD_AUDIO), PERMISSION_CODE)
            }
            return "permission"
        }
        synchronized(lock) {
            if (record != null) return "ok"
            val min = AudioRecord.getMinBufferSize(SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
            if (min <= 0) return "no_mic"
            val rec = try {
                AudioRecord(MediaRecorder.AudioSource.MIC, SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT, maxOf(min, SAMPLE_RATE))
            } catch (_: Exception) {
                return "no_mic"
            }
            if (rec.state != AudioRecord.STATE_INITIALIZED) {
                rec.release()
                return "mic_busy"
            }
            try {
                rec.startRecording()
            } catch (_: Exception) {
                rec.release()
                return "mic_busy"
            }
            if (rec.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                rec.release()
                return "mic_busy"
            }
            record = rec
            ringAt = 0
            ringFilled = 0
            val t = Thread {
                val chunk = ShortArray(1600)
                while (record === rec) {
                    val n = try {
                        rec.read(chunk, 0, chunk.size)
                    } catch (_: Exception) {
                        -1
                    }
                    if (n <= 0) {
                        if (n < 0) break
                        continue
                    }
                    synchronized(ring) {
                        for (i in 0 until n) {
                            ring[ringAt] = chunk[i]
                            ringAt = (ringAt + 1) % WINDOW
                        }
                        ringFilled = minOf(WINDOW, ringFilled + n)
                    }
                }
            }
            t.isDaemon = true
            t.name = "askodox-listen"
            reader = t
            t.start()
            return "ok"
        }
    }

    private fun listenStop() {
        synchronized(lock) {
            val rec = record ?: return
            record = null
            try {
                rec.stop()
            } catch (_: Exception) {
            }
            rec.release()
            reader = null
        }
    }

    private fun hear(labels: List<Int>): Any? {
        if (record == null) return mapOf("ok" to false, "error" to "not_listening")
        val samples = FloatArray(WINDOW)
        var sum = 0.0
        synchronized(ring) {
            if (ringFilled < WINDOW) return mapOf("ok" to false, "error" to "filling")
            for (i in 0 until WINDOW) {
                val v = ring[(ringAt + i) % WINDOW] / 32768f
                samples[i] = v
                sum += v * v
            }
        }
        val rms = sqrt(sum / WINDOW)
        return withModel("sound") { model ->
            val input = ByteBuffer.allocateDirect(WINDOW * 4).order(ByteOrder.nativeOrder())
            input.asFloatBuffer().put(samples)
            val classes = model.getOutputTensor(0).shape().last()
            val output = ByteBuffer.allocateDirect(classes * 4).order(ByteOrder.nativeOrder())
            model.run(input, output)
            output.rewind()
            val f = output.asFloatBuffer()
            val scores = HashMap<String, Double>()
            for (l in labels) if (l in 0 until classes) scores[l.toString()] = f.get(l).toDouble()
            mapOf("ok" to true, "scores" to scores, "rms" to rms)
        }
    }
}
