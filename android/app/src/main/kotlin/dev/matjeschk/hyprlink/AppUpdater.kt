package dev.matjeschk.hyprlink

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.Executors

/** One signed release on GitHub, as far as the updater needs it. */
internal data class Release(val version: String, val notes: String, val url: String, val size: Long, val sha256: String)

/** What the updater accepts from GitHub, and who has to switch it on first. Free of Android calls. */
internal object ReleaseRules {
    const val REPO = "huhncares-cmd/hyprlink"

    /** Certificate of the official APKs, on GitHub and on F-Droid (AllowedAPKSigningKeys). */
    const val SIGNER = "9f87dbfd16cfc05de8204945d3ef457d1c3ebfc61b54b634a5f8788be3d55e22"

    private const val MAX_APK_BYTES = 300L * 1024 * 1024
    private val TAG = Regex("^v(\\d{1,4}\\.\\d{1,4}\\.\\d{1,4})$")
    private val SHA256 = Regex("^sha256:([0-9a-f]{64})$")
    private const val GERMAN = "### Deutsch\n"

    /** Android's own installers: the user opened an APK by hand. */
    private val BY_HAND = setOf(
        "com.android.packageinstaller",
        "com.google.android.packageinstaller",
        "com.samsung.android.packageinstaller",
        "com.miui.packageinstaller",
        "com.android.shell",
    )

    /**
     * Only a stable release with exactly the APK the release workflow uploads, from this repository
     * and with a checksum. Anything else is null.
     */
    fun parse(json: JSONObject, language: String = "en"): Release? {
        if (json.optBoolean("draft") || json.optBoolean("prerelease")) return null
        val tag = json.optString("tag_name")
        val version = TAG.matchEntire(tag)?.groupValues?.get(1) ?: return null
        val name = "hyprlink-$tag.apk"
        val assets = json.optJSONArray("assets") ?: return null
        val apk = (0 until assets.length()).mapNotNull { assets.optJSONObject(it) }
            .firstOrNull { it.optString("name") == name } ?: return null
        val url = "https://github.com/$REPO/releases/download/$tag/$name"
        val size = apk.optLong("size")
        val sha256 = SHA256.matchEntire(apk.optString("digest"))?.groupValues?.get(1) ?: return null
        if (apk.optString("browser_download_url") != url || size !in 1..MAX_APK_BYTES) return null
        return Release(version, notes(json.optString("body"), language), url, size, sha256)
    }

    /**
     * The changelog without the title and the checksums the release workflow puts around it. The
     * German one stands behind the checksums, where apps before 3.2.0 do not look.
     */
    fun notes(body: String, language: String = "en"): String = body.replace("\r", "")
        .let { if (language == "de" && GERMAN in it) it.substringAfter(GERMAN) else it.substringBefore("### Verification") }
        .lines()
        .filterNot { it.startsWith("## ") }
        .joinToString("\n")
        .trim()

    fun isNewer(candidate: String, installed: String): Boolean {
        val a = candidate.split('.').map { it.toIntOrNull() ?: return false }
        val b = installed.split('.').map { it.toIntOrNull() ?: return false }
        if (a.size != 3 || b.size != 3) return false
        for (i in 0..2) if (a[i] != b[i]) return a[i] > b[i]
        return false
    }

    /** Once a day; a clock that was set back does not block the check. */
    fun isDue(nowMs: Long, lastMs: Long): Boolean = nowMs - lastMs >= 24 * 60 * 60_000L || lastMs > nowMs

    /** An unknown installer counts as a store: then the updater stays off until the user wants it. */
    fun isStore(installer: String?, source: Int, self: String): Boolean = when {
        source == PackageInstaller.PACKAGE_SOURCE_STORE -> true
        source == PackageInstaller.PACKAGE_SOURCE_LOCAL_FILE -> false
        source == PackageInstaller.PACKAGE_SOURCE_DOWNLOADED_FILE -> false
        installer.isNullOrEmpty() || installer == self -> false
        else -> installer !in BY_HAND
    }

