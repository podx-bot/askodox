package com.askodox.askodox

import android.content.Context
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.AudioEffect
import android.media.audiofx.AutomaticGainControl
import android.media.audiofx.NoiseSuppressor
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Creator Camera noise filter: the camera records the PICTURE only and this records the sound, then [mux] puts the clean
 * sound under the video in ONE mp4. Nothing leaves the phone.
 *
 * Owner 2026-12-04 ("noise cancellation kuda avaledu"): the first version handed the sound to MediaRecorder with the
 * call-voice source and hoped the phone would clean it; many phones attach their noise suppressor only to calls, so
 * nothing changed. Now:
 * 1. AudioRecord on the call-voice source (VOICE_COMMUNICATION) with the phone's NoiseSuppressor / echo canceller / gain
 *    control attached to THIS recording's own session (where the phone has them);
 * 2. then ASKODOX's own filter ([CleanVoice]: rumble cut + a soft gate between words) on every 20 ms;
 * 3. AAC encoded on the phone (MediaCodec) into an .m4a.
 * The microphone opens at "start" (the filter learns the room) but sound is written only from "go" (the moment the
 * video really started), so the sound never runs ahead of the picture. Pause / resume follow the video.
 */
object AskodoxCleanAudio {
    private const val CHANNEL = "com.askodox.app/clean_audio"

