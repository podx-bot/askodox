package com.askodox.askodox

import android.graphics.ImageFormat
import android.graphics.Rect
import android.graphics.YuvImage
import android.media.Image
import android.media.MediaCodec
import android.media.MediaCodecList
import android.media.MediaFormat
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.EOFException
import java.io.InputStream
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.net.URLDecoder
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.max
import kotlin.math.min

/**
 * Camera eyes phase 3 H (docs/designs/camera-eyes-3, "H. RTSP cameras"): cheap DVRs (XMEye and friends) and Wi-Fi
 * cameras (Tapo / VIGI / Imou / EZVIZ) that give no picture URL, only RTSP on port 554. No new library (app size rule):
 * a small RTSP-over-TCP client (OPTIONS / DESCRIBE / SETUP interleaved / PLAY / TEARDOWN, Basic + Digest sign-in, RTP
 * H.264 single + FU-A + STAP-A, H.265 single + FU + AP) into the phone's own hardware decoder (MediaCodec, ByteBuffer
 * output, no surface). Only the newest frame's brightness plane is kept (a few times a second), in memory.
 *
 * Nothing here ever blocks the runner: "grey" answers at once with the newest frame (or none yet) and the state.
 * One reader per camera, each on its own thread. "keep" readers stay open (the app keeps 1 on 2 GB phones, 2 on others,
 * the most important RTSP cameras); every other camera is opened, gives ONE frame and is closed again. At most
 * max + 1 readers are open at once: the least recently used one is closed. A kept reader nobody asked for 60 s closes.
 * Addresses and passwords are never written to the log.
 */
object AskodoxEyesRtsp {
    private const val CHANNEL = "com.askodox.app/rtsp"
    private val readers = ConcurrentHashMap<String, Reader>()