    /** Copies exactly [size] bytes and returns their SHA-256. */
    fun copy(input: InputStream, out: OutputStream, size: Long, onPercent: (Int) -> Unit, cancelled: () -> Boolean): String? {
        val sha = MessageDigest.getInstance("SHA-256")
        val buf = ByteArray(64 * 1024)
        var total = 0L
        var percent = -1
        while (true) {
            if (cancelled()) return null
            val n = input.read(buf)
            if (n < 0) break
            total += n
            if (total > size) throw IOException("more data than announced")
            sha.update(buf, 0, n)
            out.write(buf, 0, n)
            val now = (total * 100 / size).toInt()
            if (now != percent) {
                percent = now
                onPercent(now)
            }
        }
        if (total != size) throw IOException("the connection broke off")
        return sha.digest().joinToString("") { "%02x".format(it) }
    }
}

/**
 * Updates the app from its GitHub releases, only when the user asks for it.
 *
 * F-Droid allows this as an opt-in that says it skips F-Droid's checks. So for an app from a store the
 * user has to switch it on first, and looking for updates by itself (once a day, when the app opens)
 * is off everywhere until the user wants it. The APK goes straight into an install session: its
 * checksum has to match, then Android checks that it has the same signature as the installed app and
 * asks the user.
 */
class AppUpdater(private val activity: Activity, private val channel: MethodChannel) : MethodChannel.MethodCallHandler {
    private val io = Executors.newSingleThreadExecutor { r -> Thread(r, "HyprLink-Update").apply { isDaemon = true } }
    private val prefs = activity.getSharedPreferences("hyprlink_update", Context.MODE_PRIVATE)
    private val installer get() = activity.packageManager.packageInstaller

    @Volatile private var release: Release? = null
    @Volatile private var cancelled = false
    @Volatile private var closed = false
    @Volatile private var sessionId = -1
    private var busy = false
    private var resumed = false

    /** Android's "Install this update?" page; kept so it can be shown again after a trip to Home. */
    private var question: Intent? = null
    private var questionWaits = false
    private var permissionWaits = false

