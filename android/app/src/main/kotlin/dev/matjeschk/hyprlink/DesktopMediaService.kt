package dev.matjeschk.hyprlink

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.drawable.Icon
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import org.json.JSONObject
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.URLEncoder
import java.util.concurrent.Executors

/**
 * Mirrors the desktop's MPRIS player as an Android media notification (KDE-Connect style).
 * Long-polls GET /api/v1/media/wait and forwards play/pause/next/previous back to the desktop.
 *
 * Android does not let an app start this service from the background, so it stays alive but sleeps
 * on networks where it may not run ([LinkPolicy]). A new network, the screen or the app wake it up.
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
    @Volatile private var worker: Thread? = null
    @Volatile private var link = Link.ONLINE
    private var shownIdle: Link? = null
    private var hostLabel = ""
    private var lastArtSig = ""
    private var artBitmap: Bitmap? = null
    private var shown: JSONObject? = null // main thread only

    private val alarm = Object()
    private var woken = false
    private var lastNet: LinkPolicy.Net? = null

    private val networkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
            // Also called for every change of signal strength: only another kind of network counts.
            val net = LinkPolicy.describe(network, caps)
            if (net == lastNet) return
            lastNet = net
            wake()
        }

        override fun onLost(network: Network) {
            lastNet = null
        }
    }

    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (link != Link.ONLINE) wake()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        notifications = getSystemService(NotificationManager::class.java)
        createChannels()
        session = MediaSession(this, "HyprLinkDesktop").apply {
            setCallback(
                object : MediaSession.Callback() {
                    override fun onPlay() = sendAction("play")
                    override fun onPause() = sendAction("pause")
                    override fun onSkipToNext() = sendAction("next")
                    override fun onSkipToPrevious() = sendAction("prev")
                    override fun onSeekTo(pos: Long) = seek(pos)
                },
                main,
            )
        }
        getSystemService(ConnectivityManager::class.java).registerDefaultNetworkCallback(networkCallback, main)
        registerReceiver(screenReceiver, IntentFilter(Intent.ACTION_SCREEN_ON))
    }

    /** Creating a channel again only updates its name, for example in another language. */
    private fun createChannels() {
        notifications.createNotificationChannel(
            NotificationChannel(CHANNEL_MEDIA, getString(R.string.channel_media), NotificationManager.IMPORTANCE_LOW).apply {
                description = getString(R.string.channel_media_text)
                setShowBadge(false)
            },
        )
        notifications.createNotificationChannel(
            NotificationChannel(CHANNEL_LINK, getString(R.string.channel_link), NotificationManager.IMPORTANCE_MIN).apply {
                description = getString(R.string.channel_link_text)
                setShowBadge(false)
            },
        )
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        createChannels()
        if (shownIdle != null) {
            shownIdle = null
            renderIdle()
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
        val (token, pin) = readLogin(this)
        val savedKnown = prefs.getString(KEY_KNOWN_URLS, "").orEmpty()
            .split("\n").map { it.trim() }.filter { it.isNotEmpty() }
        hostLabel = prefs.getString(KEY_HOST, "").orEmpty().ifEmpty { getString(R.string.your_pc) }
        if (base.isEmpty() || token.isEmpty() || pin.isEmpty() || !prefs.getBoolean(KEY_ENABLED, true)) {
            stopSelf()
            return START_NOT_STICKY
        }
        val endpointChanged = base != currentBaseUrl || token != currentToken || pin != currentPin
        currentBaseUrl = base
        currentToken = token
        currentPin = pin
        knownUrls = (listOf(base) + savedKnown).distinct()
        http = newClient()
        val idle = idleNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION_ID, idle, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        } else {
            startForeground(NOTIFICATION_ID, idle)
        }
        shownIdle = link
        if (endpointChanged || worker?.isAlive != true) {
            running = true
            val next = Thread(::pollLoop, "hyprlink-media").apply { isDaemon = true }
            worker = next // Before start(): a loop ends as soon as it is not the current worker.
            next.start()
        }
        wake()
        return START_STICKY
    }

    override fun onDestroy() {
        running = false
        reportsPushes = false
        asleep = false
        worker?.interrupt()
        runCatching { getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(networkCallback) }
        runCatching { unregisterReceiver(screenReceiver) }
        actions.shutdownNow()
        session.isActive = false
        session.release()
        super.onDestroy()
    }

    private fun batteryQuerySuffix(): String {
        val sb = StringBuilder()
        try {
            val bm = getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
            val level = bm?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY) ?: -1
            if (level in 0..100) {
                sb.append("&battery=").append(level)
            }
            if (bm != null) {
                sb.append("&charging=").append(if (bm.isCharging) "1" else "0")
            }
            val model = Build.MODEL.orEmpty().trim()
            if (model.isNotEmpty()) {
                sb.append("&model=").append(URLEncoder.encode(model, "UTF-8"))
            }
            val version = AppVersion.name(this)
            if (version.isNotEmpty()) sb.append("&app_version=").append(version)
        } catch (_: Exception) {}
        return sb.toString()
    }

    private fun isCurrent(): Boolean = running && Thread.currentThread() === worker

    /** Something changed that makes a new try worthwhile. */
    private fun wake() {
        synchronized(alarm) {
            woken = true
            alarm.notifyAll()
        }
    }

    /** Sleeps for [ms] or until [wake]; true when woken. Holds no wake lock, so the phone can sleep too. */
    private fun pause(ms: Long): Boolean {
        val end = SystemClock.elapsedRealtime() + ms
        synchronized(alarm) {
            while (!woken && isCurrent()) {
                val left = end - SystemClock.elapsedRealtime()
                if (left <= 0) return false
                alarm.wait(left)
            }
            if (isCurrent()) woken = false
            return true
        }
    }

    private fun pollLoop() {
        try {
            poll()
        } catch (_: InterruptedException) {
            // The service ends.
        }
    }

    private fun poll() {
        var since = ""
        var clipSeq = -1
        var pushSeen = NO_PUSH
        var failures = 0
        // One client for as long as nothing changes, so the TLS connection can be used again.
        var client = newClient()
        while (isCurrent()) {
            if (!LinkPolicy.mayTry(this)) {
                showOffline(Link.AWAY)
                since = ""
                failures = 0
                pause(AWAY_RECHECK_MS)
                continue
            }
            try {
                if (!client.fits(currentBaseUrl, currentToken, currentPin)) client = newClient()
                http = client
                val encSince = URLEncoder.encode(since, "UTF-8")
                val waitSeconds = waitSeconds(reportsPushes, getSystemService(PowerManager::class.java)?.isInteractive != false)
                val state = client.getJson(
                    "/api/v1/media/wait?since=$encSince&clip_seq=$clipSeq&push=$pushSeen&timeout=$waitSeconds${batteryQuerySuffix()}",
                    readTimeoutMs = (waitSeconds + 15) * 1000,
                )
                if (!isCurrent()) return
                since = state.optString("sig")
                failures = 0
                reportsPushes = state.has("push") // PCs before 3.4.0 do not say
                val push = state.optString("push").ifEmpty { NO_PUSH }
                if (push != NO_PUSH && push != pushSeen) main.post { onPush?.invoke() }
                pushSeen = push
                // This works without the app, which is what somebody who looks for the phone needs.
                if (state.optBoolean("ring")) main.post { runCatching { PhoneRinger.start(this) } }
                val cb = state.optJSONObject("clipboard")
                if (cb != null) {
                    val seq = cb.optInt("seq", 0)
                    val kind = cb.optString("kind", "text")
                    val text = cb.optString("text", "")
                    val mediaId = cb.optString("media_id", "")
                    val filename = cb.optString("filename", "clipboard.bin")
                    val source = cb.optString("source", "desktop")
                    if (clipSeq < 0 || seq < clipSeq) { // first contact, or the PC counts from the beginning again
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
                                    val encMediaId = URLEncoder.encode(mediaId, "UTF-8")
                                    val bytes = client.getBytes("/api/v1/clipboard/media?id=$encMediaId", readTimeoutMs = 20000)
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
                link = Link.ONLINE
                asleep = false
                main.post { render(state) }
            } catch (e: BridgeHttp.HttpError) {
                if (!isCurrent()) return
                val action = pollErrorAction(e)
                when (action) {
                    PollErrorAction.RENEW_SESSION -> {
                        val renewed = DeviceReauth.renew(this, currentBaseUrl, currentPin, currentToken)
                        if (!isCurrent()) return
                        when (renewed.outcome) {
                            DeviceReauth.Outcome.RENEWED -> {
                                currentToken = renewed.token
                                failures = 0
                                continue
                            }
                            DeviceReauth.Outcome.TRANSIENT -> Unit // back off below and retry
                            DeviceReauth.Outcome.REJECTED -> {
                                // The desktop no longer knows this device: wipe the stored credential.
                                forgetRejected(this, currentPin)
                                main.post { stopSelf() }
                                return
                            }
                            DeviceReauth.Outcome.SIGNED_OUT -> {
                                main.post { stopSelf() }
                                return
                            }
                        }
                    }
                    PollErrorAction.FORGET_VAULT_AND_WAIT, PollErrorAction.WAIT -> {
                        // Only a locked Vault invalidates the in-memory Vault token; a module that is
                        // disabled on desktop (feature_disabled) must not log the user out of the Vault.
                        if (action == PollErrorAction.FORGET_VAULT_AND_WAIT) activeVaultToken = ""
                        showOffline(Link.SILENT)
                        pause(15000L)
                        continue
                    }
                    PollErrorAction.BACKOFF -> Unit
                }
                failures = if (pause(LinkPolicy.retryDelayMs(failures))) 0 else failures + 1
            } catch (e: InterruptedException) {
                throw e
            } catch (_: Exception) {
                if (!isCurrent()) return
                if (!LinkPolicy.mayTry(this)) continue // The network is gone: sleep right away.
                // Before showing offline, try roaming to another known URL or UDP-discovered IP of the same pinned desktop
                if (tryRoamToReachableEndpoint()) {
                    since = ""
                    failures = 0
                    continue
                }
                showOffline(Link.SILENT)
                since = "" // Ask for the whole state again, the answer then comes at once.
                failures = if (pause(LinkPolicy.retryDelayMs(failures))) 0 else failures + 1
            }
        }
    }

    private fun newClient() = BridgeHttp(currentBaseUrl, currentToken, currentPin, vaultTokenProvider = { activeVaultToken })

    private fun tryRoamToReachableEndpoint(): Boolean {
        val candidates = LinkedHashSet<String>()
        knownUrls.forEach { if (it != currentBaseUrl) candidates.add(it) }
        udpDiscoverCandidates().forEach { candidates.add(it) }
        for (url in candidates) {
            if (!isCurrent()) return false
            try {
                // Probe /api/v1/health without transmitting the Bearer token before verifying pin & service
                val probeClient = BridgeHttp(url, "", currentPin)
                val health = probeClient.getJson("/api/v1/health", readTimeoutMs = 2500, maxBytes = 16 * 1024)
                if (health.optString("service") == "quickshell-ai-mobile-bridge") {
                    if (!isCurrent()) return false
                    currentBaseUrl = url
                    http = newClient()
                    knownUrls = (listOf(url) + knownUrls).distinct().take(12)
                    synchronized(DeviceReauth.storeLock) {
                        if (readLogin(this).pin != currentPin) return false // the app uses another PC now
                        getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                            .putString(KEY_BASE_URL, url)
                            .putString(KEY_KNOWN_URLS, knownUrls.joinToString("\n"))
                            .apply()
                    }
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
            while (System.currentTimeMillis() < deadline && running && out.size < 16) {
                val pkt = DatagramPacket(buf, buf.size)
                try {
                    sock.receive(pkt)
                    val reply = String(pkt.data, 0, pkt.length, Charsets.UTF_8)
                    for (url in parseDiscoveryReply(reply, pkt.address?.hostAddress)) {
                        if (out.size >= 16) break
                        out.add(url)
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

    private fun showOffline(reason: Link) {
        link = reason
        asleep = true
        main.post { renderIdle() }
    }

    /** Only posts a changed text, so a notification the user swiped away stays away. */
    private fun renderIdle() {
        if (!running) return
        session.isActive = false
        if (shownIdle == link) return
        shownIdle = link
        notifications.notify(NOTIFICATION_ID, idleNotification())
    }

    private fun render(state: JSONObject) {
        if (!running) return
        shown = state
        val player = state.optString("player")
        if (player.isEmpty() || state.optString("status") == "Stopped") {
            renderIdle()
            return
        }
        shownIdle = null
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
                        PlaybackState.ACTION_SKIP_TO_NEXT or PlaybackState.ACTION_SKIP_TO_PREVIOUS or
                        // Without a length (live streams) there is no bar to move
                        if (state.optLong("length_sec") > 0) PlaybackState.ACTION_SEEK_TO else 0L,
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
            .setContentText(listOf(artist, getString(R.string.playing_on, hostLabel)).filter { it.isNotEmpty() }.joinToString(", "))
            .setLargeIcon(artBitmap)
            .setContentIntent(openAppIntent())
            .setOngoing(true)
            .setShowWhen(false)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .addAction(action(android.R.drawable.ic_media_previous, getString(R.string.previous), ACTION_PREV))
            .addAction(
                if (playing) action(android.R.drawable.ic_media_pause, getString(R.string.pause), ACTION_TOGGLE)
                else action(android.R.drawable.ic_media_play, getString(R.string.play), ACTION_TOGGLE),
            )
            .addAction(action(android.R.drawable.ic_media_next, getString(R.string.next), ACTION_NEXT))
            .setStyle(Notification.MediaStyle().setMediaSession(session.sessionToken).setShowActionsInCompactView(0, 1, 2))
        notifications.notify(NOTIFICATION_ID, builder.build())
    }

    private fun idleNotification(): Notification =
        Notification.Builder(this, CHANNEL_LINK)
            .setSmallIcon(R.drawable.ic_stat_media)
            .setContentTitle(
                when (link) {
                    Link.ONLINE -> getString(R.string.link_online, hostLabel)
                    Link.SILENT -> getString(R.string.link_silent, hostLabel)
                    Link.AWAY -> getString(R.string.link_away, hostLabel)
                },
            )
            .setContentText(
                when (link) {
                    Link.ONLINE -> getString(R.string.link_online_text)
                    Link.SILENT -> getString(R.string.link_silent_text)
                    Link.AWAY -> getString(if (LinkPolicy.isAlways(this)) R.string.link_away_always_text else R.string.link_away_text)
                },
            )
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

    private fun sendAction(action: String) = control(JSONObject().put("action", action))

    /** Shown at once. PCs up to 3.3 do not report a new position, newer ones correct it if the player refused. */
    private fun seek(ms: Long) {
        shown?.let { render(it.put("position_sec", ms / 1000)) }
        control(JSONObject().put("position", ms / 1000.0))
    }

    private fun control(body: JSONObject) {
        val client = http ?: return
        actions.execute {
            try {
                client.postJson("/api/v1/media", body)
            } catch (_: Exception) {
            }
        }
    }

    /** What the quiet notification says: connected, no answer, or asleep on this network. */
    private enum class Link { ONLINE, SILENT, AWAY }

    companion object {
        /** Safety net while asleep; it only looks at the network and sends nothing. */
        private const val AWAY_RECHECK_MS = 15 * 60_000L
        private const val CHANNEL_MEDIA = "desktop_media"
        private const val CHANNEL_LINK = "desktop_link"
        private const val NOTIFICATION_ID = 4711
        private const val ACTION_TOGGLE = "dev.matjeschk.hyprlink.MEDIA_TOGGLE"
        private const val ACTION_NEXT = "dev.matjeschk.hyprlink.MEDIA_NEXT"
        private const val ACTION_PREV = "dev.matjeschk.hyprlink.MEDIA_PREV"
        private const val NO_PUSH = "-"
        const val PREFS = "hyprlink_media"
        const val KEY_BASE_URL = "base_url"
        const val KEY_TOKEN = "token"
        const val KEY_PIN = "pin"
        const val KEY_HOST = "host"
        const val KEY_SLOT = "slot"
        const val KEY_KNOWN_URLS = "known_urls"
        const val KEY_ENABLED = "enabled"
        const val KEY_AUTO_CLIP_SYNC = "auto_clip_sync"
        const val KEY_AUTO_CLIP_MEDIA_SYNC = "auto_clip_media_sync"
        @Volatile var lastBackgroundClip: String = ""
        @Volatile var lastBackgroundMediaId: String = ""
        // Strictly in-memory Vault token (never persisted to disk/SharedPreferences).
        @Volatile var activeVaultToken: String = ""

        /** The PC tells this service when a file, a reply or a ring waits for the phone. */
        @Volatile private var reportsPushes = false

        /** The service found no PC and tries again by its own rules. */
        @Volatile private var asleep = false

        /** Set while the app is there to fetch what the PC has for it. Called on the main thread. */
        var onPush: (() -> Unit)? = null

        /** In the background the app only has to ask the PC itself if this service does not do it. */
        fun appHasToAsk(ctx: Context): Boolean = !reportsPushes && !asleep && LinkPolicy.mayTry(ctx)

        /**
         * With the screen off, one long request instead of four short ones: every answer wakes the
         * phone up. A PC that does not report pushes ends every request after 30 s anyway.
         */
        internal fun waitSeconds(reportsPushes: Boolean, screenOn: Boolean): Int = if (reportsPushes && !screenOn) 110 else 25

        internal enum class PollErrorAction { RENEW_SESSION, FORGET_VAULT_AND_WAIT, WAIT, BACKOFF }

        /**
         * 401 = session gone (expired, "sign out everywhere" or device revoked): renew it with the
         * Device Key; only a rejected renewal wipes credentials. 403 splits into locked Vault vs.
         * disabled module.
         */
        internal fun pollErrorAction(e: BridgeHttp.HttpError): PollErrorAction = when {
            e.code == 401 -> PollErrorAction.RENEW_SESSION
            e.code == 403 && e.requiresVault -> PollErrorAction.FORGET_VAULT_AND_WAIT
            e.code == 403 -> PollErrorAction.WAIT
            else -> PollErrorAction.BACKOFF
        }

        /**
         * Turns one UDP discovery reply into candidate base URLs. Only HyprLink replies are used,
         * and only private/LAN addresses (sender + up to 8 advertised IPs) are accepted, so a
         * spoofed reply cannot steer the phone to a public host. The TLS pin is still checked
         * before any token is sent.
         */
        internal fun parseDiscoveryReply(reply: String, senderIp: String?): List<String> {
            val obj = try {
                JSONObject(reply)
            } catch (_: Exception) {
                return emptyList()
            }
            if (obj.optString("service") != "quickshell-ai-mobile-bridge") return emptyList()
            val port = obj.optInt("port", 8765)
            if (port !in 1..65535) return emptyList()
            val out = LinkedHashSet<String>()
            senderIp?.trim()?.substringBefore('%')?.let { if (isAllowedLanIp(it)) out.add(formatHostUrl(it, port)) }
            val ips = obj.optJSONArray("ips")
            if (ips != null) {
                for (i in 0 until minOf(ips.length(), 8)) {
                    val clean = ips.optString(i).trim().substringBefore('%')
                    if (clean.isNotEmpty() && isAllowedLanIp(clean)) out.add(formatHostUrl(clean, port))
                }
            }
            return out.toList()
        }

        fun setVaultToken(token: String) {
            activeVaultToken = token.trim()
        }

        fun writeSystemClipboardMedia(ctx: Context, filename: String, bytes: ByteArray): Boolean =
            ClipboardBridge.writeMedia(ctx, filename, bytes)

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

        private const val SECURE_KEY_TOKEN = "media_service_token"
        private const val SECURE_KEY_PIN = "media_service_pin"

        private val IPV4_REGEX = Regex("^(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})$")

        /** Allows only local/private LAN IP literals (RFC1918, CGNAT, link-local, IPv6 ULA/link-local). */
        fun isAllowedLanIp(raw: String): Boolean {
            val ip = raw.trim().substringBefore('%')
            if (ip.isEmpty() || ip.length > 64) return false
            val m = IPV4_REGEX.matchEntire(ip)
            if (m != null) {
                val a = m.groupValues[1].toIntOrNull() ?: return false
                val b = m.groupValues[2].toIntOrNull() ?: return false
                val c = m.groupValues[3].toIntOrNull() ?: return false
                val d = m.groupValues[4].toIntOrNull() ?: return false
                if (a !in 0..255 || b !in 0..255 || c !in 0..255 || d !in 0..255) return false
                return a == 10 ||
                    (a == 172 && b in 16..31) ||
                    (a == 192 && b == 168) ||
                    (a == 100 && b in 64..127) ||
                    (a == 169 && b == 254)
            }
            if (ip.contains(':')) {
                val lower = ip.lowercase()
                if (!lower.all { it in '0'..'9' || it in 'a'..'f' || it == ':' }) return false
                val first = lower.substringBefore(':')
                if (first.length in 1..4) {
                    val v = first.toIntOrNull(16) ?: return false
                    // IPv6 ULA fc00::/7 or Link-Local fe80::/10
                    return (v and 0xFE00) == 0xFC00 || (v and 0xFFC0) == 0xFE80
                }
            }
            return false
        }

        internal fun formatHostUrl(ip: String, port: Int): String {
            val clean = ip.trim().substringBefore('%')
            return if (clean.contains(':')) "https://[$clean]:$port" else "https://$clean:$port"
        }

        /** The login for the PC the app uses right now. The parts belong together, see [DeviceReauth.storeLock]. */
        data class Login(val token: String, val pin: String, val slot: String)

        fun readLogin(ctx: Context): Login = synchronized(DeviceReauth.storeLock) {
            Login(readToken(ctx), readPin(ctx), ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY_SLOT, "").orEmpty())
        }

        private fun readToken(ctx: Context): String {
            val encrypted = SecureStore.get(ctx, SECURE_KEY_TOKEN).orEmpty()
            if (encrypted.isNotEmpty()) {
                val prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                if (prefs.contains(KEY_TOKEN)) prefs.edit().remove(KEY_TOKEN).apply()
                return encrypted
            }
            val prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val legacy = prefs.getString(KEY_TOKEN, "").orEmpty()
            if (legacy.isNotEmpty()) {
                SecureStore.set(ctx, SECURE_KEY_TOKEN, legacy)
                prefs.edit().remove(KEY_TOKEN).apply()
                return legacy
            }
            return ""
        }

        private fun readPin(ctx: Context): String {
            val encrypted = SecureStore.get(ctx, SECURE_KEY_PIN).orEmpty()
            if (encrypted.isNotEmpty()) {
                val prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                if (prefs.contains(KEY_PIN)) prefs.edit().remove(KEY_PIN).apply()
                return encrypted
            }
            val prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val legacy = prefs.getString(KEY_PIN, "").orEmpty()
            if (legacy.isNotEmpty()) {
                SecureStore.set(ctx, SECURE_KEY_PIN, legacy)
                prefs.edit().remove(KEY_PIN).apply()
                return legacy
            }
            return ""
        }

        fun hasToken(ctx: Context): Boolean = readToken(ctx).isNotEmpty()

        fun clearToken(ctx: Context) {
            activeVaultToken = ""
            PhoneNotificationListener.clearSensitiveState()
            FileStorageHelper.clearPrivateCaches(ctx)
            synchronized(DeviceReauth.storeLock) {
                SecureStore.set(ctx, SECURE_KEY_TOKEN, null)
                SecureStore.set(ctx, SECURE_KEY_PIN, null)
            }
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .remove(KEY_TOKEN)
                .remove(KEY_PIN)
                .apply()
        }

        /** The PC with this [pin] does not know the phone any more. The app may already use another one. */
        fun forgetRejected(ctx: Context, pin: String) = synchronized(DeviceReauth.storeLock) {
            if (readLogin(ctx).pin == pin) clearToken(ctx)
        }

        /** Stores a session token renewed in the background (AES-GCM SecureStore only). */
        internal fun storeToken(ctx: Context, token: String) {
            synchronized(DeviceReauth.storeLock) {
                SecureStore.set(ctx, SECURE_KEY_TOKEN, token.ifEmpty { null })
            }
        }

        fun configure(
            ctx: Context,
            baseUrl: String,
            token: String,
            pin: String,
            host: String,
            knownUrls: List<String> = emptyList(),
            slot: String = "",
        ) {
            val merged = (listOf(baseUrl) + knownUrls).map { it.trim() }.filter { it.isNotEmpty() }.distinct().take(12)
            // Store Bearer token and TLS pin ONLY in AES-256-GCM Keystore-backed SecureStore
            synchronized(DeviceReauth.storeLock) {
                SecureStore.set(ctx, SECURE_KEY_TOKEN, token.ifEmpty { null })
                SecureStore.set(ctx, SECURE_KEY_PIN, pin.ifEmpty { null })
                ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                    .remove(KEY_TOKEN)
                    .remove(KEY_PIN)
                    .putString(KEY_BASE_URL, baseUrl)
                    .putString(KEY_HOST, host)
                    .putString(KEY_KNOWN_URLS, merged.joinToString("\n"))
                    .putString(KEY_SLOT, slot)
                    .apply()
            }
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
                clearToken(ctx)
            }
            ctx.stopService(Intent(ctx, DesktopMediaService::class.java))
        }
    }
}

/** Restarts the media mirror after a reboot or an update when the user is still signed in. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED && intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        val prefs = context.getSharedPreferences(DesktopMediaService.PREFS, Context.MODE_PRIVATE)
        if (prefs.getBoolean(DesktopMediaService.KEY_ENABLED, true) &&
            DesktopMediaService.hasToken(context)
        ) {
            // Android 12–15 may restrict connectedDevice FGS launch from BOOT_COMPLETED;
            // catch cleanly so reboot never triggers a crash dialog.
            runCatching { DesktopMediaService.start(context) }
        }
    }
}
