package dev.matjeschk.hyprlink

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.drawable.Icon
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import androidx.core.content.FileProvider
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.util.concurrent.Executors

/**
 * Mirrors the desktop's MPRIS player as an Android media notification (KDE-Connect style).
 * Long-polls GET /api/v1/media/wait and forwards play/pause/next/previous back to the desktop.
 */
class DesktopMediaService : Service() {
    private val main = Handler(Looper.getMainLooper())
    private val actions = Executors.newSingleThreadExecutor()
    private lateinit var session: MediaSession
    private lateinit var notifications: NotificationManager
    @Volatile private var running = false
    @Volatile private var http: BridgeHttp? = null
    @Volatile private var currentBaseUrl = ""
    @Volatile private var currentToken = ""
    @Volatile private var currentPin = ""
    @Volatile private var knownUrls: List<String> = emptyList()
    private var worker: Thread? = null
    private var hostLabel = "Desktop"
    private var lastArtSig = ""
    private var artBitmap: Bitmap? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        notifications = getSystemService(NotificationManager::class.java)
        notifications.createNotificationChannel(
            NotificationChannel(CHANNEL_MEDIA, "Desktop Media", NotificationManager.IMPORTANCE_LOW).apply {
                description = "Controls media playback on your Linux desktop"
                setShowBadge(false)
            },
        )
        notifications.createNotificationChannel(
            NotificationChannel(CHANNEL_LINK, "Desktop Connection", NotificationManager.IMPORTANCE_MIN).apply {
                description = "Keeps the desktop connection active for media & clipboard sync"
                setShowBadge(false)
            },
        )
        session = MediaSession(this, "HyprLinkDesktop").apply {
            setCallback(
                object : MediaSession.Callback() {
                    override fun onPlay() = sendAction("play")
                    override fun onPause() = sendAction("pause")
                    override fun onSkipToNext() = sendAction("next")
                    override fun onSkipToPrevious() = sendAction("prev")
                },
                main,
            )
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_TOGGLE -> sendAction("play_pause")
            ACTION_NEXT -> sendAction("next")
            ACTION_PREV -> sendAction("prev")
        }
        val prefs = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val base = prefs.getString(KEY_BASE_URL, "").orEmpty()
        val token = prefs.getString(KEY_TOKEN, "").orEmpty()
        val pin = prefs.getString(KEY_PIN, "").orEmpty()
        val savedKnown = prefs.getString(KEY_KNOWN_URLS, "").orEmpty()
            .split("\n").map { it.trim() }.filter { it.isNotEmpty() }
        hostLabel = prefs.getString(KEY_HOST, "").orEmpty().ifEmpty { "Desktop" }
        if (base.isEmpty() || token.isEmpty() || !prefs.getBoolean(KEY_ENABLED, true)) {
            stopSelf()
            return START_NOT_STICKY
        }
        val endpointChanged = base != currentBaseUrl || token != currentToken || pin != currentPin
        currentBaseUrl = base
        currentToken = token
        currentPin = pin
        knownUrls = (listOf(base) + savedKnown).distinct()
        http = BridgeHttp(base, token, pin)
        val idle = idleNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION_ID, idle, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        } else {
            startForeground(NOTIFICATION_ID, idle)
        }
        if (endpointChanged && worker?.isAlive == true) {
            worker?.interrupt()
            worker = null
        }
        if (worker?.isAlive != true) {
            running = true
            worker = Thread(::pollLoop, "hyprlink-media").apply { isDaemon = true; start() }
        }
        return START_STICKY
    }

    override fun onDestroy() {
        running = false
        worker?.interrupt()
        actions.shutdownNow()
        session.isActive = false
        session.release()
        super.onDestroy()
    }

    private fun pollLoop() {
        var since = ""
        var clipSeq = -1
        var backoffMs = 3000L
        while (running) {
            try {
                val client = http ?: break
                val state = client.getJson(
                    "/api/v1/media/wait?since=$since&clip_seq=$clipSeq&timeout=25",
                    readTimeoutMs = 40000,
                )
                since = state.optString("sig")
                backoffMs = 3000L
                val cb = state.optJSONObject("clipboard")
                if (cb != null) {
                    val seq = cb.optInt("seq", 0)
                    val kind = cb.optString("kind", "text")
                    val text = cb.optString("text", "")
                    val mediaId = cb.optString("media_id", "")
                    val filename = cb.optString("filename", "clipboard.bin")
                    val source = cb.optString("source", "desktop")
                    if (clipSeq < 0) {
                        clipSeq = seq
                    } else if (seq > clipSeq) {
                        clipSeq = seq
                        if (source != "phone") {
                            if (kind == "text" && isAutoClipboardEnabled(this) && text.isNotEmpty() && text != lastBackgroundClip) {
                                lastBackgroundClip = text
                                main.post { writeSystemClipboard(text) }
                            } else if ((kind == "image" || kind == "file") && isAutoClipboardMediaEnabled(this) && mediaId.isNotEmpty() && mediaId != lastBackgroundMediaId) {
                                lastBackgroundMediaId = mediaId
                                try {
                                    val bytes = client.getBytes("/api/v1/clipboard/media?id=$mediaId", readTimeoutMs = 20000)
                                    if (bytes.isNotEmpty()) {
                                        main.post { writeSystemClipboardMedia(this, filename, bytes) }
                                    }
                                } catch (_: Exception) {}
                            }
                        }
                    }
                }
                if (state.optString("art_url").isNotEmpty() && state.optString("art_url") != lastArtSig) {
                    lastArtSig = state.optString("art_url")
                    artBitmap = loadArt(client)
                } else if (state.optString("art_url").isEmpty()) {
                    lastArtSig = ""
                    artBitmap = null
                }
                main.post { render(state) }
            } catch (e: BridgeHttp.HttpError) {
                if (e.code == 401) {
                    main.post { stopSelf() }
                    return
                }
                sleepQuietly(backoffMs)
                backoffMs = (backoffMs * 2).coerceAtMost(30000L)
            } catch (_: InterruptedException) {
                return
            } catch (_: Exception) {
                // Before showing offline, try roaming to another known URL or UDP-discovered IP of the same pinned desktop
                if (tryRoamToReachableEndpoint()) {
                    since = ""
                    backoffMs = 3000L
                    continue
                }
                main.post { render(null) }
                sleepQuietly(backoffMs)
                backoffMs = (backoffMs * 2).coerceAtMost(30000L)
            }
        }
    }

    private fun tryRoamToReachableEndpoint(): Boolean {
        val candidates = LinkedHashSet<String>()
        knownUrls.forEach { if (it != currentBaseUrl) candidates.add(it) }
        udpDiscoverCandidates().forEach { candidates.add(it) }
        for (url in candidates) {
            if (!running) return false
            try {
                val probeClient = BridgeHttp(url, currentToken, currentPin)
                val health = probeClient.getJson("/api/v1/health", readTimeoutMs = 2500)
                if (health.optString("service") == "quickshell-ai-mobile-bridge") {
                    currentBaseUrl = url
                    http = probeClient
                    knownUrls = (listOf(url) + knownUrls).distinct().take(12)
                    getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                        .putString(KEY_BASE_URL, url)
                        .putString(KEY_KNOWN_URLS, knownUrls.joinToString("\n"))
                        .apply()
                    return true
                }
            } catch (_: Exception) {
                continue
            }
        }
        return false
    }

    private fun udpDiscoverCandidates(): List<String> {
        val out = LinkedHashSet<String>()
        var sock: DatagramSocket? = null
        try {
            sock = DatagramSocket().apply {
                broadcast = true
                soTimeout = 450
            }
            val req = "HYPRLINK_DISCOVER".toByteArray(Charsets.UTF_8)
            sock.send(DatagramPacket(req, req.size, InetAddress.getByName("255.255.255.255"), 8766))
            val buf = ByteArray(1024)
            val deadline = System.currentTimeMillis() + 500
            while (System.currentTimeMillis() < deadline && running) {
                val pkt = DatagramPacket(buf, buf.size)
                try {
                    sock.receive(pkt)
                    val obj = JSONObject(String(pkt.data, 0, pkt.length, Charsets.UTF_8))
                    if (obj.optString("service") != "quickshell-ai-mobile-bridge") continue
                    val port = obj.optInt("port", 8765)
                    pkt.address?.hostAddress?.let { out.add("https://$it:$port") }
                    val ips = obj.optJSONArray("ips")
                    if (ips != null) {
                        for (i in 0 until ips.length()) {
                            val ip = ips.optString(i).trim()
                            if (ip.isNotEmpty()) out.add("https://$ip:$port")
                        }
                    }
                } catch (_: Exception) {
                    break
                }
            }
        } catch (_: Exception) {
        } finally {
            sock?.close()
        }
        return out.toList()
    }

    private fun loadArt(client: BridgeHttp): Bitmap? = try {
        val bytes = client.getBytes("/api/v1/media/art")
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.let { src ->
            val scale = 512f / maxOf(src.width, src.height)
            if (scale < 1f) Bitmap.createScaledBitmap(src, (src.width * scale).toInt(), (src.height * scale).toInt(), true) else src
        }
    } catch (_: Exception) {
        null
    }

    private fun writeSystemClipboard(text: String) {
        try {
            val cm = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return
            cm.setPrimaryClip(ClipData.newPlainText("HyprLink", text))
        } catch (_: Exception) {}
    }

    private fun render(state: JSONObject?) {
        val player = state?.optString("player").orEmpty()
        val status = state?.optString("status").orEmpty()
        if (state == null || player.isEmpty() || status == "Stopped") {
            session.isActive = false
            notifications.notify(NOTIFICATION_ID, idleNotification(online = state != null))
            return
        }
        val playing = state.optBoolean("playing")
        val title = state.optString("title").ifEmpty { player }
        val artist = state.optString("artist")
        session.setMetadata(
            MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE, title)
                .putString(MediaMetadata.METADATA_KEY_ARTIST, artist)
                .putString(MediaMetadata.METADATA_KEY_ALBUM, state.optString("album"))
                .putLong(MediaMetadata.METADATA_KEY_DURATION, state.optLong("length_sec") * 1000)
                .apply { artBitmap?.let { putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, it) } }
                .build(),
        )
        session.setPlaybackState(
            PlaybackState.Builder()
                .setActions(
                    PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_PLAY_PAUSE or
                        PlaybackState.ACTION_SKIP_TO_NEXT or PlaybackState.ACTION_SKIP_TO_PREVIOUS,
                )
                .setState(
                    if (playing) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                    state.optLong("position_sec") * 1000,
                    if (playing) 1f else 0f,
                    SystemClock.elapsedRealtime(),
                )
                .build(),
        )
        session.isActive = true

        val builder = Notification.Builder(this, CHANNEL_MEDIA)
            .setSmallIcon(R.drawable.ic_stat_media)
            .setContentTitle(title)
            .setContentText(listOf(artist, "on $hostLabel").filter { it.isNotEmpty() }.joinToString(" · "))
            .setLargeIcon(artBitmap)
            .setContentIntent(openAppIntent())
            .setOngoing(true)
            .setShowWhen(false)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .addAction(action(android.R.drawable.ic_media_previous, "Previous", ACTION_PREV))
            .addAction(
                if (playing) action(android.R.drawable.ic_media_pause, "Pause", ACTION_TOGGLE)
                else action(android.R.drawable.ic_media_play, "Play", ACTION_TOGGLE),
            )
            .addAction(action(android.R.drawable.ic_media_next, "Next", ACTION_NEXT))
            .setStyle(Notification.MediaStyle().setMediaSession(session.sessionToken).setShowActionsInCompactView(0, 1, 2))
        notifications.notify(NOTIFICATION_ID, builder.build())
    }

    private fun idleNotification(online: Boolean = true): Notification =
        Notification.Builder(this, CHANNEL_LINK)
            .setSmallIcon(R.drawable.ic_stat_media)
            .setContentTitle(if (online) "Connected to $hostLabel" else "$hostLabel unreachable")
            .setContentText("Desktop sync active")
            .setContentIntent(openAppIntent())
            .setOngoing(true)
            .setShowWhen(false)
            .build()

    private fun action(icon: Int, label: String, intentAction: String): Notification.Action {
        val pending = PendingIntent.getService(
            this,
            intentAction.hashCode(),
            Intent(this, DesktopMediaService::class.java).setAction(intentAction),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return Notification.Action.Builder(Icon.createWithResource(this, icon), label, pending).build()
    }

    // Opens the app straight on the media player (MainActivity forwards it to Flutter).
    private fun openAppIntent(): PendingIntent = PendingIntent.getActivity(
        this,
        0,
        Intent(this, MainActivity::class.java)
            .setAction(MainActivity.ACTION_OPEN_MEDIA)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private fun sendAction(action: String) {
        val client = http ?: return
        actions.execute {
            try {
                client.postJson("/api/v1/media", JSONObject().put("action", action))
            } catch (_: Exception) {
            }
        }
    }

    private fun sleepQuietly(ms: Long) {
        try {
            Thread.sleep(ms)
        } catch (_: InterruptedException) {
            running = false
        }
    }

    companion object {
        private const val CHANNEL_MEDIA = "desktop_media"
        private const val CHANNEL_LINK = "desktop_link"
        private const val NOTIFICATION_ID = 4711
        private const val ACTION_TOGGLE = "dev.matjeschk.hyprlink.MEDIA_TOGGLE"
        private const val ACTION_NEXT = "dev.matjeschk.hyprlink.MEDIA_NEXT"
        private const val ACTION_PREV = "dev.matjeschk.hyprlink.MEDIA_PREV"
        const val PREFS = "hyprlink_media"
        const val KEY_BASE_URL = "base_url"
        const val KEY_TOKEN = "token"
        const val KEY_PIN = "pin"
        const val KEY_HOST = "host"
        const val KEY_KNOWN_URLS = "known_urls"
        const val KEY_ENABLED = "enabled"
        const val KEY_AUTO_CLIP_SYNC = "auto_clip_sync"
        const val KEY_AUTO_CLIP_MEDIA_SYNC = "auto_clip_media_sync"
        @Volatile var lastBackgroundClip: String = ""
        @Volatile var lastBackgroundMediaId: String = ""

        fun writeSystemClipboardMedia(ctx: Context, filename: String, bytes: ByteArray): Boolean {
            if (bytes.isEmpty()) return false
            return try {
                val safeName = filename
                    .replace('\\', '/')
                    .substringAfterLast('/')
                    .replace(Regex("[\\x00-\\x1F\\x7F/\\\\:*?\"<>|]"), "_")
                    .trim()
                    .trimStart('.')
                    .take(200)
                    .ifBlank { "clipboard.png" }
                val dir = File(ctx.cacheDir, "hyprlink_clip").apply { mkdirs() }
                dir.listFiles()?.sortedByDescending { it.lastModified() }?.drop(10)?.forEach { it.delete() }
                val outFile = File(dir, safeName)
                FileOutputStream(outFile).use {
                    it.write(bytes)
                    it.flush()
                }
                val uri = FileProvider.getUriForFile(ctx, "${ctx.packageName}.fileprovider", outFile)
                val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return false
                cm.setPrimaryClip(ClipData.newUri(ctx.contentResolver, safeName, uri))
                true
            } catch (_: Exception) {
                false
            }
        }

        fun setAutoClipboardEnabled(ctx: Context, enabled: Boolean) {
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putBoolean(KEY_AUTO_CLIP_SYNC, enabled)
                .apply()
        }

        fun isAutoClipboardEnabled(ctx: Context): Boolean =
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getBoolean(KEY_AUTO_CLIP_SYNC, true)

        fun setAutoClipboardMediaEnabled(ctx: Context, enabled: Boolean) {
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putBoolean(KEY_AUTO_CLIP_MEDIA_SYNC, enabled)
                .apply()
        }

        fun isAutoClipboardMediaEnabled(ctx: Context): Boolean =
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getBoolean(KEY_AUTO_CLIP_MEDIA_SYNC, false)

        fun configure(
            ctx: Context,
            baseUrl: String,
            token: String,
            pin: String,
            host: String,
            knownUrls: List<String> = emptyList(),
        ) {
            val merged = (listOf(baseUrl) + knownUrls).map { it.trim() }.filter { it.isNotEmpty() }.distinct().take(12)
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putString(KEY_BASE_URL, baseUrl)
                .putString(KEY_TOKEN, token)
                .putString(KEY_PIN, pin)
                .putString(KEY_HOST, host)
                .putString(KEY_KNOWN_URLS, merged.joinToString("\n"))
                .apply()
        }

        fun setEnabled(ctx: Context, enabled: Boolean) {
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putBoolean(KEY_ENABLED, enabled).apply()
        }

        fun isEnabled(ctx: Context): Boolean =
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEY_ENABLED, true)

        fun start(ctx: Context) {
            ctx.startForegroundService(Intent(ctx, DesktopMediaService::class.java))
        }

        fun stop(ctx: Context, forgetToken: Boolean) {
            if (forgetToken) {
                ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().remove(KEY_TOKEN).apply()
            }
            ctx.stopService(Intent(ctx, DesktopMediaService::class.java))
        }
    }
}

/** Restarts the media mirror after a reboot when the user is still signed in. */
class BootReceiver : android.content.BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        val prefs = context.getSharedPreferences(DesktopMediaService.PREFS, Context.MODE_PRIVATE)
        if (prefs.getBoolean(DesktopMediaService.KEY_ENABLED, true) &&
            !prefs.getString(DesktopMediaService.KEY_TOKEN, null).isNullOrEmpty()
        ) {
            DesktopMediaService.start(context)
        }
    }
}