    init {
        current = this
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> result.success(status())
            "setEnabled" -> {
                prefs.edit().putBoolean(KEY_ENABLED, call.argument<Boolean>("enabled") == true).apply()
                result.success(status())
            }
            "setAuto" -> {
                prefs.edit().putBoolean(KEY_AUTO, call.argument<Boolean>("enabled") == true).apply()
                result.success(status())
            }
            "check", "autoCheck" -> io.execute {
                val byItself = call.method == "autoCheck"
                // Nobody asked for this one, so it stays silent when it is not due or fails.
                val answer = if (byItself) Result.success(if (autoCheckIsDue()) runCatching { check() }.getOrNull() else null) else runCatching { check() }
                activity.runOnUiThread {
                    if (closed) return@runOnUiThread
                    answer.onSuccess(result::success).onFailure { result.error("UPDATE", message(it), null) }
                }
            }
            "install" -> {
                result.success(null)
                install()
            }
            "cancel" -> {
                cancelled = true
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun status(): Map<String, Any> {
        val source = runCatching { activity.packageManager.getInstallSourceInfo(activity.packageName) }.getOrNull()
        val name = source?.installingPackageName
        val kind = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) source?.packageSource ?: 0 else 0
        val store = ReleaseRules.isStore(name, kind, activity.packageName)
        return mapOf(
            "official" to isOfficialBuild(),
            "store" to if (store) labelOf(name) else "",
            "enabled" to prefs.getBoolean(KEY_ENABLED, !store),
            "auto" to prefs.getBoolean(KEY_AUTO, false),
        )
    }

    private fun autoCheckIsDue(): Boolean {
        val now = status()
        return now["official"] == true && now["enabled"] == true && now["auto"] == true &&
            ReleaseRules.isDue(System.currentTimeMillis(), prefs.getLong(KEY_CHECKED_AT, 0))
    }

    private fun labelOf(packageName: String?): String = try {
        val pm = activity.packageManager
        pm.getApplicationLabel(pm.getApplicationInfo(packageName.orEmpty(), 0)).toString()
    } catch (_: PackageManager.NameNotFoundException) {
        activity.getString(R.string.app_store)
    }

    /** Android refuses an update with another signature, so a self-built app cannot use the releases. */
    private fun isOfficialBuild(): Boolean = runCatching {
        val info = activity.packageManager.getPackageInfo(activity.packageName, PackageManager.GET_SIGNING_CERTIFICATES)
        info.signingInfo?.apkContentsSigners.orEmpty().any { signer ->
            MessageDigest.getInstance("SHA-256").digest(signer.toByteArray()).joinToString("") { "%02x".format(it) } == ReleaseRules.SIGNER
        }
    }.getOrDefault(false)

    private fun check(): Map<String, Any> {
        val body = open("https://api.github.com/repos/${ReleaseRules.REPO}/releases/latest", "application/vnd.github+json") { conn ->
            FileStorageHelper.readBounded(conn.inputStream, 1024 * 1024) ?: throw UpdateException(R.string.update_bad_answer)
        }
        val found = runCatching { ReleaseRules.parse(JSONObject(String(body, Charsets.UTF_8)), activity.getString(R.string.language)) }.getOrNull()
            ?: throw UpdateException(R.string.update_no_apk)
        release = found
        prefs.edit().putLong(KEY_CHECKED_AT, System.currentTimeMillis()).apply()
        return mapOf(
            "version" to found.version,
            "notes" to found.notes,
            "size" to found.size,
            "newer" to ReleaseRules.isNewer(found.version, AppVersion.name(activity)),
        )
    }

    private fun install() {
        if (question != null && installer.getSessionInfo(sessionId) != null) {
            ask()
            return
        }
        val wanted = release ?: return emit("error", "message" to activity.getString(R.string.update_check_first))
        if (busy) return
        // Asked before the download, so a finished one is not lost if the user says no.
        if (!activity.packageManager.canRequestPackageInstalls() && openPermissionPage()) {
            permissionWaits = true
            return
        }
        busy = true
        question = null
        cancelled = false
        io.execute {
            val failure = runCatching { download(wanted) }.exceptionOrNull()
            activity.runOnUiThread {
                busy = false
                if (failure != null) emit("error", "message" to message(failure)) else if (cancelled) emit("cancelled")
            }
        }
    }

    /** Android's "Allow from this source" for this app. */
    private fun openPermissionPage(): Boolean = runCatching {
        activity.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}")))
    }.isSuccess

