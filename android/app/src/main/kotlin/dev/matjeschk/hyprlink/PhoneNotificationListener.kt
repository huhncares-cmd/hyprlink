package dev.matjeschk.hyprlink

import android.app.Notification
import android.app.PendingIntent
import android.app.RemoteInput
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.regex.Pattern

/**
 * Mirrors Android notifications (including detected 2FA OTPs and Direct-Reply actions)
 * over the encrypted, TLS-pinned bridge to the Arch Linux desktop.
 * Clicking a notification on the desktop launches the exact Android app via scrcpy.
 */
class PhoneNotificationListener : NotificationListenerService() {
    private val sender = Executors.newSingleThreadExecutor()
    private val recent = ConcurrentHashMap<String, Long>()

    override fun onListenerConnected() {
        super.onListenerConnected()
        instance = this
    }

    override fun onListenerDisconnected() {
        if (instance === this) instance = null
        super.onListenerDisconnected()
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification?) {
        sbn?.key?.let { replyActions.remove(it) }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn == null) return
        if (!isMirroringEnabled(this)) return
        val pkg = sbn.packageName ?: return
        if (pkg == packageName || pkg == "android" || pkg == "com.android.systemui") return

        val n = sbn.notification ?: return
        val flags = n.flags
        if ((flags and Notification.FLAG_ONGOING_EVENT) != 0 ||
            (flags and Notification.FLAG_FOREGROUND_SERVICE) != 0 ||
            (flags and Notification.FLAG_GROUP_SUMMARY) != 0
        ) {
            return
        }

        val extras = n.extras ?: return
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim().orEmpty()
        val bigText = extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()?.trim().orEmpty()
        val shortText = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.trim().orEmpty()
        val text = bigText.ifEmpty { shortText }
        if (title.isEmpty() && text.isEmpty()) return

        // Deduplicate rapid identical updates (e.g. progress/re-posts within 2 seconds)
        val sig = "$pkg|$title|$text"
        val now = System.currentTimeMillis()
        val prev = recent[sig]
        if (prev != null && now - prev < 2500L) return
        recent[sig] = now
        if (recent.size > 64) {
            recent.entries.removeIf { now - it.value > 15_000L }
        }

        // Capture Direct-Reply RemoteInput if available (WhatsApp, Signal, Telegram, Messages, etc.)
        var canReply = false
        n.actions?.forEach { act ->
            val ri = act.remoteInputs?.firstOrNull()
            if (ri != null && act.actionIntent != null) {
                replyActions[sbn.key] = Pair(act.actionIntent, ri)
                canReply = true
            }
        }

        val appName = try {
            val ai = packageManager.getApplicationInfo(pkg, 0)
            packageManager.getApplicationLabel(ai).toString()
        } catch (_: Exception) {
            pkg.substringAfterLast('.')
        }

        val otp = extractOtp(title, text)
        val payload = JSONObject()
            .put("key", sbn.key)
            .put("package", pkg)
            .put("app_name", appName)
            .put("title", title)
            .put("text", text)
            .put("otp", otp)
            .put("can_reply", canReply)

        sender.execute { postToDesktop(payload) }
    }

    private fun postToDesktop(payload: JSONObject) {
        val prefs = getSharedPreferences(DesktopMediaService.PREFS, Context.MODE_PRIVATE)
        val token = prefs.getString(DesktopMediaService.KEY_TOKEN, "").orEmpty()
        val pin = prefs.getString(DesktopMediaService.KEY_PIN, "").orEmpty()
        val primary = prefs.getString(DesktopMediaService.KEY_BASE_URL, "").orEmpty()
        val known = prefs.getString(DesktopMediaService.KEY_KNOWN_URLS, "").orEmpty()
            .split("\n").map { it.trim() }.filter { it.isNotEmpty() }
        if (token.isEmpty()) return

        val urls = (listOf(primary) + known).filter { it.isNotEmpty() }.distinct()
        for (url in urls) {
            try {
                BridgeHttp(url, token, pin).postJson("/api/v1/phone/notification", payload)
                return
            } catch (_: Exception) {
                continue
            }
        }
    }

    companion object {
        private const val KEY_MIRROR_ENABLED = "mirror_notifications_enabled"
        private val OTP_CONTEXT = Pattern.compile(
            "(code|otp|tan|pin|passcode|token|verifizier|bestätig|sicherheit|login|anmeld|einmal|2fa|auth)",
            Pattern.CASE_INSENSITIVE,
        )
        private val OTP_DIGITS = Pattern.compile("\\b(\\d{4,8}|\\d{3}[-\\s]\\d{3})\\b")

        @Volatile private var instance: PhoneNotificationListener? = null
        private val replyActions = ConcurrentHashMap<String, Pair<PendingIntent, RemoteInput>>()

        fun hasPermission(ctx: Context): Boolean {
            val flat = Settings.Secure.getString(ctx.contentResolver, "enabled_notification_listeners").orEmpty()
            val expected = ComponentName(ctx, PhoneNotificationListener::class.java).flattenToString()
            return flat.split(':').any { it.equals(expected, ignoreCase = true) || it.contains(ctx.packageName) }
        }

        fun isMirroringEnabled(ctx: Context): Boolean =
            ctx.getSharedPreferences(DesktopMediaService.PREFS, Context.MODE_PRIVATE)
                .getBoolean(KEY_MIRROR_ENABLED, true)

        fun setMirroringEnabled(ctx: Context, enabled: Boolean) {
            ctx.getSharedPreferences(DesktopMediaService.PREFS, Context.MODE_PRIVATE).edit()
                .putBoolean(KEY_MIRROR_ENABLED, enabled)
                .apply()
        }

        fun replyTo(ctx: Context, key: String, replyText: String): Boolean {
            val pair = replyActions[key] ?: return false
            return try {
                val (pendingIntent, remoteInput) = pair
                val fill = Intent()
                val bundle = Bundle().apply { putCharSequence(remoteInput.resultKey, replyText) }
                RemoteInput.addResultsToIntent(arrayOf(remoteInput), fill, bundle)
                pendingIntent.send(ctx, 0, fill)
                true
            } catch (_: Exception) {
                false
            }
        }

        fun dismiss(key: String) {
            try {
                instance?.cancelNotification(key)
            } catch (_: Exception) {
            }
        }

        private fun extractOtp(title: String, text: String): String {
            val combined = "$title $text"
            if (!OTP_CONTEXT.matcher(combined).find()) return ""
            val m = OTP_DIGITS.matcher(combined)
            return if (m.find()) m.group(1)?.replace(Regex("[-\\s]"), "").orEmpty() else ""
        }
    }
}
