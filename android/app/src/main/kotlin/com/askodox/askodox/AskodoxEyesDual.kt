package com.askodox.askodox

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.params.OutputConfiguration
import android.hardware.camera2.params.SessionConfiguration
import android.media.ImageReader
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.util.Range
import android.util.Size
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.abs

/**
 * Camera eyes (owner 2026-12-11, "front and back camera together"): the camera phone's BACK and FRONT cameras
 * streaming at the same time, on phones whose maker lists that pair in CameraManager.getConcurrentCameraIds()
 * (Android 11+). The Flutter `camera` plugin opens one camera at a time and streams every frame to Dart.
 *
 * Owner 2026-12-11 (later): "pick back / front / both, keep recording with the screen dark or locked, hide the
 * preview to save battery, light the flash at night". So this piece also opens ONE side (any Android 6+ phone, at
 * 10-15 pictures a second, copied 3 times a second: far less heat than the plugin's 30 a second to Dart), turns the
 * back camera's flash light on / off inside the capture request (never CameraManager.setTorchMode, which can stay on
 * after a crash), reads the light sensor, and starts / stops AskodoxEyesKeepService (screen-off watching).
 *
 * Only the latest frame of each side is kept in memory (copied at most every 300 ms, then the image is closed so
 * the stream never stalls). Nothing is written to disk. Channel calls run on a background task queue, so a frame
 * copy never blocks the app's main thread.
 */
object AskodoxEyesDual {
    private const val CHANNEL = "com.askodox.app/eyes_dual"
    private const val COPY_EVERY_MS = 300L

    private class Slot(
        val y: ByteArray, val u: ByteArray, val v: ByteArray,
        val w: Int, val h: Int, val yStride: Int, val uvStride: Int, val uvStep: Int, val at: Long,
    )

    private class Side(
        val name: String, val id: String, val size: Size, val rotate: Int, val flash: Boolean, val everyMs: Long,
    ) {
        var reader: ImageReader? = null
        var device: CameraDevice? = null
        var session: CameraCaptureSession? = null
        var builder: CaptureRequest.Builder? = null
        val latest = AtomicReference<Slot?>(null)
        @Volatile var lastCopy = 0L
        @Volatile var error: String? = null
        @Volatile var torch = false
    }

    private var thread: HandlerThread? = null
    private var handler: Handler? = null
    private val sides = mutableMapOf<String, Side>()
    private val lock = Any()
    private var appContext: Context? = null