    private fun download(wanted: Release) {
        installer.mySessions.forEach { old -> runCatching { installer.abandonSession(old.sessionId) } }
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setAppPackageName(activity.packageName)
            setSize(wanted.size)
            setInstallReason(PackageManager.INSTALL_REASON_USER)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) setPackageSource(PackageInstaller.PACKAGE_SOURCE_DOWNLOADED_FILE)
        }
        val id = try {
            installer.createSession(params)
        } catch (_: IOException) {
            throw UpdateException(R.string.update_no_space)
        }
        sessionId = id
        try {
            installer.openSession(id).use { session ->
                val sha256 = session.openWrite("hyprlink.apk", 0, wanted.size).use { out ->
                    open(wanted.url, "application/octet-stream") { conn ->
                        ReleaseRules.copy(conn.inputStream, out, wanted.size, { emitLater("download", "percent" to it) }, { cancelled || closed })
                    }.also { session.fsync(out) }
                }
                if (sha256 == null || cancelled) {
                    session.abandon()
                    return
                }
                if (sha256 != wanted.sha256) throw UpdateException(R.string.update_damaged)
                session.commit(resultSender(id))
            }
        } catch (e: Exception) {
            runCatching { installer.abandonSession(id) }
            throw e
        }
    }

    private fun resultSender(id: Int) = PendingIntent.getBroadcast(
        activity,
        id,
        Intent(activity, UpdateResultReceiver::class.java),
        // Android adds the result to this intent, so it has to stay mutable.
        PendingIntent.FLAG_UPDATE_CURRENT or if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0,
    ).intentSender

    private fun <T> open(url: String, accept: String, read: (HttpURLConnection) -> T): T {
        val conn = URL(url).openConnection() as HttpURLConnection
        try {
            conn.connectTimeout = 15_000
            conn.readTimeout = 30_000
            conn.setRequestProperty("Accept", accept)
            conn.setRequestProperty("User-Agent", "HyprLink") // The default one names phone model and Android build.
            when (val code = conn.responseCode) {
                200 -> return read(conn)
                403, 429 -> throw UpdateException(R.string.update_busy)
                404 -> throw UpdateException(R.string.update_no_release)
                else -> throw UpdateException(R.string.update_http, code)
            }
        } finally {
            conn.disconnect()
        }
    }

    private fun message(e: Throwable): String = when (e) {
        is UpdateException -> activity.getString(e.text, *e.values)
        is IOException -> activity.getString(R.string.update_offline)
        else -> activity.getString(R.string.update_failed, e.message ?: e.javaClass.simpleName)
    }

    private fun onResult(intent: Intent) {
        if (closed || intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1) != sessionId) return
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            question = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(Intent.EXTRA_INTENT)
            }
            emit("confirm")
            ask()
            return
        }
        question = null
        when (status) {
            PackageInstaller.STATUS_SUCCESS -> Unit // Android ends this process and installs the new version.
            PackageInstaller.STATUS_FAILURE_ABORTED -> emit("cancelled")
            PackageInstaller.STATUS_FAILURE_CONFLICT, PackageInstaller.STATUS_FAILURE_INCOMPATIBLE ->
                emit("error", "message" to activity.getString(R.string.update_refused))
            PackageInstaller.STATUS_FAILURE_STORAGE -> emit("error", "message" to activity.getString(R.string.update_no_space))
            else -> emit("error", "message" to activity.getString(R.string.update_not_installed))
        }
    }

    /** Android only lets a visible app open the question, so it waits until the app is back. */
    private fun ask() {
        val intent = question ?: return
        questionWaits = !resumed
        if (resumed) runCatching { activity.startActivity(intent) }.onFailure { emit("error", "message" to message(it)) }
    }

    fun onResume() {
        resumed = true
        if (questionWaits) ask()
        if (permissionWaits) {
            permissionWaits = false
            if (activity.packageManager.canRequestPackageInstalls()) install() else emit("cancelled")
        }
    }

    fun onPause() {
        resumed = false
    }

    fun close() {
        closed = true
        if (current === this) current = null
        channel.setMethodCallHandler(null)
        io.shutdown()
    }

    private fun emitLater(phase: String, extra: Pair<String, Any>) = activity.runOnUiThread { emit(phase, extra) }

    private fun emit(phase: String, vararg extra: Pair<String, Any>) {
        if (!closed) channel.invokeMethod("progress", mapOf("phase" to phase, *extra))
    }

    private class UpdateException(val text: Int, vararg val values: Any) : Exception()

    companion object {
        const val CHANNEL = "dev.matjeschk.hyprlink/update"
        private const val KEY_ENABLED = "github"
        private const val KEY_AUTO = "auto"
        private const val KEY_CHECKED_AT = "checked_at"
        private var current: AppUpdater? = null

        internal fun deliver(intent: Intent) {
            current?.onResult(intent)
        }
    }
}

/** Gets the outcome of an install session from Android. */
class UpdateResultReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = AppUpdater.deliver(intent)
}
