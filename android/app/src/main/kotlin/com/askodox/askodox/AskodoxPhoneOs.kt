package com.askodox.askodox

import android.app.Activity
import android.app.role.RoleManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * ASKODOX phone-as-OS (owner 2026-12-08, canvas screens 1-4). No flashing, any Android phone:
 *  - ASKODOX can be the phone's DIGITAL ASSISTANT: [AskodoxAssistActivity] handles `ACTION_ASSIST` /
 *    `VOICE_COMMAND`, which is what Android's assistant role needs (no VoiceInteractionService, no
 *    RecognitionService). The person picks ASKODOX in Settings -> Default apps -> Digital assistant (the role cannot
 *    be requested by an app). Then the phone's assistant gesture (long-press home, a corner swipe, the power key on
 *    phones that offer it) opens ASKODOX in listen mode over whatever they were doing.
 *  - An OPTIONAL ASKODOX home screen: the `.AskodoxHome` activity-alias (HOME category) is DISABLED in the manifest;
 *    only the person's own switch enables it, and Android then asks which home app to use.
 * Channel `com.askodox.app/phone_os`: status, openAssistantSettings, openHomeSettings, setLauncher, launcherApps,
 * openApp, consumeLaunch, backToPrevious, wakeAvailable / wakeStart (lang, live, silence) / wakeFinish / wakeStop; events `wakeLevel` / `wakeError` (live only), `launch` ("assist" | "home" |
 * "write") and `wake` {text, final} while the app is open.
 */
object AskodoxPhoneOs {
    private const val CHANNEL = "com.askodox.app/phone_os"
    const val EXTRA_LAUNCH = "askodox_launch"
    private var channel: MethodChannel? = null
    private var pending: String? = null

