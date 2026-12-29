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
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import java.util.regex.Pattern

/**
 * Mirrors Android notifications (including detected 2FA OTPs, Direct-Reply actions,
 * and quick actions like "Mark as read" / "Archive" / "Delete") over the encrypted,
 * TLS-pinned bridge to the Arch Linux desktop.
 *
 * Also runs a lightweight on-demand long-poll after mirroring a notification so
 * Reply / Mark-as-read / Dismiss from the PC execute immediately even while the
 * phone screen is off and HyprLink is not open.
 */
class PhoneNotificationListener : NotificationListenerService() {
    private val sender = Executors.newSingleThreadExecutor()
    private val recent = ConcurrentHashMap<String, Long>()
    private val activeContentByKey = ConcurrentHashMap<String, String>()
    private val seenEventHashes = ConcurrentHashMap<String, Long>()
    private val seenLoaded = AtomicBoolean(false)
    private val pollerActive = AtomicBoolean(false)
    private val pollUntilMs = AtomicLong(0L)

    override fun onListenerConnected() {
        super.onListenerConnected()
        instance = this
        loadSeenEventHashes()
        seedActiveNotifications()
    }

    override fun onListenerDisconnected() {
        if (instance === this) instance = null
        pollUntilMs.set(0L)
        super.onListenerDisconnected()
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        pollUntilMs.set(0L)
        sender.shutdownNow()
        super.onDestroy()
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification?) {
        sbn?.key?.let {
            replyActions.remove(it)
            quickActions.remove(it)
            contentIntents.remove(it)
            activeContentByKey.remove(it)
            pendingVaultPayloads.remove(it)
        }
    }

    private fun extractEventTimeMs(n: Notification, extras: Bundle): Long {
        var latest = 0L
        try {
            @Suppress("DEPRECATION")
            val msgs = extras.getParcelableArray(Notification.EXTRA_MESSAGES)
            if (msgs != null) {
                for (item in msgs) {
                    val b = item as? Bundle ?: continue
                    val t = b.getLong("time", 0L)
                    if (t > latest) latest = t
                }
            }
        } catch (_: Exception) {
        }
        return if (latest > 0L) latest else n.`when`
    }

    private fun extractTitleAndText(extras: Bundle): Pair<String, String> {
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim().orEmpty()
        val bigText = extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()?.trim().orEmpty()
        val shortText = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.trim().orEmpty()
        return Pair(title, bigText.ifEmpty { shortText })
    }

