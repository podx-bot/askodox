package com.askodox.askodox

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat

/**
 * Owner 2026-12-02: an ASKODOX call rings like a phone call even when ASKODOX is closed or the phone is locked.
 * The server sends a 30 s high-priority data push {type=call, call_id, title, text, route}; this shows ONE
 * full-screen incoming-call notification (ringtone, vibration, category CALL). Tapping it, or the full-screen
 * intent itself, opens the app on /call/<id> where Answer / Decline live. It disappears after 30 s (the server
 * marks the call missed at the same time) or as soon as the call screen opens.
 */
object AskodoxIncomingCall {
    private const val CHANNEL = "askodox_calls"
    private const val TAG = "askodox_call"
    private const val RING_MS = 30_000L

    fun show(context: Context, data: Map<String, String>) {
        val callId = data["call_id"].orEmpty()
        if (callId.isEmpty()) return
        val sentAt = data["sent_at"]?.toLongOrNull() ?: 0L
        if (sentAt > 0 && System.currentTimeMillis() - sentAt > RING_MS) return // a late push never rings
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && manager.getNotificationChannel(CHANNEL) == null) {
            manager.createNotificationChannel(NotificationChannel(CHANNEL, "ASKODOX calls", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "Incoming ASKODOX calls"
                setSound(
                    RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE),
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build(),
                )
                enableVibration(true)
                vibrationPattern = longArrayOf(0, 800, 600, 800, 600, 800)
            })
        }
        val route = data["route"]?.takeIf { it.startsWith("/call/") } ?: "/call/$callId"
        val open = Intent(context, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            putExtra("askodox_route", route)
        }
        val pending = PendingIntent.getActivity(
            context, callId.hashCode(), open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val title = data["title"]?.ifBlank { null } ?: "ASKODOX call"
        val text = data["text"]?.ifBlank { null } ?: "ASKODOX call"
        val notification = NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(context.applicationInfo.icon)
            .setContentTitle(title)
            .setContentText(text)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setOngoing(true)
            .setAutoCancel(true)
            .setTimeoutAfter(RING_MS)
            .setContentIntent(pending)
            .setFullScreenIntent(pending, true)
            .addAction(0, "తీయండి / Answer", pending)
            .build()
        try {
            NotificationManagerCompat.from(context).notify(TAG, callId.hashCode(), notification)
        } catch (_: SecurityException) {
            // notifications not allowed: the in-app strip still shows the call when ASKODOX is opened
        }
    }

    /** The call screen is open: the ring is no longer needed. */
    fun cancelAll(context: Context) {
        try {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                for (n in manager.activeNotifications) if (n.tag == TAG) manager.cancel(TAG, n.id)
            }
        } catch (_: Exception) {
        }
    }
}