    fun register(activity: Activity, messenger: BinaryMessenger) {
        appContext = activity.applicationContext
        val queue = messenger.makeBackgroundTaskQueue()
        MethodChannel(messenger, CHANNEL, StandardMethodCodec.INSTANCE, queue).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "support" -> result.success(support(activity))
                    "open" -> result.success(open(activity, call.argument<List<Map<String, Any?>>>("sides") ?: emptyList()))
                    "frame" -> result.success(frame(call.argument<String>("side") ?: "back", call.argument<Boolean>("uv") == true))
                    "torch" -> result.success(torch(call.argument<String>("side") ?: "back", call.argument<Boolean>("on") == true))
                    "light" -> result.success(light(activity))
                    "keep" -> result.success(
                        if (call.argument<Boolean>("on") == true) {
                            AskodoxEyesKeepService.on(activity.applicationContext, call.argument<Boolean>("te") == true)
                        } else {
                            AskodoxEyesKeepService.off(activity.applicationContext)
                            "off"
                        },
                    )
                    "close" -> {
                        closeAll()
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
        closeAll()
        appContext?.let { AskodoxEyesKeepService.off(it) }
    }

    // ------------------------------------------------------------------------------------------ support

    private fun support(context: Context): Map<String, Any?> {
        val manager = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val cameras = mutableListOf<Map<String, Any?>>()
        for (id in manager.cameraIdList) {
            val ch = try {
                manager.getCameraCharacteristics(id)
            } catch (_: Exception) {
                null
            }
            val facing = ch?.get(CameraCharacteristics.LENS_FACING)
            cameras.add(mapOf("id" to id, "front" to (facing == CameraCharacteristics.LENS_FACING_FRONT),
                "back" to (facing == CameraCharacteristics.LENS_FACING_BACK),
                "flash" to (ch?.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true)))
        }
        val pairs = mutableListOf<List<String>>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                for (set in manager.concurrentCameraIds) pairs.add(set.toList())
            } catch (_: Exception) {
            }
        }
        val feature = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
            context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_CONCURRENT)
        val sensors = context.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
        return mapOf("sdk" to Build.VERSION.SDK_INT, "cameras" to cameras, "pairs" to pairs, "feature" to feature,
            // this build can also: open one side, light the flash, read the light sensor, watch with the screen off
            "single" to true, "torch" to true, "keep" to true,
            "light" to (sensors?.getDefaultSensor(Sensor.TYPE_LIGHT) != null))
    }

    // ------------------------------------------------------------------------------------------ open

    /** Same shape as the size the plugin gave at setup (lines and boxes are kept as 0..1 of that picture), nearest
     *  area, never above 1280 x 720 (the size every concurrent camera must support). Null = no such size. */
    private fun pickSize(map: android.hardware.camera2.params.StreamConfigurationMap, w: Int, h: Int): Size? {
        val want = w.toDouble() / h.toDouble()
        val all = map.getOutputSizes(ImageFormat.YUV_420_888) ?: return null
        return all
            .filter { it.width * it.height <= 1280 * 720 }
            .filter { abs(it.width.toDouble() / it.height.toDouble() - want) < 0.02 }
            .minByOrNull { abs(it.width * it.height - w * h) }
    }

    private fun fpsRange(ch: CameraCharacteristics): Range<Int>? {
        val ranges = ch.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES) ?: return null
        // the lowest top speed that still gives 10 pictures a second: less heat, same counting
        return ranges.filter { it.upper >= 10 }.minWithOrNull(compareBy<Range<Int>> { it.upper }.thenBy { it.lower })
    }

    @SuppressLint("MissingPermission")
    private fun open(context: Context, wanted: List<Map<String, Any?>>): Map<String, Any?> {
        closeAll()
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            return mapOf("ok" to false, "error" to "permission")
        }
        if (wanted.size != 1 && wanted.size != 2) return mapOf("ok" to false, "error" to "sides")
        val two = wanted.size == 2
        if (two && Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return mapOf("ok" to false, "error" to "old_android")
        val manager = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val ids = wanted.map { "${it["id"]}" }
        if (two && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val listed = try {
                manager.concurrentCameraIds.any { it.containsAll(ids) }
            } catch (_: Exception) {
                false
            }
            if (!listed) return mapOf("ok" to false, "error" to "not_together")
        }

        val t = HandlerThread("askodox-eyes-dual").also { it.start() }
        val h = Handler(t.looper)
        val executor = Executor { h.post(it) }
        val made = mutableListOf<Side>()
        for (want in wanted) {
            val id = "${want["id"]}"
            val ch = manager.getCameraCharacteristics(id)
            val map = ch.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
            val size = map?.let { pickSize(it, (want["w"] as? Number)?.toInt() ?: 640, (want["h"] as? Number)?.toInt() ?: 480) }
            if (size == null) {
                t.quitSafely()
                return mapOf("ok" to false, "error" to "no_size")
            }
            val side = Side("${want["side"]}", id, size, ch.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 0,
                ch.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true,
                ((want["everyMs"] as? Number)?.toLong() ?: COPY_EVERY_MS).coerceIn(100L, 2000L))
            side.torch = side.flash && want["torch"] == true
            val reader = ImageReader.newInstance(size.width, size.height, ImageFormat.YUV_420_888, 2)
            reader.setOnImageAvailableListener({ r -> onImage(side, r) }, h)
            side.reader = reader
            made.add(side)
        }
        // two sides: ask the phone first, may these two streams run together? (throws for ids it does not know)
        val supported = !two || Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && try {
            manager.isConcurrentSessionConfigurationSupported(made.associate { s ->
                s.id to SessionConfiguration(SessionConfiguration.SESSION_REGULAR,
                    listOf(OutputConfiguration(s.reader!!.surface)), executor, NoopSession)
            })
        } catch (_: Exception) {
            false
        }
        if (!supported) {
            made.forEach { it.reader?.close() }
            t.quitSafely()
            return mapOf("ok" to false, "error" to "not_together")
        }
        synchronized(lock) {
            thread = t
            handler = h
            made.forEach { sides[it.name] = it }
        }
        for (s in made) {
            val opened = CountDownLatch(1)
            try {
                manager.openCamera(s.id, object : CameraDevice.StateCallback() {
                    override fun onOpened(camera: CameraDevice) {
                        s.device = camera
                        opened.countDown()
                    }

                    override fun onDisconnected(camera: CameraDevice) {
                        s.error = "disconnected"
                        try { camera.close() } catch (_: Exception) {}
                        opened.countDown()
                    }

                    override fun onError(camera: CameraDevice, error: Int) {
                        s.error = "error_$error"
                        try { camera.close() } catch (_: Exception) {}
                        opened.countDown()
                    }
                }, h) // the Handler form works on every Android this app runs on (6+)
            } catch (e: Exception) {
                s.error = e.message ?: "open_failed"
                opened.countDown()
            }
            if (!opened.await(5, TimeUnit.SECONDS) || s.device == null) {
                val why = s.error ?: "open_timeout"
                closeAll()
                return mapOf("ok" to false, "error" to why)
            }
        }
        for (s in made) {
            val device = s.device ?: continue
            val ready = CountDownLatch(1)
            val ch = manager.getCameraCharacteristics(s.id)
            val callback = object : CameraCaptureSession.StateCallback() {
                override fun onConfigured(session: CameraCaptureSession) {
                    s.session = session
                    try {
                        val req = device.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW)
                        req.addTarget(s.reader!!.surface)
                        fpsRange(ch)?.let { req.set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE, it) }
                        if (s.flash) {
                            req.set(CaptureRequest.CONTROL_AE_MODE, CaptureRequest.CONTROL_AE_MODE_ON)
                            req.set(CaptureRequest.FLASH_MODE,
                                if (s.torch) CaptureRequest.FLASH_MODE_TORCH else CaptureRequest.FLASH_MODE_OFF)
                        }
                        s.builder = req
                        session.setRepeatingRequest(req.build(), null, h)
                    } catch (e: Exception) {
                        s.error = e.message ?: "request_failed"
                    }
                    ready.countDown()
                }

                override fun onConfigureFailed(session: CameraCaptureSession) {
                    s.error = "configure_failed"
                    ready.countDown()
                }
            }
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    device.createCaptureSession(SessionConfiguration(SessionConfiguration.SESSION_REGULAR,
                        listOf(OutputConfiguration(s.reader!!.surface)), executor, callback))
                } else {
                    @Suppress("DEPRECATION")
                    device.createCaptureSession(listOf(s.reader!!.surface), callback, h)
                }
            } catch (e: Exception) {
                s.error = e.message ?: "session_failed"
                ready.countDown()
            }
            if (!ready.await(5, TimeUnit.SECONDS) || s.session == null || s.error != null) {
                val why = s.error ?: "session_timeout"
                closeAll()
                return mapOf("ok" to false, "error" to why)
            }
        }
        return mapOf("ok" to true, "sizes" to made.associate { it.name to listOf(it.size.width, it.size.height) })
    }

    private object NoopSession : CameraCaptureSession.StateCallback() {
        override fun onConfigured(session: CameraCaptureSession) {}
        override fun onConfigureFailed(session: CameraCaptureSession) {}
    }

    private fun onImage(side: Side, reader: ImageReader) {
        val image = try {
            reader.acquireLatestImage()
        } catch (_: Exception) {
            null
        } ?: return
        try {
            val now = SystemClock.elapsedRealtime()
            if (now - side.lastCopy < side.everyMs) return
            side.lastCopy = now
            val planes = image.planes
            if (planes.size < 3) return
            fun bytes(i: Int): ByteArray {
                val b = planes[i].buffer
                b.rewind()
                val out = ByteArray(b.remaining()) // the last row can be shorter than the stride
                b.get(out)
                return out
            }
            side.latest.set(Slot(bytes(0), bytes(1), bytes(2), image.width, image.height, planes[0].rowStride,
                planes[1].rowStride, planes[1].pixelStride, now))
        } catch (_: Exception) {
        } finally {
            image.close() // always: with 2 images max, one kept open would stall the stream
        }
    }

    // ------------------------------------------------------------------------------------------ frames

    private fun frame(name: String, uv: Boolean): Map<String, Any?>? {
        val side = synchronized(lock) { sides[name] } ?: return mapOf("error" to "closed")
        side.error?.let { return mapOf("error" to it) }
        val s = side.latest.get() ?: return null
        val out = mutableMapOf<String, Any?>(
            "y" to s.y, "w" to s.w, "h" to s.h, "stride" to s.yStride, "uvStride" to s.uvStride,
            "uvStep" to s.uvStep, "rotate" to side.rotate, "ageMs" to (SystemClock.elapsedRealtime() - s.at),
        )
        if (uv) {
            out["u"] = s.u
            out["v"] = s.v
        }
        return out
    }

    // ------------------------------------------------------------------------------------------ light

    /** The back camera's flash light on / off, inside the capture request (it goes off with the camera). */
    private fun torch(name: String, on: Boolean): Map<String, Any?> {
        val side = synchronized(lock) { sides[name] } ?: return mapOf("ok" to false, "error" to "closed")
        if (!side.flash) return mapOf("ok" to false, "error" to "no_flash")
        val session = side.session
        val req = side.builder
        val h = handler
        if (session == null || req == null) return mapOf("ok" to false, "error" to "closed")
        return try {
            req.set(CaptureRequest.FLASH_MODE, if (on) CaptureRequest.FLASH_MODE_TORCH else CaptureRequest.FLASH_MODE_OFF)
            session.setRepeatingRequest(req.build(), null, h)
            side.torch = on
            mapOf("ok" to true)
        } catch (e: Exception) {
            mapOf("ok" to false, "error" to (e.message ?: "torch_failed"))
        }
    }

    /** One light sensor reading in lux (null: no sensor, or it gave nothing within a second). */
    private fun light(context: Context): Double? {
        val sm = context.getSystemService(Context.SENSOR_SERVICE) as? SensorManager ?: return null
        val sensor = sm.getDefaultSensor(Sensor.TYPE_LIGHT) ?: return null
        val got = AtomicReference<Double?>(null)
        val done = CountDownLatch(1)
        val t = HandlerThread("askodox-eyes-light").also { it.start() }
        val listener = object : SensorEventListener {
            override fun onSensorChanged(event: SensorEvent) {
                if (event.values.isNotEmpty()) got.compareAndSet(null, event.values[0].toDouble())
                done.countDown()
            }

            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
        }
        try {
            sm.registerListener(listener, sensor, SensorManager.SENSOR_DELAY_NORMAL, Handler(t.looper))
            done.await(1, TimeUnit.SECONDS)
        } catch (_: Exception) {
        } finally {
            try { sm.unregisterListener(listener) } catch (_: Exception) {}
            t.quitSafely()
        }
        return got.get()
    }

    private fun closeAll() {
        val old: List<Side>
        val t: HandlerThread?
        synchronized(lock) {
            old = sides.values.toList()
            sides.clear()
            t = thread
            thread = null
            handler = null
        }
        for (s in old) {
            try { s.session?.close() } catch (_: Exception) {}
            try { s.device?.close() } catch (_: Exception) {}
            try { s.reader?.close() } catch (_: Exception) {}
            s.latest.set(null)
        }
        t?.quitSafely()
    }
}