    fun register(@Suppress("UNUSED_PARAMETER") activity: android.app.Activity, messenger: BinaryMessenger) {
        val queue = messenger.makeBackgroundTaskQueue()
        MethodChannel(messenger, CHANNEL, StandardMethodCodec.INSTANCE, queue).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "hevc" -> result.success(hasDecoder("video/hevc"))
                    "open" -> {
                        open(
                            call.argument<String>("id") ?: "",
                            call.argument<String>("url") ?: "",
                            call.argument<String>("user") ?: "",
                            call.argument<String>("pass") ?: "",
                            call.argument<Boolean>("keep") ?: false,
                            call.argument<Int>("max") ?: 1,
                        )
                        result.success(true)
                    }
                    "grey" -> result.success(
                        grey(call.argument<String>("id") ?: "", call.argument<Int>("w") ?: 48, call.argument<Int>("h") ?: 32),
                    )
                    "jpeg" -> result.success(
                        jpeg(call.argument<String>("id") ?: "", call.argument<Int>("w") ?: 640, call.argument<Int>("wait") ?: 0),
                    )
                    "close" -> {
                        readers.remove(call.argument<String>("id") ?: "")?.stop()
                        result.success(true)
                    }
                    "closeAll" -> {
                        dispose()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.success(mapOf("state" to "error"))
            }
        }
    }

    fun dispose() {
        for (r in readers.values) r.stop()
        readers.clear()
    }

    private fun hasDecoder(mime: String): Boolean = try {
        MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.any { info ->
            !info.isEncoder && info.supportedTypes.any { it.equals(mime, ignoreCase = true) }
        }
    } catch (_: Exception) {
        false
    }

    private fun open(id: String, url: String, user: String, pass: String, keep: Boolean, maxKeep: Int) {
        if (id.isEmpty() || !url.startsWith("rtsp://", ignoreCase = true)) return
        val old = readers[id]
        if (old != null && old.alive) {
            old.keep = keep
            old.touch()
            return
        }
        readers.remove(id)?.stop()
        // at most max + 1 open: the least recently used one goes
        val cap = max(1, maxKeep) + 1
        while (readers.size >= cap) {
            val lru = readers.entries.minByOrNull { it.value.used } ?: break
            readers.remove(lru.key)?.stop()
        }
        val r = Reader(url, user, pass, keep)
        readers[id] = r
        r.start()
    }

    private fun grey(id: String, w: Int, h: Int): Map<String, Any?> {
        val r = readers[id] ?: return mapOf("state" to "closed")
        r.touch()
        val f = r.frame
        val fresh = f != null && System.currentTimeMillis() - f.at <= 5000
        val out = HashMap<String, Any?>()
        out["state"] = r.state
        if (fresh) out["grey"] = toGrey(f!!, w.coerceIn(4, 320), h.coerceIn(4, 320))
        // a camera that is not kept gives one frame and closes (the next look opens it again)
        if ((fresh && !r.keep) || !r.alive) {
            readers.remove(id, r)
            r.stop()
        }
        return out
    }

    private fun jpeg(id: String, w: Int, waitMs: Int): Map<String, Any?> {
        val r = readers[id] ?: return mapOf("state" to "closed")
        r.touch()
        val asked = System.currentTimeMillis()
        r.wantColor = true
        var c = r.color
        while ((c == null || c.at < asked) && r.alive && System.currentTimeMillis() - asked < waitMs) {
            Thread.sleep(50)
            c = r.color
        }
        val out = HashMap<String, Any?>()
        out["state"] = r.state
        c = r.color
        if (c != null && System.currentTimeMillis() - c.at <= 5000) out["jpeg"] = toJpeg(c, w.coerceIn(64, 1280))
        if (!r.keep && c != null) {
            readers.remove(id, r)
            r.stop()
        }
        return out
    }

    /** The newest brightness plane (crop only, no padding). */
    class Frame(val y: ByteArray, val w: Int, val h: Int, val at: Long)

    /** The newest picture in NV21 (Y, then V U pairs), for the setup preview. */
    class Color(val nv21: ByteArray, val w: Int, val h: Int, val at: Long)

    /** [f] as an outW x outH grey grid: each cell the average of 3 x 3 samples (as the phone camera's path does). */
    fun toGrey(f: Frame, outW: Int, outH: Int): ByteArray {
        val out = ByteArray(outW * outH)
        for (oy in 0 until outH) {
            for (ox in 0 until outW) {
                var sum = 0
                var n = 0
                for (sy in 0 until 3) {
                    for (sx in 0 until 3) {
                        val px = min(f.w - 1, ((ox + (sx + 0.5) / 3) * f.w / outW).toInt())
                        val py = min(f.h - 1, ((oy + (sy + 0.5) / 3) * f.h / outH).toInt())
                        sum += f.y[py * f.w + px].toInt() and 0xff
                        n++
                    }
                }
                out[oy * outW + ox] = (sum / n).toByte()
            }
        }
        return out
    }

    private fun toJpeg(c: Color, wantW: Int): ByteArray {
        val tw = (min(wantW, c.w) / 2) * 2
        val th = max(2, ((c.h.toLong() * tw / c.w).toInt() / 2) * 2)
        val nv = ByteArray(tw * th * 3 / 2)
        for (y in 0 until th) {
            val sy = min(c.h - 1, y * c.h / th)
            for (x in 0 until tw) {
                val sx = min(c.w - 1, x * c.w / tw)
                nv[y * tw + x] = c.nv21[sy * c.w + sx]
            }
        }
        val uvOut = tw * th
        val uvIn = c.w * c.h
        for (y in 0 until th / 2) {
            val sy = min(c.h / 2 - 1, y * c.h / th)
            for (x in 0 until tw / 2) {
                val sx = min(c.w / 2 - 1, x * c.w / tw)
                nv[uvOut + y * tw + 2 * x] = c.nv21[uvIn + sy * c.w + 2 * sx]
                nv[uvOut + y * tw + 2 * x + 1] = c.nv21[uvIn + sy * c.w + 2 * sx + 1]
            }
        }
        val bytes = ByteArrayOutputStream()
        YuvImage(nv, ImageFormat.NV21, tw, th, null).compressToJpeg(Rect(0, 0, tw, th), 75, bytes)
        return bytes.toByteArray()
    }

    // ------------------------------------------------------------------------------------------------- one camera

    class Reader(rawUrl: String, user: String, pass: String, @Volatile var keep: Boolean) {
        @Volatile var state = "opening"
        @Volatile var frame: Frame? = null
        @Volatile var color: Color? = null
        @Volatile var wantColor = false
        @Volatile var used = System.currentTimeMillis()
        @Volatile var alive = true

        private val host: String
        private val port: Int
        private val url: String // the address without any user:password@
        private val user: String
        private val pass: String
        private var socket: Socket? = null
        private var out: OutputStream? = null
        private var cseq = 0
        private var session = ""
        private var authHeader: (String, String) -> String? = { _, _ -> null }
        private var thread: Thread? = null
        private var playing = false

        init {
            val rest = rawUrl.substring(7)
            val slash = rest.indexOf('/').let { if (it < 0) rest.length else it }
            var authority = rest.substring(0, slash)
            val path = rest.substring(slash).ifEmpty { "/" }
            var u = user
            var p = pass
            val at = authority.lastIndexOf('@')
            if (at >= 0) {
                val info = authority.substring(0, at)
                authority = authority.substring(at + 1)
                val colon = info.indexOf(':')
                if (u.isEmpty()) u = decode(if (colon < 0) info else info.substring(0, colon))
                if (p.isEmpty() && colon >= 0) p = decode(info.substring(colon + 1))
            }
            val colon = authority.lastIndexOf(':')
            if (colon > 0 && !authority.endsWith("]")) {
                host = authority.substring(0, colon)
                port = authority.substring(colon + 1).toIntOrNull() ?: 554
            } else {
                host = authority
                port = 554
            }
            this.user = u
            this.pass = p
            url = "rtsp://$authority$path"
        }

        private fun decode(s: String): String = try {
            URLDecoder.decode(s.replace("+", "%2B"), "UTF-8")
        } catch (_: Exception) {
            s
        }

        fun touch() {
            used = System.currentTimeMillis()
        }

        fun start() {
            val t = Thread({ run() }, "askodox-rtsp")
            t.isDaemon = true
            thread = t
            t.start()
        }

        fun stop() {
            if (!alive && socket == null) return
            alive = false
            try {
                if (playing) send("TEARDOWN", url, emptyList())
            } catch (_: Exception) {
            }
            try {
                socket?.close()
            } catch (_: Exception) {
            }
        }

        private fun run() {
            var codec: MediaCodec? = null
            try {
                val s = Socket()
                socket = s
                s.connect(InetSocketAddress(host, port), 4000)
                s.soTimeout = 10000
                s.tcpNoDelay = true
                out = s.getOutputStream()
                val ins = BufferedInputStream(s.getInputStream(), 65536)
                val started = System.currentTimeMillis()

                val options = request(ins, "OPTIONS", url, emptyList()) ?: return
                val getParameter = options.headers["public"]?.contains("GET_PARAMETER", ignoreCase = true) == true
                val describe = request(ins, "DESCRIBE", url, listOf("Accept: application/sdp")) ?: return
                if (describe.code != 200) return fail(describe.code)
                val base = (describe.headers["content-base"] ?: describe.headers["content-location"] ?: url).trim()
                val sdp = Sdp.parse(String(describe.body, Charsets.UTF_8))
                if (sdp == null) {
                    state = "nocodec"
                    return
                }
                val mime = if (sdp.hevc) "video/hevc" else "video/avc"
                if (sdp.hevc && !hevcOk()) {
                    state = "nohevc"
                    return
                }
                val control = when {
                    sdp.control.isEmpty() || sdp.control == "*" -> base
                    sdp.control.startsWith("rtsp://", ignoreCase = true) -> sdp.control
                    base.endsWith("/") -> base + sdp.control
                    else -> "$base/${sdp.control}"
                }
                val setup = request(ins, "SETUP", control, listOf("Transport: RTP/AVP/TCP;unicast;interleaved=0-1")) ?: return
                if (setup.code != 200) return fail(setup.code)
                val sessionHeader = setup.headers["session"] ?: ""
                session = sessionHeader.substringBefore(';').trim()
                val timeoutS = Regex("timeout=(\\d+)").find(sessionHeader)?.groupValues?.get(1)?.toIntOrNull() ?: 60
                val keepAliveMs = max(5, timeoutS / 2) * 1000L
                val play = request(ins, "PLAY", base, listOf("Range: npt=0.000-")) ?: return
                if (play.code != 200) return fail(play.code)
                playing = true

                val depack = Depacketizer(sdp.hevc)
                for (nal in sdp.params) depack.param(nal)
                var lastAlive = System.currentTimeMillis()
                var keySeen = false
                var lastCopy = 0L
                var lastFrame = 0L
                val info = MediaCodec.BufferInfo()
                val firstFrameLimit = if (keep) 15000L else 8000L
                while (alive) {
                    val now = System.currentTimeMillis()
                    if (frame == null && now - started > firstFrameLimit) {
                        state = "noframe"
                        return
                    }
                    if (keep && now - used > 60000) return
                    if (!keep && now - used > 20000) return
                    if (lastFrame > 0 && now - lastFrame > 15000) {
                        state = "noframe"
                        return
                    }
                    if (now - lastAlive > keepAliveMs) {
                        lastAlive = now
                        send(if (getParameter) "GET_PARAMETER" else "OPTIONS", url, emptyList())
                    }
                    val b = ins.read()
                    if (b < 0) throw EOFException()
                    if (b != '$'.code) {
                        skipText(ins, b)
                        continue
                    }
                    val ch = ins.read()
                    val len = (readByte(ins) shl 8) or readByte(ins)
                    val pkt = ByteArray(len)
                    readFully(ins, pkt)
                    if (ch != 0) continue
                    for (au in depack.rtp(pkt)) {
                        if (!keySeen) {
                            if (!au.key) continue
                            keySeen = true
                        }
                        if (codec == null) {
                            val csd = depack.csd() ?: continue
                            val fmt = MediaFormat.createVideoFormat(mime, 1920, 1088)
                            for ((i, c) in csd.withIndex()) fmt.setByteBuffer("csd-$i", ByteBuffer.wrap(c))
                            val made = try {
                                MediaCodec.createDecoderByType(mime)
                            } catch (_: Exception) {
                                null
                            }
                            if (made == null) {
                                state = if (sdp.hevc) "nohevc" else "nocodec"
                                return
                            }
                            codec = made
                            made.configure(fmt, null, null, 0)
                            made.start()
                        }
                        val c = codec ?: continue
                        val inIx = c.dequeueInputBuffer(10000)
                        if (inIx >= 0) {
                            val buf = c.getInputBuffer(inIx)
                            if (buf != null && au.data.size <= buf.capacity()) {
                                buf.clear()
                                buf.put(au.data)
                                c.queueInputBuffer(inIx, 0, au.data.size, au.time, 0)
                            } else {
                                c.queueInputBuffer(inIx, 0, 0, au.time, 0)
                            }
                        }
                        while (true) {
                            val o = c.dequeueOutputBuffer(info, 0)
                            if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) continue
                            if (o < 0) break
                            val t = System.currentTimeMillis()
                            // a few copies a second are plenty for counting; a colour copy only when the preview asks
                            if (t - lastCopy >= 200 || wantColor) {
                                try {
                                    val img = c.getOutputImage(o)
                                    if (img != null) {
                                        copy(img, t)
                                        img.close()
                                        lastCopy = t
                                    }
                                } catch (_: Exception) {
                                }
                            }
                            lastFrame = t
                            c.releaseOutputBuffer(o, false)
                        }
                    }
                }
            } catch (_: Exception) {
                if (alive && state != "auth") state = if (frame == null && !playing) "unreachable" else "error"
            } finally {
                alive = false
                try {
                    codec?.stop()
                } catch (_: Exception) {
                }
                try {
                    codec?.release()
                } catch (_: Exception) {
                }
                try {
                    socket?.close()
                } catch (_: Exception) {
                }
                socket = null
                frame = null
            }
        }

        private var hevcChecked: Boolean? = null
        private fun hevcOk(): Boolean = hevcChecked ?: hasDecoder("video/hevc").also { hevcChecked = it }

        private fun fail(code: Int) {
            state = if (code == 401 || code == 403) "auth" else "error"
        }

        private fun copy(img: Image, at: Long) {
            val crop = img.cropRect
            val w = crop.width()
            val h = crop.height()
            if (w <= 0 || h <= 0) return
            val planes = img.planes
            val yp = planes[0]
            val y = ByteArray(w * h)
            readPlane(yp.buffer, yp.rowStride, yp.pixelStride, crop.left, crop.top, w, h, y, 0, 1)
            frame = Frame(y, w, h, at)
            if (wantColor && planes.size >= 3) {
                val cw = w / 2
                val ch = h / 2
                val nv = ByteArray(w * h + cw * ch * 2)
                System.arraycopy(y, 0, nv, 0, w * h)
                // NV21 = V then U, interleaved
                readPlane(planes[2].buffer, planes[2].rowStride, planes[2].pixelStride, crop.left / 2, crop.top / 2, cw, ch, nv, w * h, 2)
                readPlane(planes[1].buffer, planes[1].rowStride, planes[1].pixelStride, crop.left / 2, crop.top / 2, cw, ch, nv, w * h + 1, 2)
                color = Color(nv, cw * 2, ch * 2, at)
                wantColor = false
            }
        }

        /** Copies a w x h block of a plane into [dst] from [offset], every [step]-th byte (2 for NV21's chroma). */
        private fun readPlane(b: ByteBuffer, rowStride: Int, pixelStride: Int, left: Int, top: Int, w: Int, h: Int,
                              dst: ByteArray, offset: Int, step: Int) {
            val row = ByteArray(rowStride)
            for (r in 0 until h) {
                val start = (top + r) * rowStride + left * pixelStride
                if (start >= b.limit()) break
                val n = min(rowStride, b.limit() - start)
                b.position(start)
                b.get(row, 0, n)
                val di = offset + r * w * step
                for (c in 0 until w) {
                    val si = c * pixelStride
                    if (si >= n) break
                    dst[di + c * step] = row[si]
                }
            }
        }

        // ---------------------------------------------------------------------------------------------- RTSP text

        class Response(val code: Int, val headers: Map<String, String>, val body: ByteArray)

        private fun send(method: String, uri: String, extra: List<String>) {
            val sb = StringBuilder()
            sb.append(method).append(' ').append(uri).append(" RTSP/1.0\r\n")
            sb.append("CSeq: ").append(++cseq).append("\r\n")
            sb.append("User-Agent: ASKODOX\r\n")
            authHeader(method, uri)?.let { sb.append("Authorization: ").append(it).append("\r\n") }
            if (session.isNotEmpty()) sb.append("Session: ").append(session).append("\r\n")
            for (e in extra) sb.append(e).append("\r\n")
            sb.append("\r\n")
            val o = out ?: return
            synchronized(o) {
                o.write(sb.toString().toByteArray(Charsets.UTF_8))
                o.flush()
            }
        }

        /** Sends [method] and reads its answer; one sign-in try after the first 401, never more (cameras lock). */
        private fun request(ins: InputStream, method: String, uri: String, extra: List<String>): Response? {
            send(method, uri, extra)
            var r = readResponse(ins)
            if (r.code == 401) {
                val challenge = r.headers["www-authenticate"] ?: ""
                if (user.isEmpty() || challenge.isEmpty() || !signIn(challenge)) {
                    state = "auth"
                    return null
                }
                send(method, uri, extra)
                r = readResponse(ins)
                if (r.code == 401) {
                    state = "auth"
                    return null
                }
            }
            return r
        }

        private fun signIn(challenge: String): Boolean {
            // several WWW-Authenticate lines are joined with "\n": Digest is preferred
            val lines = challenge.split('\n').map { it.trim() }
            val digest = lines.firstOrNull { it.startsWith("Digest", ignoreCase = true) }
            if (digest != null) {
                val p = HashMap<String, String>()
                for (m in Regex("(\\w+)=(\"([^\"]*)\"|([^,\\s]*))").findAll(digest.substring(6))) {
                    p[m.groupValues[1].lowercase()] = m.groupValues[3].ifEmpty { m.groupValues[4] }
                }
                val realm = p["realm"] ?: ""
                val nonce = p["nonce"] ?: return false
                val opaque = p["opaque"]
                val qop = p["qop"]?.split(',')?.map { it.trim() }?.firstOrNull { it == "auth" }
                var nc = 0
                authHeader = { method, uri ->
                    val ha1 = md5("$user:$realm:$pass")
                    val ha2 = md5("$method:$uri")
                    if (qop != null) {
                        nc++
                        val ncs = String.format("%08x", nc)
                        val cnonce = md5("${System.nanoTime()}").substring(0, 16)
                        val resp = md5("$ha1:$nonce:$ncs:$cnonce:$qop:$ha2")
                        "Digest username=\"$user\", realm=\"$realm\", nonce=\"$nonce\", uri=\"$uri\", response=\"$resp\"" +
                            ", qop=$qop, nc=$ncs, cnonce=\"$cnonce\"" + (opaque?.let { ", opaque=\"$it\"" } ?: "")
                    } else {
                        val resp = md5("$ha1:$nonce:$ha2")
                        "Digest username=\"$user\", realm=\"$realm\", nonce=\"$nonce\", uri=\"$uri\", response=\"$resp\"" +
                            (opaque?.let { ", opaque=\"$it\"" } ?: "")
                    }
                }
                return true
            }
            if (lines.any { it.startsWith("Basic", ignoreCase = true) }) {
                val token = Base64.encodeToString("$user:$pass".toByteArray(Charsets.UTF_8), Base64.NO_WRAP)
                authHeader = { _, _ -> "Basic $token" }
                return true
            }
            return false
        }

        private fun md5(s: String): String =
            MessageDigest.getInstance("MD5").digest(s.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }

        private fun readResponse(ins: InputStream): Response {
            while (true) {
                val b = readByte(ins)
                if (b == '$'.code) {
                    // a media packet before the answer: skip it
                    ins.read()
                    val len = (readByte(ins) shl 8) or readByte(ins)
                    readFully(ins, ByteArray(len))
                    continue
                }
                val status = (b.toChar() + readLine(ins)).trim()
                if (status.isEmpty()) continue
                val code = status.split(' ').getOrNull(1)?.toIntOrNull() ?: 0
                val headers = HashMap<String, String>()
                while (true) {
                    val line = readLine(ins)
                    if (line.isEmpty()) break
                    val colon = line.indexOf(':')
                    if (colon <= 0) continue
                    val k = line.substring(0, colon).trim().lowercase()
                    val v = line.substring(colon + 1).trim()
                    headers[k] = if (headers.containsKey(k)) headers[k] + "\n" + v else v
                }
                val len = headers["content-length"]?.toIntOrNull() ?: 0
                val body = ByteArray(min(max(0, len), 1 shl 20))
                readFully(ins, body)
                return Response(code, headers, body)
            }
        }

        /** An answer arriving between media packets (to a keep-alive): read and dropped. */
        private fun skipText(ins: InputStream, first: Int) {
            if (first == '\r'.code || first == '\n'.code) return
            readLine(ins)
            var len = 0
            while (true) {
                val line = readLine(ins)
                if (line.isEmpty()) break
                if (line.startsWith("content-length", ignoreCase = true)) len = line.substringAfter(':').trim().toIntOrNull() ?: 0
            }
            if (len > 0) readFully(ins, ByteArray(min(len, 1 shl 20)))
        }

        private fun readLine(ins: InputStream): String {
            val sb = StringBuilder()
            while (true) {
                val b = readByte(ins)
                if (b == '\n'.code) break
                if (b != '\r'.code) sb.append(b.toChar())
                if (sb.length > 8192) break
            }
            return sb.toString()
        }

        private fun readByte(ins: InputStream): Int {
            val b = ins.read()
            if (b < 0) throw EOFException()
            return b
        }

        private fun readFully(ins: InputStream, buf: ByteArray) {
            var at = 0
            while (at < buf.size) {
                val n = ins.read(buf, at, buf.size - at)
                if (n < 0) throw EOFException()
                at += n
            }
        }
    }

    // --------------------------------------------------------------------------------------------------- SDP

    class Sdp(val hevc: Boolean, val control: String, val params: List<ByteArray>) {
        companion object {
            /** The first video section: its codec (H.264 / H.265), track control and the parameter sets it gives. */
            fun parse(text: String): Sdp? {
                var inVideo = false
                var pt = ""
                var codec = ""
                var control = ""
                val fmtp = StringBuilder()
                var sessionControl = ""
                for (raw in text.split('\n')) {
                    val line = raw.trim()
                    if (line.startsWith("m=")) {
                        if (inVideo) break
                        inVideo = line.startsWith("m=video")
                        if (inVideo) pt = line.split(' ').getOrNull(3) ?: ""
                        continue
                    }
                    if (!inVideo) {
                        if (line.startsWith("a=control:")) sessionControl = line.substring(10).trim()
                        continue
                    }
                    when {
                        line.startsWith("a=rtpmap:$pt ") -> codec = line.substringAfter(' ').substringBefore('/').uppercase()
                        line.startsWith("a=fmtp:$pt ") -> fmtp.append(line.substringAfter(' ')).append(';')
                        line.startsWith("a=control:") -> control = line.substring(10).trim()
                    }
                }
                if (!inVideo && codec.isEmpty()) return null
                val hevc = codec == "H265" || codec == "HEVC"
                if (!hevc && codec != "H264" && codec.isNotEmpty()) return null
                val params = ArrayList<ByteArray>()
                val f = fmtp.toString()
                fun sets(key: String) {
                    val v = Regex("(?i)\\b$key=([^;\\s]+)").find(f)?.groupValues?.get(1) ?: return
                    for (part in v.split(',')) {
                        try {
                            val b = Base64.decode(part, Base64.DEFAULT)
                            if (b.isNotEmpty()) params.add(b)
                        } catch (_: Exception) {
                        }
                    }
                }
                if (hevc) {
                    sets("sprop-vps")
                    sets("sprop-sps")
                    sets("sprop-pps")
                } else {
                    sets("sprop-parameter-sets")
                }
                return Sdp(hevc, control.ifEmpty { sessionControl }, params)
            }
        }
    }

    // ------------------------------------------------------------------------------------------ RTP -> frames

    class AccessUnit(val data: ByteArray, val key: Boolean, val time: Long)

    /** RTP payloads -> whole frames (Annex B, start codes) for the decoder. Keeps the newest parameter sets. */
    class Depacketizer(private val hevc: Boolean) {
        private val nals = ArrayList<ByteArray>()
        private var fu: ByteArrayOutputStream? = null
        private var stamp = -1L
        private var vps: ByteArray? = null
        private var sps: ByteArray? = null
        private var pps: ByteArray? = null
        private var timeUs = 0L

        fun param(nal: ByteArray) {
            when (type(nal)) {
                32 -> if (hevc) vps = nal
                33 -> if (hevc) sps = nal
                34 -> if (hevc) pps = nal
                7 -> if (!hevc) sps = nal
                8 -> if (!hevc) pps = nal
            }
        }

        private fun type(nal: ByteArray): Int =
            if (nal.isEmpty()) -1 else if (hevc) (nal[0].toInt() shr 1) and 0x3f else nal[0].toInt() and 0x1f

        /** The decoder's start values (csd-0 / csd-1), once the parameter sets are known. */
        fun csd(): List<ByteArray>? {
            val s = sps ?: return null
            val p = pps ?: return null
            return if (hevc) {
                val v = vps ?: return null
                listOf(annexB(listOf(v, s, p)))
            } else {
                listOf(annexB(listOf(s)), annexB(listOf(p)))
            }
        }

        /** One RTP packet; a whole frame when this packet ends one (marker bit, or the next frame's time began). */
        fun rtp(pkt: ByteArray): List<AccessUnit> {
            val got = ArrayList<AccessUnit>(2)
            if (pkt.size < 12 || (pkt[0].toInt() and 0xc0) != 0x80) return got
            val cc = pkt[0].toInt() and 0x0f
            val ext = (pkt[0].toInt() and 0x10) != 0
            val pad = (pkt[0].toInt() and 0x20) != 0
            val marker = (pkt[1].toInt() and 0x80) != 0
            val ts = ((pkt[4].toLong() and 0xff) shl 24) or ((pkt[5].toLong() and 0xff) shl 16) or
                ((pkt[6].toLong() and 0xff) shl 8) or (pkt[7].toLong() and 0xff)
            var off = 12 + cc * 4
            if (ext) {
                if (pkt.size < off + 4) return got
                val words = ((pkt[off + 2].toInt() and 0xff) shl 8) or (pkt[off + 3].toInt() and 0xff)
                off += 4 + words * 4
            }
            var end = pkt.size
            if (pad && end > off) end -= pkt[end - 1].toInt() and 0xff
            if (end <= off) return got
            if (stamp >= 0 && ts != stamp && nals.isNotEmpty()) finish()?.let { got.add(it) }
            stamp = ts
            val p = pkt.copyOfRange(off, end)
            if (hevc) h265(p) else h264(p)
            if (marker && nals.isNotEmpty()) finish()?.let { got.add(it) }
            return got
        }

        private fun h264(p: ByteArray) {
            when (val t = p[0].toInt() and 0x1f) {
                in 1..23 -> add(p)
                24 -> { // STAP-A
                    var i = 1
                    while (i + 2 <= p.size) {
                        val n = ((p[i].toInt() and 0xff) shl 8) or (p[i + 1].toInt() and 0xff)
                        i += 2
                        if (n == 0 || i + n > p.size) break
                        add(p.copyOfRange(i, i + n))
                        i += n
                    }
                }
                28 -> { // FU-A
                    if (p.size < 2) return
                    val start = (p[1].toInt() and 0x80) != 0
                    val stop = (p[1].toInt() and 0x40) != 0
                    if (start) {
                        fu = ByteArrayOutputStream().also {
                            it.write((p[0].toInt() and 0xe0) or (p[1].toInt() and 0x1f))
                        }
                    }
                    val b = fu ?: return
                    b.write(p, 2, p.size - 2)
                    if (stop) {
                        add(b.toByteArray())
                        fu = null
                    }
                }
                else -> if (t != 0) return
            }
        }

        private fun h265(p: ByteArray) {
            if (p.size < 3) return
            when ((p[0].toInt() shr 1) and 0x3f) {
                48 -> { // aggregation packet
                    var i = 2
                    while (i + 2 <= p.size) {
                        val n = ((p[i].toInt() and 0xff) shl 8) or (p[i + 1].toInt() and 0xff)
                        i += 2
                        if (n == 0 || i + n > p.size) break
                        add(p.copyOfRange(i, i + n))
                        i += n
                    }
                }
                49 -> { // fragmentation unit
                    val start = (p[2].toInt() and 0x80) != 0
                    val stop = (p[2].toInt() and 0x40) != 0
                    val type = p[2].toInt() and 0x3f
                    if (start) {
                        fu = ByteArrayOutputStream().also {
                            it.write((p[0].toInt() and 0x81) or (type shl 1))
                            it.write(p[1].toInt() and 0xff)
                        }
                    }
                    val b = fu ?: return
                    b.write(p, 3, p.size - 3)
                    if (stop) {
                        add(b.toByteArray())
                        fu = null
                    }
                }
                else -> add(p)
            }
        }

        private fun add(nal: ByteArray) {
            if (nal.isEmpty()) return
            param(nal)
            nals.add(nal)
        }

        private fun finish(): AccessUnit? {
            if (nals.isEmpty()) return null
            val key = nals.any { n ->
                val t = type(n)
                if (hevc) t in 16..21 else t == 5
            }
            val data = annexB(nals)
            nals.clear()
            fu = null
            timeUs += 40000
            return AccessUnit(data, key, timeUs)
        }

        private fun annexB(list: List<ByteArray>): ByteArray {
            val o = ByteArrayOutputStream()
            for (n in list) {
                o.write(0)
                o.write(0)
                o.write(0)
                o.write(1)
                o.write(n)
            }
            return o.toByteArray()
        }
    }
}
