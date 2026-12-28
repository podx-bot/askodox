package com.askodox.askodox

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/**
 * Camera eyes (owner 2026-12-11: "even when the screen goes dark or the phone locks, recording must go on"): while
 * the camera phone watches, this foreground service of type camera keeps Android from cutting the camera when the
 * screen goes off, holds a CPU wake lock and a Wi-Fi lock, and shows the "camera eyes are watching" notification.
 *
 * It starts only from the open camera eyes page (the app is in front, the camera already gives pictures) and lives
 * only while that page renews it: no renewal for 30 minutes, the page closed, ASKODOX removed from recent apps
 * (stopWithTask) or the activity destroyed -> it stops. START_NOT_STICKY: Android never restarts it by itself.
 * Design: docs/designs/camera-phone-keep/design_draft.md.
 */
class AskodoxEyesKeepService : Service() {
    companion object {
        private const val CHANNEL_ID = "askodox_eyes_keep"
        private const val NOTE_ID = 4720
        private const val EXTRA_TE = "te"
        private const val QUIET_MS = 30 * 60 * 1000L // no renewal this long -> stop
        private const val CHECK_MS = 5 * 60 * 1000L

        @Volatile private var instance: AskodoxEyesKeepService? = null

        /** Start (or renew) from the camera eyes page. "started" = asked Android; "on" = running in front. */
        fun on(context: Context, te: Boolean): String {
            val running = instance
            if (running != null && running.inFront) {
                running.renew()
                return "on"
            }
            return try {
                val intent = Intent(context, AskodoxEyesKeepService::class.java).putExtra(EXTRA_TE, te)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    ContextCompat.startForegroundService(context, intent)
                } else {
                    context.startService(intent)
                }
                "started"
            } catch (_: Exception) {
                "failed" // Android refused (e.g. the app is not in front): the page keeps the screen on instead
            }
        }

        fun off(context: Context) {
            instance?.let {
                it.finish()
                return
            }
            try {
                context.stopService(Intent(context, AskodoxEyesKeepService::class.java))
            } catch (_: Exception) {
            }
        }
    }

    @Volatile private var inFront = false
    @Volatile private var lastRenew = 0L
    private var wake: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null
    private val main = Handler(Looper.getMainLooper())
    private val check = object : Runnable {
        override fun run() {
            if (SystemClock.elapsedRealtime() - lastRenew > QUIET_MS) {
                finish()
                return
            }
            main.postDelayed(this, CHECK_MS)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val te = intent?.getBooleanExtra(EXTRA_TE, false) == true
        try {
            val note = note(te)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTE_ID, note, ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA)
            } else {
                startForeground(NOTE_ID, note)
            }
            inFront = true
        } catch (_: Exception) {
            // Android 14+ refuses a camera service it does not allow now: stop quietly, the page falls back to
            // keeping the screen on
            inFront = false
            stopSelf()
            return START_NOT_STICKY
        }
        renew()
        main.removeCallbacks(check)
        main.postDelayed(check, CHECK_MS)
        return START_NOT_STICKY
    }

    @SuppressLint("WakelockTimeout")
    private fun renew() {
        lastRenew = SystemClock.elapsedRealtime()
        try {
            val w = wake ?: (getSystemService(Context.POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "askodox:eyesKeep")
                .also {
                    it.setReferenceCounted(false)
                    wake = it
                }
            w.acquire(QUIET_MS) // renewed every few minutes by the page; never held past 30 quiet minutes
        } catch (_: Exception) {
        }
        try {
            if (wifi == null) {
                val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                @Suppress("DEPRECATION")
                val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                else WifiManager.WIFI_MODE_FULL_HIGH_PERF
                wifi = wm.createWifiLock(mode, "askodox:eyesKeep").also {
                    it.setReferenceCounted(false)
                    it.acquire()
                }
            }
        } catch (_: Exception) {
        }
    }

    private fun finish() {
        main.removeCallbacks(check)
        release()
        inFront = false
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        } catch (_: Exception) {
        }
        stopSelf()
    }

    private fun release() {
        try {
            wake?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {
        }
        wake = null
        try {
            wifi?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {
        }
        wifi = null
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        finish()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        main.removeCallbacks(check)
        release()
        if (instance === this) instance = null
        super.onDestroy()
    }

    private fun note(te: Boolean): Notification {
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && manager.getNotificationChannel(CHANNEL_ID) == null) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "ASKODOX camera eyes", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Shown while this phone's camera watches the shop for camera eyes"
                    setShowBadge(false)
                },
            )
        }
        val open = PendingIntent.getActivity(
            this, 3, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_askodox)
            .setContentTitle(if (te) "ASKODOX కెమెరా కళ్ళు చూస్తున్నాయి" else "ASKODOX camera eyes are watching")
            .setContentText(
                if (te) "Screen ఆఫ్ అయినా చూస్తూనే ఉంటాను. ఆపాలంటే ASKODOX లో ఆపండి."
                else "I keep watching with the screen off. Stop it in ASKODOX.",
            )
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setSilent(true)
            .setOngoing(true)
            .setContentIntent(open)
            .build()
    }
}