    fun register(activity: Activity, messenger: BinaryMessenger) {
        val app = activity.applicationContext
        val ch = MethodChannel(messenger, CHANNEL)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "status" -> result.success(status(app))
                    "consumeLaunch" -> { result.success(pending); pending = null }
                    "openAssistantSettings" -> result.success(openAssistantSettings(activity))
                    "openHomeSettings" -> result.success(openSettings(activity, Settings.ACTION_HOME_SETTINGS))
                    "setLauncher" -> {
                        val on = call.argument<Boolean>("on") == true
                        setLauncher(app, on)
                        if (on) openSettings(activity, Settings.ACTION_HOME_SETTINGS)
                        result.success(status(app))
                    }
                    "launcherApps" -> result.success(launcherApps(app))
                    "openApp" -> result.success(openApp(activity, call.argument<String>("package") ?: ""))
                    "backToPrevious" -> result.success(activity.moveTaskToBack(true))
                    "wakeAvailable" -> result.success(AskodoxWakeListener.available(app))
                    "wakeStart" -> {
                        // live = the chat mic showing words while the person speaks (speed fix 4): loudness + errors too.
                        val live = call.argument<Boolean>("live") == true
                        val level: ((Float) -> Unit)? =
                            if (live) ({ db: Float -> channel?.invokeMethod("wakeLevel", db.toDouble()) }) else null
                        val error: ((Int) -> Unit)? =
                            if (live) ({ code: Int -> channel?.invokeMethod("wakeError", code) }) else null
                        result.success(AskodoxWakeListener.start(
                            app,
                            call.argument<String>("lang") ?: "en",
                            offline = !live,
                            // Chat mic: a thinking pause does not end the phrase; voice conversation: 1.5 s, as before.
                            silence = (call.argument<Int>("silence") ?: 1500).toLong(),
                            level = level,
                            error = error,
                        ) { text, final ->
                            channel?.invokeMethod("wake", mapOf("text" to text, "final" to final))
                        })
                    }
                    "wakeFinish" -> { AskodoxWakeListener.finish(); result.success(true) }
                    "wakeStop" -> { AskodoxWakeListener.stop(); result.success(true) }
                    "askMicCamera" -> {
                        val missing = listOf(android.Manifest.permission.RECORD_AUDIO, android.Manifest.permission.CAMERA)
                            .filter { androidx.core.content.ContextCompat.checkSelfPermission(app, it) != PackageManager.PERMISSION_GRANTED }
                        if (missing.isNotEmpty()) {
                            androidx.core.app.ActivityCompat.requestPermissions(activity, missing.toTypedArray(), 4391)
                        }
                        result.success(missing.isEmpty())
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("phone_os", e.message, null)
            }
        }
    }

    /** MainActivity calls this for every intent it gets (start and new intents). */
    fun onIntent(intent: Intent?) {
        val kind = when {
            intent == null -> null
            intent.getStringExtra(EXTRA_LAUNCH) == "assist" -> "assist"
            intent.getStringExtra(EXTRA_LAUNCH) == "write" -> "write"
            intent.action == Intent.ACTION_MAIN && intent.hasCategory(Intent.CATEGORY_HOME) -> "home"
            else -> null
        } ?: return
        pending = kind
        channel?.invokeMethod("launch", kind)
    }

    fun isDefaultAssistant(context: Context): Boolean = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            context.getSystemService(RoleManager::class.java)?.isRoleHeld(RoleManager.ROLE_ASSISTANT) == true
        } else {
            val current = Settings.Secure.getString(context.contentResolver, "assistant").orEmpty()
            current.startsWith(context.packageName + "/")
        }
    } catch (_: Exception) {
        false
    }

    private fun homeAlias(context: Context) = ComponentName(context.packageName, "${context.packageName}.AskodoxHome")

    fun launcherEnabled(context: Context): Boolean =
        context.packageManager.getComponentEnabledSetting(homeAlias(context)) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED

    fun isDefaultHome(context: Context): Boolean = try {
        val home = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
        context.packageManager.resolveActivity(home, PackageManager.MATCH_DEFAULT_ONLY)?.activityInfo?.packageName ==
            context.packageName
    } catch (_: Exception) {
        false
    }

    private fun status(context: Context): Map<String, Any?> = mapOf(
        "assistant" to isDefaultAssistant(context),
        "launcher" to launcherEnabled(context),
        "home" to isDefaultHome(context),
        "maker" to Build.MANUFACTURER,
        "mic_camera" to listOf(android.Manifest.permission.RECORD_AUDIO, android.Manifest.permission.CAMERA).all {
            androidx.core.content.ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED
        },
        "brand" to Build.BRAND,
        "sdk" to Build.VERSION.SDK_INT,
    )

    private fun openSettings(activity: Activity, action: String): Boolean = try {
        activity.startActivity(Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        true
    } catch (_: Exception) {
        false
    }

    /** The digital-assistant picker: Default apps -> Digital assistant (the exact page differs by maker). */
    private fun openAssistantSettings(activity: Activity): Boolean {
        for (action in listOf(Settings.ACTION_VOICE_INPUT_SETTINGS, Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS)) {
            if (openSettings(activity, action)) return true
        }
        return openSettings(activity, Settings.ACTION_SETTINGS)
    }

    fun setLauncher(context: Context, on: Boolean) {
        context.packageManager.setComponentEnabledSetting(homeAlias(context),
            if (on) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
            PackageManager.DONT_KILL_APP)
    }

    /** Apps the person can open from the ASKODOX home screen (label + package; no other data). */
    private fun launcherApps(context: Context): List<Map<String, String>> = try {
        val pm = context.packageManager
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        pm.queryIntentActivities(intent, 0)
            .filter { it.activityInfo.packageName != context.packageName }
            .map { mapOf("label" to it.loadLabel(pm).toString(), "package" to it.activityInfo.packageName) }
            .distinctBy { it["package"] }
            .sortedBy { it["label"]?.lowercase() }
    } catch (_: Exception) {
        emptyList()
    }

    private fun openApp(activity: Activity, pkg: String): Boolean = try {
        val launch = activity.packageManager.getLaunchIntentForPackage(pkg) ?: return false
        activity.startActivity(launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        true
    } catch (_: Exception) {
        false
    }
}

/**
 * The phone's assistant gesture lands here (ASKODOX chosen as the digital assistant). Shows nothing itself: it opens
 * ASKODOX in listen mode and finishes, so the gesture works from any app or the home screen.
 */
class AskodoxAssistActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        try {
            startActivity(Intent(this, MainActivity::class.java)
                .putExtra(AskodoxPhoneOs.EXTRA_LAUNCH, "assist")
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT))
        } catch (_: Exception) {
        }
        finish()
        @Suppress("DEPRECATION")
        overridePendingTransition(0, 0)
    }
}