    @Volatile
    private var session: CleanSession? = null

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
                        // ASKODOX's own filter runs on every phone.
                        "own" to true,
                    ),
                )
                "start" -> result.success(start(app))
                "go" -> result.success(session?.go() ?: false)
                "pause" -> result.success(session?.let { it.paused = true; true } ?: false)
                "resume" -> result.success(session?.let { it.paused = false; true } ?: false)
                "stop" -> {
                    // Finishing the sound file takes a moment: off the main thread.
                    Thread {
                        val path = stop()
                        android.os.Handler(android.os.Looper.getMainLooper()).post { result.success(path) }
                    }.start()
                }
                "cancel" -> {
                    cancel()
                    result.success(true)
                }
                "mux" -> {
                    val video = call.argument<String>("video").orEmpty()
                    val audio = call.argument<String>("audio").orEmpty()
                    val out = call.argument<String>("out").orEmpty()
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
        val s = CleanSession.open(out) ?: return false
        session = s
        return true
    }

    /** Stops and returns the sound file's path ("" when nothing usable was recorded). */
    private fun stop(): String {
        val s = session ?: return ""
        session = null
        return s.finish()
    }

    private fun cancel() {
        val s = session ?: return
        session = null
        s.finish()
        s.file.delete()
    }

    /** The video track of [video] + the audio track of [audio] -> [out]. The video decides the length. */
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
            var videoStart = -1L
            var videoEnd = 0L
            while (true) {
                info.offset = 0
                info.size = vx.readSampleData(buffer, 0)
                if (info.size < 0) break
                if (videoStart < 0) videoStart = vx.sampleTime
                // The picture's clock starts at 0, like the sound's.
                info.presentationTimeUs = vx.sampleTime - videoStart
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

/** One clean sound recording: microphone -> phone effects -> [CleanVoice] -> AAC -> [file]. */
private class CleanSession private constructor(
    private val record: AudioRecord,
    private val rate: Int,
    val file: File,
    private val effects: List<AudioEffect>,
) {
    @Volatile
    var paused = false

    @Volatile
    private var writing = false

    @Volatile
    private var running = true
    private val clean = CleanVoice(rate)
    private var codec: MediaCodec? = null
    private var muxer: MediaMuxer? = null
    private var track = -1
    private var muxing = false
    private var samples = 0L
    private var wrote = false
    private var broken = false
    private val worker = Thread({ loop() }, "askodox-clean-audio")

    companion object {
        fun open(out: File): CleanSession? {
            for (rate in intArrayOf(48000, 44100, 16000)) {
                val min = AudioRecord.getMinBufferSize(rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
                if (min <= 0) continue
                val rec = try {
                    AudioRecord(
                        MediaRecorder.AudioSource.VOICE_COMMUNICATION, rate, AudioFormat.CHANNEL_IN_MONO,
                        AudioFormat.ENCODING_PCM_16BIT, maxOf(min * 4, rate / 5 * 2),
                    )
                } catch (e: Exception) {
                    null
                } ?: continue
                if (rec.state != AudioRecord.STATE_INITIALIZED) {
                    rec.release()
                    continue
                }
                val effects = mutableListOf<AudioEffect>()
                val id = rec.audioSessionId
                runCatching { if (NoiseSuppressor.isAvailable()) NoiseSuppressor.create(id)?.let { it.enabled = true; effects.add(it) } }
                runCatching { if (AcousticEchoCanceler.isAvailable()) AcousticEchoCanceler.create(id)?.let { it.enabled = true; effects.add(it) } }
                runCatching { if (AutomaticGainControl.isAvailable()) AutomaticGainControl.create(id)?.let { it.enabled = true; effects.add(it) } }
                val session = CleanSession(rec, rate, out, effects)
                if (session.begin()) return session
                session.release()
            }
            return null
        }
    }

    private fun begin(): Boolean = try {
        val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, rate, 1)
        format.setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
        format.setInteger(MediaFormat.KEY_BIT_RATE, 128_000)
        format.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16 * 1024)
        val c = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
        c.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        c.start()
        codec = c
        muxer = MediaMuxer(file.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        record.startRecording()
        if (record.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
            false
        } else {
            worker.start()
            true
        }
    } catch (e: Exception) {
        false
    }

    /** The video really started: sound is written from now on. */
    fun go(): Boolean {
        writing = true
        return true
    }

    private fun loop() {
        val frame = ShortArray(rate / 50) // 20 ms
        try {
            while (running) {
                val n = record.read(frame, 0, frame.size)
                if (n < 0) {
                    broken = true
                    break
                }
                if (n == 0) continue
                // Always cleaned: before "go" and while paused it only teaches the filter the room's noise.
                clean.process(frame, n)
                if (writing && !paused) feed(frame, n, false)
                drain(false)
            }
            if (writing) {
                feed(frame, 0, true)
                drain(true)
            }
        } catch (e: Exception) {
            broken = true
        }
    }

    private fun feed(frame: ShortArray, n: Int, end: Boolean) {
        val c = codec ?: return
        var off = 0
        var tries = 0
        while (true) {
            val idx = c.dequeueInputBuffer(10_000)
            if (idx < 0) {
                drain(false)
                if (++tries > 200) return
                continue
            }
            val buf = c.getInputBuffer(idx) ?: return
            buf.clear()
            buf.order(ByteOrder.LITTLE_ENDIAN)
            val count = minOf(n - off, buf.remaining() / 2)
            for (i in 0 until count) buf.putShort(frame[off + i])
            val pts = samples * 1_000_000L / rate
            samples += count
            off += count
            val last = off >= n
            c.queueInputBuffer(idx, 0, count * 2, pts, if (end && last) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0)
            if (last) return
        }
    }

    private fun drain(end: Boolean) {
        val c = codec ?: return
        val m = muxer ?: return
        val info = MediaCodec.BufferInfo()
        var waits = 0
        while (true) {
            val idx = c.dequeueOutputBuffer(info, if (end) 10_000 else 0)
            when {
                idx == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                    if (!end || ++waits > 100) return
                }
                idx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    if (!muxing) {
                        track = m.addTrack(c.outputFormat)
                        m.start()
                        muxing = true
                    }
                }
                idx >= 0 -> {
                    val buf = c.getOutputBuffer(idx)
                    if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) info.size = 0
                    if (info.size > 0 && muxing && buf != null) {
                        buf.position(info.offset)
                        buf.limit(info.offset + info.size)
                        m.writeSampleData(track, buf, info)
                        wrote = true
                    }
                    c.releaseOutputBuffer(idx, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
                }
                else -> {}
            }
        }
    }

    /** Ends the recording; the file's path when sound was written, else "". */
    fun finish(): String {
        running = false
        runCatching { worker.join(5000) }
        val ok = wrote && !broken
        var closed = false
        runCatching {
            if (muxing) {
                muxer?.stop()
                closed = true
            }
        }
        release()
        return if (ok && closed && file.isFile && file.length() > 0) file.absolutePath else ""
    }

    fun release() {
        runCatching { record.stop() }
        runCatching { record.release() }
        effects.forEach { runCatching { it.release() } }
        runCatching { codec?.stop() }
        runCatching { codec?.release() }
        codec = null
        runCatching { muxer?.release() }
        muxer = null
    }
}
