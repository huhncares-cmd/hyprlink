package dev.matjeschk.hyprlink

import android.app.Activity
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.media.RingtoneManager
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.speech.RecognizerIntent
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val ioExecutor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "HyprLink-MainIO").apply { isDaemon = true }
    }
    private val channelName = "dev.matjeschk.hyprlink/files"
    private val pickFileRequestCode = 9042
    private val voiceRequestCode = 9044
    private val qrScanRequestCode = 9046
    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingVoiceResult: MethodChannel.Result? = null
    private var pendingQrResult: MethodChannel.Result? = null
    private var methodChannel: MethodChannel? = null
    private var mediaChannel: MethodChannel? = null
    private var updater: AppUpdater? = null
    private var pendingSharePayload: Map<String, Any?>? = null
    private var pendingOpenMedia = false
    private var lastObservedClip: String = ""
    private var clipboardListenerRegistered = false
    private val clipboardListener = ClipboardManager.OnPrimaryClipChangedListener {
        emitPhoneClipboardIfChanged()
    }

    companion object {
        const val ACTION_OPEN_MEDIA = "dev.matjeschk.hyprlink.OPEN_MEDIA"
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (intent?.action == ACTION_OPEN_MEDIA) pendingOpenMedia = true
        handleIncomingShareIntent(intent, notifyFlutter = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.action == ACTION_OPEN_MEDIA) {
            val channel = mediaChannel
            if (channel != null) channel.invokeMethod("openMedia", null) else pendingOpenMedia = true
            return
        }
        handleIncomingShareIntent(intent, notifyFlutter = true)
    }

    private fun handleIncomingShareIntent(intent: Intent?, notifyFlutter: Boolean) {
        val payload = FileStorageHelper.parseShareIntent(this, intent) ?: return
        // Clear action so configuration changes don't re-trigger the same share.
        intent?.action = Intent.ACTION_MAIN
        if (notifyFlutter && methodChannel != null) {
            methodChannel?.invokeMethod("onSharedIntent", payload)
        } else {
            pendingSharePayload = payload
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, BiometricVault.CHANNEL).setMethodCallHandler(BiometricVault(this))
        MethodChannel(messenger, SecureStore.CHANNEL).setMethodCallHandler(SecureStore(this))

        mediaChannel = MethodChannel(messenger, MediaChannelHandler.CHANNEL).apply {
            setMethodCallHandler(
                MediaChannelHandler(this@MainActivity) {
                    val pending = pendingOpenMedia
                    pendingOpenMedia = false
                    pending
                }
            )
        }

        updater = AppUpdater(this, MethodChannel(messenger, AppUpdater.CHANNEL))

        methodChannel = MethodChannel(messenger, channelName).apply {
            setMethodCallHandler(::handleBridgeCall)
        }
    }

    private fun handleBridgeCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "consumeSharedIntent" -> {
                val payload = pendingSharePayload
                pendingSharePayload = null
                result.success(payload)
            }
            "getPhoneStatus" -> result.success(readPhoneStatus())
            "getAppInfo" -> result.success(readAppInfo())
            "ringFindMyPhone" -> result.success(ringPhone())
            "notificationMirrorStatus" -> result.success(
                mapOf(
                    "permission" to PhoneNotificationListener.hasPermission(this),
                    "enabled" to PhoneNotificationListener.isMirroringEnabled(this),
                    "allow_local_only" to PhoneNotificationListener.isAllowLocalOnlyEnabled(this),
                )
            )
            "setNotificationMirror" -> {
                PhoneNotificationListener.setMirroringEnabled(this, call.argument<Boolean>("enabled") == true)
                result.success(true)
            }
            "setAllowLocalOnlyNotifications" -> {
                PhoneNotificationListener.setAllowLocalOnlyEnabled(this, call.argument<Boolean>("enabled") == true)
                result.success(true)
            }
            "clearCaches" -> {
                FileStorageHelper.clearPrivateCaches(this)
                result.success(true)
            }
            // Android has a language per app since 13.
            "hasLanguageSettings" -> result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU)
            "openLanguageSettings" -> result.success(
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                    runCatching { startActivity(Intent(Settings.ACTION_APP_LOCALE_SETTINGS, Uri.parse("package:$packageName"))) }.isSuccess
            )
            "openNotificationSettings" -> {
                val ok = runCatching { startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)) }.isSuccess
                result.success(ok)
            }
            "replyNotification" -> result.success(
                PhoneNotificationListener.replyTo(
                    this,
                    call.argument<String>("key").orEmpty(),
                    call.argument<String>("text").orEmpty(),
                )
            )
            "triggerNotificationAction" -> result.success(
                PhoneNotificationListener.triggerAction(
                    this,
                    call.argument<String>("key").orEmpty(),
                    call.argument<Int>("index") ?: -1,
                )
            )
            "dismissNotification" -> {
                PhoneNotificationListener.dismiss(call.argument<String>("key").orEmpty())
                result.success(true)
            }
            "pickFile" -> launchFilePicker(result)
            "voiceRecognize" -> launchVoiceRecognizer(result)
            "scanQrCode" -> launchQrScanner(result)
            "saveToDownloads" -> {
                val filename = call.argument<String>("filename") ?: "hyprlink_file"
                val bytes = FileStorageHelper.extractBytes(call.argument<Any>("bytes"))
                if (bytes == null) {
                    result.error("INVALID", "Missing file bytes", null)
                    return
                }
                try {
                    result.success(FileStorageHelper.saveBytesToDownloads(this, filename, bytes))
                } catch (e: Exception) {
                    result.error("IO_ERROR", e.message, null)
                }
            }
            "openFileBytes" -> {
                val filename = call.argument<String>("filename") ?: "hyprlink_file"
                val bytes = FileStorageHelper.extractBytes(call.argument<Any>("bytes"))
                if (bytes == null) {
                    result.error("INVALID", "Missing file bytes", null)
                    return
                }
                result.success(FileStorageHelper.openBytesExternally(this, filename, bytes))
            }
            "startDesktopAudio" -> {
                val baseUrl = call.argument<String>("base_url").orEmpty()
                val token = call.argument<String>("token").orEmpty()
                val pin = call.argument<String>("pin").orEmpty()
                val shellToken = call.argument<String>("shell_token").orEmpty()
                val rate = call.argument<Int>("rate") ?: 48000
                Thread({
                    val ok = runCatching {
                        DesktopAudioPlayer.start(
                            baseUrl = baseUrl,
                            token = token,
                            pinSha256 = pin,
                            shellToken = shellToken,
                            rate = rate,
                        )
                    }.getOrDefault(false)
                    runOnUiThread { runCatching { result.success(ok) } }
                }, "HyprLink-AudioStart").apply {
                    isDaemon = true
                    start()
                }
            }
            "stopDesktopAudio" -> {
                DesktopAudioPlayer.stop()
                result.success(true)
            }
            "isDesktopAudioPlaying" -> result.success(DesktopAudioPlayer.isPlaying())
            "setSecureWindow" -> {
                val enabled = call.argument<Boolean>("enabled") == true
                runOnUiThread {
                    if (enabled) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                }
                result.success(true)
            }
            "getClipboardText" -> result.success(ClipboardBridge.readText(this))
            "getClipboardItem" -> result.success(ClipboardBridge.readItem(this))
            "setClipboardText" -> {
                val text = call.argument<String>("text").orEmpty()
                if (text.isNotEmpty()) lastObservedClip = text
                result.success(ClipboardBridge.writeText(this, text))
            }
            "setClipboardMedia" -> {
                val filename = call.argument<String>("filename") ?: "clipboard.png"
                val mediaId = call.argument<String>("media_id").orEmpty()
                val bytes = FileStorageHelper.extractBytes(call.argument<Any>("bytes"))
                if (bytes == null || bytes.isEmpty()) {
                    result.success(false)
                    return
                }
                if (mediaId.isNotEmpty()) DesktopMediaService.lastBackgroundMediaId = mediaId
                lastObservedClip = "uri:$filename:${bytes.size}"
                result.success(ClipboardBridge.writeMedia(this, filename, bytes))
            }
            "setAutoClipboardSync" -> {
                DesktopMediaService.setAutoClipboardEnabled(this, call.argument<Boolean>("enabled") != false)
                result.success(true)
            }
            "setAutoClipboardMediaSync" -> {
                DesktopMediaService.setAutoClipboardMediaEnabled(this, call.argument<Boolean>("enabled") == true)
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun readPhoneStatus(): Map<String, Any> = try {
        val bm = getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
        val level = bm?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY) ?: -1
        val charging = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) bm?.isCharging ?: false else false
        mapOf("battery" to level, "charging" to charging, "model" to Build.MODEL, "app_version" to AppVersion.name(this))
    } catch (_: Exception) {
        mapOf("battery" to -1, "charging" to false, "model" to Build.MODEL, "app_version" to AppVersion.name(this))
    }

    private fun readAppInfo(): Map<String, Any> = try {
        val pi = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getPackageInfo(packageName, android.content.pm.PackageManager.PackageInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(packageName, 0)
        }
        val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) pi.longVersionCode else {
            @Suppress("DEPRECATION")
            pi.versionCode.toLong()
        }
        mapOf(
            "version_name" to pi.versionName.orEmpty(),
            "version_code" to code,
            "package_name" to packageName,
            "android_release" to (Build.VERSION.RELEASE ?: ""),
            "android_sdk" to Build.VERSION.SDK_INT,
            "device_model" to (Build.MODEL ?: "Android"),
        )
    } catch (_: Exception) {
        mapOf(
            // Unknown stays unknown: a made-up version would look like a real one in bug reports.
            "version_name" to "",
            "version_code" to 0L,
            "package_name" to packageName,
            "android_release" to (Build.VERSION.RELEASE ?: ""),
            "android_sdk" to Build.VERSION.SDK_INT,
            "device_model" to (Build.MODEL ?: "Android"),
        )
    }

    private fun ringPhone(): Boolean = runCatching {
        val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
        RingtoneManager.getRingtone(applicationContext, uri)?.play()
    }.isSuccess

    private fun launchFilePicker(result: MethodChannel.Result) {
        if (pendingPickResult != null) {
            result.error("BUSY", "File picker already active", null)
            return
        }
        pendingPickResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
        }
        startActivityForResult(intent, pickFileRequestCode)
    }

    private fun launchQrScanner(result: MethodChannel.Result) {
        if (pendingQrResult != null) {
            result.error("BUSY", "QR scanner already active", null)
            return
        }
        pendingQrResult = result
        try {
            startActivityForResult(Intent(this, QrScannerActivity::class.java), qrScanRequestCode)
        } catch (e: Exception) {
            pendingQrResult = null
            result.error("UNAVAILABLE", e.message ?: "Unable to start QR scanner", null)
        }
    }

    private fun launchVoiceRecognizer(result: MethodChannel.Result) {
        if (pendingVoiceResult != null) {
            result.error("BUSY", "Voice input already active", null)
            return
        }
        val speechIntent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, java.util.Locale.getDefault())
            putExtra(RecognizerIntent.EXTRA_PROMPT, getString(R.string.voice_prompt))
        }
        try {
            pendingVoiceResult = result
            startActivityForResult(speechIntent, voiceRequestCode)
        } catch (_: Exception) {
            pendingVoiceResult = null
            result.error("UNAVAILABLE", getString(R.string.no_voice), null)
        }
    }

    override fun onResume() {
        super.onResume()
        updater?.onResume()
        if (!clipboardListenerRegistered) {
            runCatching {
                val cm = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                cm?.addPrimaryClipChangedListener(clipboardListener)
                clipboardListenerRegistered = true
            }
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            // Android 10+ allows clipboard reads as soon as the activity gains window focus.
            window.decorView.postDelayed({ emitPhoneClipboardIfChanged() }, 150)
        }
    }

    override fun onPause() {
        updater?.onPause()
        if (clipboardListenerRegistered) {
            runCatching {
                val cm = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                cm?.removePrimaryClipChangedListener(clipboardListener)
            }
            clipboardListenerRegistered = false
        }
        super.onPause()
    }

    override fun onDestroy() {
        updater?.close()
        DesktopAudioPlayer.stop()
        ioExecutor.shutdownNow()
        super.onDestroy()
    }

    private fun emitPhoneClipboardIfChanged() {
        val allowText = DesktopMediaService.isAutoClipboardEnabled(this)
        val allowMedia = DesktopMediaService.isAutoClipboardMediaEnabled(this)
        if (!allowText && !allowMedia) return
        val appCtx = applicationContext
        ioExecutor.execute {
            val item = ClipboardBridge.readItem(appCtx, includeMedia = allowMedia)
            val kind = item["kind"] as? String ?: "empty"
            val sig = item["sig"] as? String ?: ""
            if (kind == "empty" || sig.isBlank() || sig == lastObservedClip) return@execute
            if (kind == "text" && (!allowText || sig == DesktopMediaService.lastBackgroundClip)) return@execute
            if (kind != "text" && !allowMedia) return@execute
            lastObservedClip = sig
            if (kind == "text") DesktopMediaService.lastBackgroundClip = sig
            runOnUiThread {
                if (kind == "text") {
                    methodChannel?.invokeMethod("onPhoneClipboardChanged", item["text"])
                } else {
                    methodChannel?.invokeMethod("onPhoneClipboardMedia", item)
                }
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == qrScanRequestCode) {
            val callback = pendingQrResult ?: return
            pendingQrResult = null
            if (resultCode == Activity.RESULT_OK) {
                callback.success(data?.getStringExtra(QrScannerActivity.EXTRA_QR_TEXT))
            } else {
                val err = data?.getStringExtra(QrScannerActivity.EXTRA_ERROR)
                if (!err.isNullOrEmpty()) callback.error("SCAN_ERROR", err, null) else callback.success(null)
            }
            return
        }
        if (requestCode == voiceRequestCode) {
            val callback = pendingVoiceResult ?: return
            pendingVoiceResult = null
            val matches = if (resultCode == Activity.RESULT_OK) {
                data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)
            } else {
                null
            }
            callback.success(matches?.firstOrNull()?.trim())
            return
        }
        if (requestCode == pickFileRequestCode) {
            val callback = pendingPickResult ?: return
            pendingPickResult = null
            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                callback.success(null)
                return
            }
            val uri: Uri = data.data!!
            if (!FileStorageHelper.isAllowedShareUri(uri.scheme, uri.authority, packageName)) {
                callback.error("READ_ERROR", "Unsupported file URI", null)
                return
            }
            val appCtx = applicationContext
            ioExecutor.execute {
                try {
                    val filename = FileStorageHelper.resolveDisplayName(appCtx, uri) ?: "shared_file"
                    val bytes = appCtx.contentResolver.openInputStream(uri)?.use {
                        FileStorageHelper.readBounded(it, FileStorageHelper.MAX_SHARE_BYTES)
                    }
                    runOnUiThread {
                        if (bytes == null) {
                            callback.error("READ_ERROR", "File too large (max 32 MB) or unreadable", null)
                        } else {
                            callback.success(mapOf("filename" to filename, "bytes" to bytes, "size" to bytes.size))
                        }
                    }
                } catch (e: Exception) {
                    runOnUiThread { callback.error("READ_ERROR", e.message, null) }
                }
            }
        }
    }
}