    private fun hashEvent(raw: String): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(raw.toByteArray(Charsets.UTF_8))
        val sb = StringBuilder(24)
        for (i in 0 until 12) {
            sb.append(String.format("%02x", digest[i]))
        }
        return sb.toString()
    }

    private fun loadSeenEventHashes() {
        if (!seenLoaded.compareAndSet(false, true)) return
        val now = System.currentTimeMillis()
        try {
            val raw = getSharedPreferences(DesktopMediaService.PREFS, Context.MODE_PRIVATE)
                .getString(KEY_SEEN_EVENT_HASHES, "").orEmpty()
            if (raw.isEmpty()) return
            for (part in raw.split(',')) {
                val idx = part.indexOf(':')
                if (idx <= 0) continue
                val h = part.substring(0, idx)
                val ts = part.substring(idx + 1).toLongOrNull() ?: continue
                if (now - ts < SEEN_EVENT_TTL_MS) {
                    seenEventHashes[h] = ts
                }
            }
        } catch (_: Exception) {
        }
    }

    private fun persistSeenEventHashes(now: Long) {
        try {
            seenEventHashes.entries.removeIf { now - it.value >= SEEN_EVENT_TTL_MS }
            val trimmed = seenEventHashes.entries
                .sortedByDescending { it.value }
                .take(MAX_SEEN_EVENT_HASHES)
            val serialized = trimmed.joinToString(",") { "${it.key}:${it.value}" }
            getSharedPreferences(DesktopMediaService.PREFS, Context.MODE_PRIVATE).edit()
                .putString(KEY_SEEN_EVENT_HASHES, serialized)
                .apply()
        } catch (_: Exception) {
        }
    }

    private fun seedActiveNotifications() {
        val now = System.currentTimeMillis()
        try {
            val list = activeNotifications ?: return
            for (sbn in list) {
                val pkg = sbn.packageName ?: continue
                if (pkg in OWN_AND_SYSTEM || pkg == packageName) continue
                val n = sbn.notification ?: continue
                val extras = n.extras ?: continue
                val (title, text) = extractTitleAndText(extras)
                if (title.isEmpty() && text.isEmpty()) continue
                activeContentByKey[sbn.key] = "$pkg|$title|$text"
                val eventTimeMs = extractEventTimeMs(n, extras)
                if (eventTimeMs > 0L) {
                    seenEventHashes[hashEvent("$pkg|$title|$text|$eventTimeMs")] = now
                }
            }
            persistSeenEventHashes(now)
        } catch (_: Exception) {
        }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn == null) return
        if (!isMirroringEnabled(this)) return
        val pkg = sbn.packageName ?: return
        if (pkg in OWN_AND_SYSTEM || pkg == packageName) return
        if (pkg in blockedApps(this)) return

        val n = sbn.notification ?: return
        val flags = n.flags
        if (!shouldMirrorFlags(sbn.isOngoing, flags, isAllowLocalOnlyEnabled(this))) {
            return
        }

        val extras = n.extras ?: return
        val (title, text) = extractTitleAndText(extras)
        if (title.isEmpty() && text.isEmpty()) return

        // Always refresh interactive intents/actions so Reply & Open stay valid even on silent re-posts
        n.contentIntent?.let { contentIntents[sbn.key] = it }
        allowedOpenPackages.add(pkg)

        var canReply = false
        var replyTitle = getString(R.string.reply)
        val actionsJson = JSONArray()
        val rawActions = n.actions?.toList() ?: emptyList()
        if (rawActions.isNotEmpty()) {
            quickActions[sbn.key] = rawActions
        }
        rawActions.forEachIndexed { idx, act ->
            val ri = act.remoteInputs?.firstOrNull()
            val actTitle = act.title?.toString()?.trim().orEmpty()
            if (ri != null && act.actionIntent != null) {
                replyActions[sbn.key] = Pair(act.actionIntent, ri)
                canReply = true
                if (actTitle.isNotEmpty()) replyTitle = actTitle
            } else if (act.actionIntent != null && actTitle.isNotEmpty()) {
                actionsJson.put(
                    JSONObject()
                        .put("index", idx)
                        .put("title", actTitle)
                )
            }
        }

        loadSeenEventHashes()
        val now = System.currentTimeMillis()
        val contentSig = "$pkg|$title|$text"
        val eventTimeMs = extractEventTimeMs(n, extras)

        // 1. Skip unchanged standing notifications (e.g. WhatsApp/Instagram re-posting all unread chats when 1 new message arrives)
        val prevContent = activeContentByKey.put(sbn.key, contentSig)
        if (prevContent == contentSig) return

        // 2. Skip stale status-bar re-deliveries (e.g. listener rebind / old postTime > 90s ago)
        if (sbn.postTime > 0L && now - sbn.postTime > MAX_POST_AGE_MS) return

        // 3. Skip silent re-posts (FLAG_ONLY_ALERT_ONCE) carrying an older message timestamp (> 3 min old)
        if ((flags and Notification.FLAG_ONLY_ALERT_ONCE) != 0 &&
            eventTimeMs > 0L &&
            now - eventTimeMs > MAX_SILENT_UPDATE_AGE_MS
        ) {
            return
        }

        // 4. Skip already-seen (package, title, text, eventTimeMs) across key changes & restarts (hashed, no plaintext stored)
        if (eventTimeMs > 0L) {
            val eventHash = hashEvent("$contentSig|$eventTimeMs")
            val prevEventTs = seenEventHashes.put(eventHash, now)
            if (prevEventTs != null && now - prevEventTs < SEEN_EVENT_TTL_MS) {
                return
            }
            persistSeenEventHashes(now)
        }

        // 5. Fallback rapid duplicate suppression for apps without a message timestamp
        val prev = recent[contentSig]
        if (prev != null && now - prev < 15_000L) return
        recent[contentSig] = now
        if (recent.size > 64) {
            recent.entries.removeIf { now - it.value > 60_000L }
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
            .put("reply_title", replyTitle)
            .put("actions", actionsJson)
            .put("when_ms", eventTimeMs)
            .put("post_time_ms", sbn.postTime)

        val queuedAt = now
        sender.execute {
            // Drop stale notifications that sat in the queue while the phone was offline
            if (System.currentTimeMillis() - queuedAt > MAX_QUEUE_AGE_MS) return@execute
            if (!LinkPolicy.mayTry(this)) return@execute // Nobody to send it to on this network.
            val activeUrl = postToDesktop(payload)
            if (activeUrl != null) {
                // Keep listening for Reply / Mark-as-read / Dismiss commands for 2 minutes
                pollUntilMs.set(System.currentTimeMillis() + 120_000L)
                ensureActionPoller(activeUrl)
            }
        }
    }

    private fun readBridgeCreds(): Triple<String, String, List<String>>? {
        val prefs = getSharedPreferences(DesktopMediaService.PREFS, Context.MODE_PRIVATE)
        val token = DesktopMediaService.readToken(this)
        val pin = DesktopMediaService.readPin(this)
        val primary = prefs.getString(DesktopMediaService.KEY_BASE_URL, "").orEmpty()
        val known = prefs.getString(DesktopMediaService.KEY_KNOWN_URLS, "").orEmpty()
            .split("\n").map { it.trim() }.filter { it.isNotEmpty() }
        if (token.isEmpty() || pin.isEmpty()) return null
        val urls = (listOf(primary) + known).filter { it.isNotEmpty() }.distinct()
        if (urls.isEmpty()) return null
        return Triple(token, pin, urls)
    }

    private fun bufferDeferredForVault(key: String, payload: JSONObject) {
        val now = System.currentTimeMillis()
        pendingVaultPayloads.entries.removeIf { now - it.value.first > MAX_VAULT_BUFFER_AGE_MS }
        pendingVaultPayloads[key] = Pair(now, payload)
        if (pendingVaultPayloads.size > MAX_VAULT_BUFFER_SIZE) {
            val oldestKey = pendingVaultPayloads.entries.minByOrNull { it.value.first }?.key
            if (oldestKey != null) pendingVaultPayloads.remove(oldestKey)
        }
    }

    /**
     * Handles a 401 (expired session, "sign out everywhere", revoked device): renews the session
     * with the Device Key and returns the new token, or "" when there is none to continue with.
     */
    private fun renewAfter401(url: String, pin: String, staleToken: String): String {
        val renewed = DeviceReauth.renew(this, url, pin, staleToken)
        return when (renewed.outcome) {
            DeviceReauth.Outcome.RENEWED -> renewed.token
            DeviceReauth.Outcome.REJECTED -> {
                clearSensitiveState()
                DesktopMediaService.clearToken(this)
                ""
            }
            DeviceReauth.Outcome.SIGNED_OUT -> {
                clearSensitiveState()
                ""
            }
            DeviceReauth.Outcome.TRANSIENT -> ""
        }
    }

    private fun postToDesktop(payload: JSONObject, deferOn403: Boolean = true): String? {
        val (storedToken, pin, urls) = readBridgeCreds() ?: return null
        var token = storedToken
        val vtok = activeVaultToken
        val key = payload.optString("key")
        var renewedOnce = false
        val queue = ArrayDeque(urls)
        while (queue.isNotEmpty()) {
            val url = queue.removeFirst()
            try {
                BridgeHttp(url, token, pin, vtok).postJson("/api/v1/phone/notification", payload)
                if (key.isNotEmpty() && deferOn403) pendingVaultPayloads.remove(key)
                return url
            } catch (e: BridgeHttp.HttpError) {
                if (e.code == 401) {
                    if (renewedOnce) return null
                    renewedOnce = true
                    token = renewAfter401(url, pin, token)
                    if (token.isEmpty()) return null
                    queue.addFirst(url) // retry this desktop once with the renewed session
                    continue
                }
                if (e.code == 403) {
                    when (forbiddenAction(e)) {
                        ForbiddenAction.VAULT_LOCKED -> {
                            // Vault is locked on desktop: drop the stale in-memory Vault token and
                            // coalesce recent notifications in memory so unlocking delivers them.
                            if (vtok.isNotEmpty() && activeVaultToken == vtok) {
                                activeVaultToken = ""
                            }
                            if (deferOn403 && key.isNotEmpty()) {
                                bufferDeferredForVault(key, payload)
                            }
                        }
                        ForbiddenAction.FEATURE_DISABLED -> {
                            // Notifications are switched off on desktop: keep the Vault token and
                            // never hold on to notification content that will not be delivered.
                            pendingVaultPayloads.clear()
                        }
                        ForbiddenAction.OTHER -> {
                            if (key.isNotEmpty()) pendingVaultPayloads.remove(key)
                        }
                    }
                    return null
                }
            } catch (_: Exception) {
                continue
            }
        }
        return null
    }

    private fun flushDeferredForVault() {
        val now = System.currentTimeMillis()
        pendingVaultPayloads.entries.removeIf { now - it.value.first > MAX_VAULT_BUFFER_AGE_MS }
        val snapshot = pendingVaultPayloads.entries
            .sortedBy { it.value.first }
            .map { Pair(it.key, it.value) }
        if (snapshot.isEmpty()) return
        sender.execute {
            var lastUrl: String? = null
            for ((key, entry) in snapshot) {
                if (activeVaultToken.isEmpty()) break
                val url = postToDesktop(entry.second, deferOn403 = false)
                if (url != null) {
                    // Atomic remove(key, entry) so a newer notification for the same key is preserved
                    pendingVaultPayloads.remove(key, entry)
                    lastUrl = url
                } else {
                    break
                }
            }
            if (lastUrl != null) {
                pollUntilMs.set(System.currentTimeMillis() + 120_000L)
                ensureActionPoller(lastUrl)
            }
        }
    }

    private fun ensureActionPoller(preferredUrl: String) {
        if (!pollerActive.compareAndSet(false, true)) return
        Thread({
            var currentUrl = preferredUrl
            var authStopped = false
            try {
                while (System.currentTimeMillis() < pollUntilMs.get() && instance != null) {
                    val creds = readBridgeCreds() ?: break
                    if (!LinkPolicy.mayTry(this)) {
                        pollUntilMs.set(0L)
                        break
                    }
                    val (token, pin, urls) = creds
                    val vtok = activeVaultToken
                    val candidates = (listOf(currentUrl) + urls).distinct()
                    var ok = false
                    for (url in candidates) {
                        try {
                            val resp = BridgeHttp(url, token, pin, vtok).getJson(
                                "/api/v1/phone/actions/wait?timeout=25",
                                readTimeoutMs = 32000,
                            )
                            currentUrl = url
                            ok = true
                            val cmds = resp.optJSONArray("commands")
                            if (cmds != null) {
                                for (i in 0 until cmds.length()) {
                                    val cmd = cmds.optJSONObject(i) ?: continue
                                    executeDesktopCommand(cmd)
                                }
                            }
                            break
                        } catch (e: BridgeHttp.HttpError) {
                            if (e.code == 401) {
                                // Renewed: the next round reads the new token from SecureStore.
                                if (renewAfter401(url, pin, token).isEmpty()) authStopped = true
                                break
                            }
                            if (e.code == 403) {
                                if (forbiddenAction(e) == ForbiddenAction.VAULT_LOCKED &&
                                    vtok.isNotEmpty() && activeVaultToken == vtok
                                ) {
                                    activeVaultToken = ""
                                }
                                authStopped = true
                                break
                            }
                            continue
                        } catch (_: Exception) {
                            continue
                        }
                    }
                    if (authStopped) {
                        pollUntilMs.set(0L)
                        break
                    }
                    if (!ok) {
                        try {
                            Thread.sleep(3000)
                        } catch (_: InterruptedException) {
                            break
                        }
                    }
                }
            } finally {
                pollerActive.set(false)
                // If another notification arrived right as we exited, restart cleanly
                if (!authStopped && System.currentTimeMillis() < pollUntilMs.get() && instance != null) {
                    ensureActionPoller(currentUrl)
                }
            }
        }, "HyprLink-NotifActions").apply {
            isDaemon = true
            start()
        }
    }

    private fun executeDesktopCommand(cmd: JSONObject) {
        val type = cmd.optString("type")
        val key = cmd.optString("key")
        if (key.isEmpty()) return
        when (type) {
            "reply" -> {
                val text = cmd.optString("text")
                if (text.isNotEmpty()) replyTo(this, key, text)
            }
            "action" -> {
                val index = cmd.optInt("index", -1)
                if (index >= 0) triggerAction(this, key, index)
            }
            "open" -> openNotification(this, key, cmd.optString("package"))
            "dismiss" -> dismiss(key)
        }
    }

    companion object {
        private const val KEY_MIRROR_ENABLED = "mirror_notifications_enabled"
        private const val KEY_BLOCKED_APPS = "blocked_notification_apps"
        private val OWN_AND_SYSTEM = setOf("android", "com.android.systemui", "com.android.shell")
        private const val KEY_ALLOW_LOCAL_ONLY = "allow_local_only_notifications"
        private const val KEY_SEEN_EVENT_HASHES = "seen_notif_event_hashes_v1"
        private const val SEEN_EVENT_TTL_MS = 24L * 60L * 60L * 1000L
        private const val MAX_SEEN_EVENT_HASHES = 200
        private const val MAX_POST_AGE_MS = 90_000L
        private const val MAX_SILENT_UPDATE_AGE_MS = 3L * 60L * 1000L
        private const val MAX_QUEUE_AGE_MS = 45_000L
        private const val MAX_VAULT_BUFFER_AGE_MS = 10L * 60L * 1000L
        private const val MAX_VAULT_BUFFER_SIZE = 10
        private val OTP_CONTEXT = Pattern.compile(
            "(code|otp|tan|pin|passcode|token|verifizier|bestätig|sicherheit|login|anmeld|einmal|2fa|auth)",
            Pattern.CASE_INSENSITIVE,
        )
        private val OTP_DIGITS = Pattern.compile("\\b(\\d{4,8}|\\d{3}[-\\s]\\d{3})\\b")

        @Volatile private var instance: PhoneNotificationListener? = null
        // Strictly in-memory Vault token (never persisted to disk/SharedPreferences).
        @Volatile private var activeVaultToken: String = ""
        private val pendingVaultPayloads = ConcurrentHashMap<String, Pair<Long, JSONObject>>()
        private val replyActions = ConcurrentHashMap<String, Pair<PendingIntent, RemoteInput>>()
        private val quickActions = ConcurrentHashMap<String, List<Notification.Action>>()
        private val contentIntents = ConcurrentHashMap<String, PendingIntent>()
        private val allowedOpenPackages = ConcurrentHashMap.newKeySet<String>()
        private val recentReplies = ConcurrentHashMap<String, Long>()

        /**
         * Determines whether a notification with the given flags may be mirrored.
         * Physically blocks ongoing, foreground-service, group-summary, and (by default)
         * FLAG_LOCAL_ONLY notifications unless explicitly opted in from desktop settings.
         */
        enum class ForbiddenAction { VAULT_LOCKED, FEATURE_DISABLED, OTHER }

        /** Classifies a desktop 403 so only a locked Vault clears the token / buffers content. */
        fun forbiddenAction(e: BridgeHttp.HttpError): ForbiddenAction = when {
            e.featureDisabled -> ForbiddenAction.FEATURE_DISABLED
            e.requiresVault -> ForbiddenAction.VAULT_LOCKED
            else -> ForbiddenAction.OTHER
        }

        fun shouldMirrorFlags(isOngoing: Boolean, flags: Int, allowLocalOnly: Boolean): Boolean {
            if (isOngoing) return false
            if ((flags and Notification.FLAG_ONGOING_EVENT) != 0) return false
            if ((flags and Notification.FLAG_FOREGROUND_SERVICE) != 0) return false
            if ((flags and Notification.FLAG_GROUP_SUMMARY) != 0) return false
            if (!allowLocalOnly && (flags and Notification.FLAG_LOCAL_ONLY) != 0) return false
            return true
        }

        fun clearSensitiveState() {
            activeVaultToken = ""
            pendingVaultPayloads.clear()
            replyActions.clear()
            quickActions.clear()
            contentIntents.clear()
            allowedOpenPackages.clear()
            recentReplies.clear()
            instance?.activeContentByKey?.clear()
            instance?.pollUntilMs?.set(0L)
        }

        fun setVaultToken(ctx: Context, token: String) {
            val clean = token.trim()
            activeVaultToken = clean
            if (clean.isNotEmpty() && isMirroringEnabled(ctx)) {
                instance?.flushDeferredForVault()
            }
        }

        fun hasPermission(ctx: Context): Boolean {
            val flat = Settings.Secure.getString(ctx.contentResolver, "enabled_notification_listeners").orEmpty()
            val expected = ComponentName(ctx, PhoneNotificationListener::class.java)
            return flat.split(':').any { raw ->
                val cn = ComponentName.unflattenFromString(raw.trim())
                cn != null && cn == expected
            }
        }

        fun isMirroringEnabled(ctx: Context): Boolean =
            ctx.getSharedPreferences(DesktopMediaService.PREFS, Context.MODE_PRIVATE)
                .getBoolean(KEY_MIRROR_ENABLED, true)

        fun setMirroringEnabled(ctx: Context, enabled: Boolean) {
            ctx.getSharedPreferences(DesktopMediaService.PREFS, Context.MODE_PRIVATE).edit()
                .putBoolean(KEY_MIRROR_ENABLED, enabled)
                .apply()
            if (!enabled) clearSensitiveState()
        }

        /** Apps whose notifications stay on this phone. */
        fun blockedApps(ctx: Context): Set<String> =
            ctx.getSharedPreferences(DesktopMediaService.PREFS, Context.MODE_PRIVATE)
                .getStringSet(KEY_BLOCKED_APPS, emptySet()).orEmpty()

        fun setAppBlocked(ctx: Context, pkg: String, blocked: Boolean) {
            val apps = blockedApps(ctx).toMutableSet() // the returned set must not be changed
            if (if (blocked) apps.add(pkg) else apps.remove(pkg)) {
                ctx.getSharedPreferences(DesktopMediaService.PREFS, Context.MODE_PRIVATE).edit().putStringSet(KEY_BLOCKED_APPS, apps).apply()
            }
            if (blocked) pendingVaultPayloads.entries.removeIf { it.value.second.optString("package") == pkg }
        }

        /** Every app that can be opened, and those that are showing a notification right now. */
        fun listApps(ctx: Context): List<Map<String, Any>> {
            val pm = ctx.packageManager
            val launchable = pm.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER), 0).map { it.activityInfo.packageName }
            val showing = runCatching { instance?.activeNotifications?.map { it.packageName } }.getOrNull().orEmpty()
            val blocked = blockedApps(ctx)
            return (launchable + showing + blocked).toSet().minus(OWN_AND_SYSTEM + ctx.packageName).mapNotNull { pkg ->
                val name = runCatching { pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString() }.getOrNull() ?: return@mapNotNull null
                mapOf("package" to pkg, "name" to name, "blocked" to (pkg in blocked))
            }
        }

        fun isAllowLocalOnlyEnabled(ctx: Context): Boolean =
            ctx.getSharedPreferences(DesktopMediaService.PREFS, Context.MODE_PRIVATE)
                .getBoolean(KEY_ALLOW_LOCAL_ONLY, false)

        fun setAllowLocalOnlyEnabled(ctx: Context, enabled: Boolean) {
            ctx.getSharedPreferences(DesktopMediaService.PREFS, Context.MODE_PRIVATE).edit()
                .putBoolean(KEY_ALLOW_LOCAL_ONLY, enabled)
                .apply()
        }

        fun replyTo(ctx: Context, key: String, replyText: String): Boolean {
            val trimmed = replyText.trim()
            if (trimmed.isEmpty()) return false
            val dedupKey = "$key|$trimmed"
            val now = System.currentTimeMillis()
            val prev = recentReplies.put(dedupKey, now)
            if (prev != null && now - prev < 5000L) return true
            if (recentReplies.size > 32) {
                recentReplies.entries.removeIf { now - it.value > 15_000L }
            }
            val pair = replyActions[key] ?: return false
            return try {
                val (pendingIntent, remoteInput) = pair
                val fill = Intent()
                val bundle = Bundle().apply { putCharSequence(remoteInput.resultKey, trimmed) }
                RemoteInput.addResultsToIntent(arrayOf(remoteInput), fill, bundle)
                pendingIntent.send(ctx, 0, fill)
                true
            } catch (_: Exception) {
                false
            }
        }

        fun triggerAction(ctx: Context, key: String, index: Int): Boolean {
            val act = quickActions[key]?.getOrNull(index) ?: return false
            val pi = act.actionIntent ?: return false
            return try {
                pi.send(ctx, 0, Intent())
                true
            } catch (_: Exception) {
                false
            }
        }

        fun openNotification(ctx: Context, key: String, pkg: String): Boolean {
            val pi = contentIntents[key]
            if (pi != null) {
                try {
                    pi.send()
                    return true
                } catch (_: Exception) {
                }
            }
            if (pkg.isNotEmpty() && allowedOpenPackages.contains(pkg)) {
                try {
                    val launch = ctx.packageManager.getLaunchIntentForPackage(pkg)
                    if (launch != null) {
                        launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
                        ctx.startActivity(launch)
                        return true
                    }
                } catch (_: Exception) {
                }
            }
            return false
        }

        fun dismiss(key: String) {
            try {
                instance?.cancelNotification(key)
            } catch (_: Exception) {
            }
        }

        internal fun extractOtp(title: String, text: String): String {
            val combined = "$title $text"
            if (!OTP_CONTEXT.matcher(combined).find()) return ""
            val m = OTP_DIGITS.matcher(combined)
            return if (m.find()) m.group(1)?.replace(Regex("[-\\s]"), "").orEmpty() else ""
        }
    }
}
