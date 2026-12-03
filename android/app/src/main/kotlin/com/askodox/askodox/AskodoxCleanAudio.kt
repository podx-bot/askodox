package com.askodox.askodox

import android.content.Context
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.AutomaticGainControl
import android.media.audiofx.NoiseSuppressor
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.ByteBuffer

/**
 * Creator Camera noise filter (owner 2026-12-03): the camera records the PICTURE only, and this records the sound
 * through the phone's own voice path (AudioSource.VOICE_COMMUNICATION = the path calls use, where the phone's noise
 * suppressor / echo canceller / gain control run), then [mux] puts the clean sound under the video in ONE mp4.
 * Nothing leaves the phone. Pause / resume follow the video. A phone without the effects still records normally;
 * `available` tells the app honestly what the phone offers.
 */
object AskodoxCleanAudio {
    private const val CHANNEL = "com.askodox.app/clean_audio"
    private var recorder: MediaRecorder? = null
    private var file: File? = null

    fun register(context: Context, messenger: BinaryMessenger) {
        val app = context.applicationContext
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "available" -> result.success(
                    mapOf(
                        "noise" to NoiseSuppressor.isAvailable(),
                        "echo" to AcousticEchoCanceler.isAvailable(),
                        "gain" to AutomaticGainControl.isAvailable(),
                        "pause" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N),
                    ),
                )
                "start" -> result.success(start(app))
                "pause" -> result.success(pause())
                "resume" -> result.success(resume())
                "stop" -> result.success(stop())
                "cancel" -> {
                    cancel()
                    result.success(true)
                }
                "mux" -> {
                    val video = call.argument<String>("video").orEmpty()
                    val audio = call.argument<String>("audio").orEmpty()
                    val out = call.argument<String>("out").orEmpty()
                    // Off the main thread: a long video takes a few seconds.
                    Thread {
                        val ok = mux(video, audio, out)
                        android.os.Handler(android.os.Looper.getMainLooper()).post { result.success(ok) }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun start(context: Context): Boolean {
        cancel()
        val out = File(context.cacheDir, "clean-${System.currentTimeMillis()}.m4a")
        val rec = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) MediaRecorder(context) else @Suppress("DEPRECATION") MediaRecorder()
        return try {
            rec.setAudioSource(MediaRecorder.AudioSource.VOICE_COMMUNICATION)
            rec.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            rec.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            rec.setAudioChannels(1)
            rec.setAudioSamplingRate(44100)
            rec.setAudioEncodingBitRate(128_000)
            rec.setOutputFile(out.absolutePath)
            rec.prepare()
            rec.start()
            recorder = rec
            file = out
            true
        } catch (e: Exception) {
            runCatching { rec.release() }
            out.delete()
            false
        }
    }

    private fun pause(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return false
        return runCatching { recorder?.pause(); recorder != null }.getOrDefault(false)
    }

    private fun resume(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return false
        return runCatching { recorder?.resume(); recorder != null }.getOrDefault(false)
    }

    /** Stops and returns the sound file's path ("" when nothing usable was recorded). */
    private fun stop(): String {
        val rec = recorder ?: return ""
        val out = file
        recorder = null
        file = null
        val ok = runCatching { rec.stop() }.isSuccess
        runCatching { rec.release() }
        return if (ok && out != null && out.isFile && out.length() > 0) out.absolutePath else ""
    }

    private fun cancel() {
        recorder?.let { rec ->
            runCatching { rec.stop() }
            runCatching { rec.release() }
        }
        recorder = null
        file?.delete()
        file = null
    }

    /** The video track of [video] + the audio track of [audio] -> [out]. The shorter one decides the length. */
    private fun mux(video: String, audio: String, out: String): Boolean {
        val vx = MediaExtractor()
        val ax = MediaExtractor()
        var muxer: MediaMuxer? = null
        return try {
            vx.setDataSource(video)
            ax.setDataSource(audio)
            val vTrack = (0 until vx.trackCount).firstOrNull {
                vx.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true
            } ?: return false
            val aTrack = (0 until ax.trackCount).firstOrNull {
                ax.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: return false
            vx.selectTrack(vTrack)
            ax.selectTrack(aTrack)
            val vFormat = vx.getTrackFormat(vTrack)
            val m = MediaMuxer(out, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            muxer = m
            // Keep the picture the right way up.
            val rotation = runCatching {
                val retriever = android.media.MediaMetadataRetriever()
                retriever.setDataSource(video)
                val deg = retriever.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
                retriever.release()
                deg
            }.getOrDefault(0)
            m.setOrientationHint(rotation)
            val outV = m.addTrack(vFormat)
            val outA = m.addTrack(ax.getTrackFormat(aTrack))
            m.start()
            val buffer = ByteBuffer.allocate(2 * 1024 * 1024)
            val info = MediaCodec.BufferInfo()
            var videoEnd = 0L
            while (true) {
                info.offset = 0
                info.size = vx.readSampleData(buffer, 0)
                if (info.size < 0) break
                info.presentationTimeUs = vx.sampleTime
                info.flags = vx.sampleFlags
                videoEnd = maxOf(videoEnd, info.presentationTimeUs)
                m.writeSampleData(outV, buffer, info)
                vx.advance()
            }
            while (true) {
                info.offset = 0
                info.size = ax.readSampleData(buffer, 0)
                if (info.size < 0) break
                info.presentationTimeUs = ax.sampleTime
                if (info.presentationTimeUs > videoEnd) break
                info.flags = ax.sampleFlags
                m.writeSampleData(outA, buffer, info)
                ax.advance()
            }
            m.stop()
            File(out).length() > 0
        } catch (e: Exception) {
            File(out).delete()
            false
        } finally {
            runCatching { muxer?.release() }
            runCatching { vx.release() }
            runCatching { ax.release() }
        }
    }
}
