package dev.matjeschk.hyprlink

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.RingtoneManager
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.speech.RecognizerIntent
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.net.URLConnection

class MainActivity : FlutterActivity() {
    private val channelName = "dev.matjeschk.hyprlink/files"
    private val pickFileRequestCode = 9042
    private val voiceRequestCode = 9044
    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingVoiceResult: MethodChannel.Result? = null
    private var methodChannel: MethodChannel? = null
    private var pendingSharePayload: Map<String, Any?>? = null
    private var mediaChannel: MethodChannel? = null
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
        if (intent == null) return
        val action = intent.action ?: return
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return

        val sharedText = intent.getStringExtra(Intent.EXTRA_TEXT) ?: ""
        val sharedSubject = intent.getStringExtra(Intent.EXTRA_SUBJECT) ?: ""
        var filename: String? = null
        var fileBytes: ByteArray? = null

        try {
            val streamUri: Uri? = if (action == Intent.ACTION_SEND) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
            } else {
                val list: ArrayList<Uri>? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
                }
                list?.firstOrNull()
            }

            if (streamUri != null) {
                filename = resolveDisplayName(streamUri) ?: "shared_file"
                fileBytes = contentResolver.openInputStream(streamUri)?.use { it.readBytes() }
            }
        } catch (_: Exception) {}

        if (sharedText.isBlank() && fileBytes == null) return

        val payload = mapOf<String, Any?>(
            "text" to sharedText,
            "subject" to sharedSubject,
            "filename" to filename,
            "bytes" to fileBytes,
            "mimeType" to (intent.type ?: "")
        )
        // Clear action so configuration changes don't re-trigger the same share
        intent.action = Intent.ACTION_MAIN

        if (notifyFlutter && methodChannel != null) {
            methodChannel?.invokeMethod("onSharedIntent", payload)
        } else {
            pendingSharePayload = payload
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, BiometricVault.CHANNEL)
            .setMethodCallHandler(BiometricVault(this))
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SecureStore.CHANNEL)
            .setMethodCallHandler(SecureStore(this))
        mediaChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.matjeschk.hyprlink/media")
        mediaChannel?.setMethodCallHandler { call, result ->
                when (call.method) {
                    "consumeOpenMedia" -> {
                        result.success(pendingOpenMedia)
                        pendingOpenMedia = false
                    }
                    "start" -> {
                        val known = (call.argument<List<*>>("known_urls") ?: emptyList<Any?>())
                            .mapNotNull { it?.toString()?.trim() }
                            .filter { it.isNotEmpty() }
                        DesktopMediaService.configure(
                            this,
                            call.argument<String>("base_url").orEmpty(),
                            call.argument<String>("token").orEmpty(),
                            call.argument<String>("pin").orEmpty(),
                            call.argument<String>("host").orEmpty(),
                            known,
                        )
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                        ) {
                            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 9043)
                        }
                        if (DesktopMediaService.isEnabled(this)) DesktopMediaService.start(this)
                        result.success(null)
                    }
                    "stop" -> {
                        DesktopMediaService.stop(this, call.argument<Boolean>("forget") == true)
                        result.success(null)
                    }
                    "setEnabled" -> {
                        val enabled = call.argument<Boolean>("enabled") == true
                        DesktopMediaService.setEnabled(this, enabled)
                        if (enabled) DesktopMediaService.start(this) else DesktopMediaService.stop(this, false)
                        result.success(null)
                    }
                    "isEnabled" -> result.success(DesktopMediaService.isEnabled(this))
                    else -> result.notImplemented()
                }
            }
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        methodChannel = channel
        channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "consumeSharedIntent" -> {
                        val payload = pendingSharePayload
                        pendingSharePayload = null
                        result.success(payload)
                    }
                    "getPhoneStatus" -> {
                        try {
                            val bm = getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
                            val level = bm?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY) ?: -1
                            val charging = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                                bm?.isCharging ?: false
                            } else {
                                false
                            }
                            result.success(
                                mapOf(
                                    "battery" to level,
                                    "charging" to charging,
                                    "model" to Build.MODEL
                                )
                            )
                        } catch (_: Exception) {
                            result.success(mapOf("battery" to -1, "charging" to false, "model" to Build.MODEL))
                        }
                    }
                    "ringFindMyPhone" -> {
                        try {
                            val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
                                ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
                            val ringtone = RingtoneManager.getRingtone(applicationContext, uri)
                            ringtone?.play()
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "notificationMirrorStatus" -> {
                        result.success(
                            mapOf(
                                "permission" to PhoneNotificationListener.hasPermission(this),
                                "enabled" to PhoneNotificationListener.isMirroringEnabled(this),
                            )
                        )
                    }
                    "setNotificationMirror" -> {
                        val enabled = call.argument<Boolean>("enabled") == true
                        PhoneNotificationListener.setMirroringEnabled(this, enabled)
                        result.success(true)
                    }
                    "openNotificationSettings" -> {
                        try {
                            startActivity(Intent(android.provider.Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "replyNotification" -> {
                        val key = call.argument<String>("key").orEmpty()
                        val text = call.argument<String>("text").orEmpty()
                        result.success(PhoneNotificationListener.replyTo(this, key, text))
                    }
                    "triggerNotificationAction" -> {
                        val key = call.argument<String>("key").orEmpty()
                        val index = call.argument<Int>("index") ?: -1
                        result.success(PhoneNotificationListener.triggerAction(this, key, index))
                    }
                    "dismissNotification" -> {
                        PhoneNotificationListener.dismiss(call.argument<String>("key").orEmpty())
                        result.success(true)
                    }
                    "pickFile" -> {
                        if (pendingPickResult != null) {
                            result.error("BUSY", "File picker already active", null)
                            return@setMethodCallHandler
                        }
                        pendingPickResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                        }
                        startActivityForResult(intent, pickFileRequestCode)
                    }
                    "saveToDownloads" -> {
                        val filename = call.argument<String>("filename") ?: "hyprlink_file"
                        val rawBytes = call.argument<Any>("bytes")
                        val bytes: ByteArray? = when (rawBytes) {
                            is ByteArray -> rawBytes
                            is List<*> -> ByteArray(rawBytes.size) { i -> (rawBytes[i] as Number).toByte() }
                            else -> null
                        }
                        if (bytes == null) {
                            result.error("INVALID", "Missing file bytes", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val savedPath = saveBytesToDownloads(filename, bytes)
                            result.success(savedPath)
                        } catch (e: Exception) {
                            result.error("IO_ERROR", e.message, null)
                        }
                    }
                    "voiceRecognize" -> {
                        if (pendingVoiceResult != null) {
                            result.error("BUSY", "Voice input already active", null)
                            return@setMethodCallHandler
                        }
                        val speechIntent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                            putExtra(RecognizerIntent.EXTRA_LANGUAGE, java.util.Locale.getDefault())
                            putExtra(RecognizerIntent.EXTRA_PROMPT, "Speak to your desktop assistant…")
                        }
                        try {
                            pendingVoiceResult = result
                            startActivityForResult(speechIntent, voiceRequestCode)
                        } catch (e: Exception) {
                            pendingVoiceResult = null
                            result.error("UNAVAILABLE", "No speech recognition installed", null)
                        }
                    }
                    "startDesktopAudio" -> {
                        val started = DesktopAudioPlayer.start(
                            baseUrl = call.argument<String>("base_url").orEmpty(),
                            token = call.argument<String>("token").orEmpty(),
                            pinSha256 = call.argument<String>("pin").orEmpty(),
                            shellToken = call.argument<String>("shell_token").orEmpty(),
                            rate = call.argument<Int>("rate") ?: 48000,
                        )
                        result.success(started)
                    }
                    "stopDesktopAudio" -> {
                        DesktopAudioPlayer.stop()
                        result.success(true)
                    }
                    "isDesktopAudioPlaying" -> {
                        result.success(DesktopAudioPlayer.isPlaying())
                    }
                    "getClipboardText" -> {
                        result.success(readClipboardText())
                    }
                    "getClipboardItem" -> {
                        result.success(readClipboardItem())
                    }
                    "setClipboardText" -> {
                        val text = call.argument<String>("text").orEmpty()
                        result.success(writeClipboardText(text))
                    }
                    "setClipboardMedia" -> {
                        val filename = call.argument<String>("filename") ?: "clipboard.png"
                        val mediaId = call.argument<String>("media_id").orEmpty()
                        val rawBytes = call.argument<Any>("bytes")
                        val bytes: ByteArray? = when (rawBytes) {
                            is ByteArray -> rawBytes
                            is List<*> -> ByteArray(rawBytes.size) { i -> (rawBytes[i] as Number).toByte() }
                            else -> null
                        }
                        if (bytes == null || bytes.isEmpty()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        if (mediaId.isNotEmpty()) DesktopMediaService.lastBackgroundMediaId = mediaId
                        lastObservedClip = "uri:$filename:${bytes.size}"
                        result.success(DesktopMediaService.writeSystemClipboardMedia(this, filename, bytes))
                    }
                    "setAutoClipboardSync" -> {
                        val enabled = call.argument<Boolean>("enabled") != false
                        DesktopMediaService.setAutoClipboardEnabled(this, enabled)
                        result.success(true)
                    }
                    "setAutoClipboardMediaSync" -> {
                        val enabled = call.argument<Boolean>("enabled") == true
                        DesktopMediaService.setAutoClipboardMediaEnabled(this, enabled)
                        result.success(true)
                    }
                    "openFileBytes" -> {
                        val filename = call.argument<String>("filename") ?: "hyprlink_file"
                        val rawBytes = call.argument<Any>("bytes")
                        val bytes: ByteArray? = when (rawBytes) {
                            is ByteArray -> rawBytes
                            is List<*> -> ByteArray(rawBytes.size) { i -> (rawBytes[i] as Number).toByte() }
                            else -> null
                        }
                        if (bytes == null) {
                            result.error("INVALID", "Missing file bytes", null)
                            return@setMethodCallHandler
                        }
                        result.success(openBytesExternally(filename, bytes))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onResume() {
        super.onResume()
        if (!clipboardListenerRegistered) {
            try {
                val cm = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                cm?.addPrimaryClipChangedListener(clipboardListener)
                clipboardListenerRegistered = true
            } catch (_: Exception) {}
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
        if (clipboardListenerRegistered) {
            try {
                val cm = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                cm?.removePrimaryClipChangedListener(clipboardListener)
            } catch (_: Exception) {}
            clipboardListenerRegistered = false
        }
        super.onPause()
    }

    override fun onDestroy() {
        DesktopAudioPlayer.stop()
        super.onDestroy()
    }

    private fun readClipboardItem(includeMedia: Boolean = true): Map<String, Any?> {
        return try {
            val cm = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return mapOf("kind" to "empty")
            val clip = cm.primaryClip ?: return mapOf("kind" to "empty")
            if (clip.itemCount <= 0) return mapOf("kind" to "empty")
            val item = clip.getItemAt(0)
            val uri = item.uri
            if (uri != null) {
                if (!includeMedia) return mapOf("kind" to "empty")
                val mime = contentResolver.getType(uri) ?: "application/octet-stream"
                val name = resolveDisplayName(uri) ?: if (mime.startsWith("image/")) "clipboard.png" else "clipboard.bin"
                val bytes = contentResolver.openInputStream(uri)?.use { stream ->
                    val data = stream.readBytes()
                    if (data.size <= 16 * 1024 * 1024) data else null
                }
                if (bytes != null && bytes.isNotEmpty()) {
                    val kind = if (mime.startsWith("image/")) "image" else "file"
                    return mapOf(
                        "kind" to kind,
                        "mime" to mime,
                        "filename" to name,
                        "bytes" to bytes,
                        "sig" to "uri:$name:${bytes.size}",
                    )
                }
            }
            val text = item.coerceToText(this)?.toString().orEmpty()
            if (text.isNotEmpty()) {
                mapOf("kind" to "text", "text" to text, "sig" to text)
            } else {
                mapOf("kind" to "empty")
            }
        } catch (_: Exception) {
            mapOf("kind" to "empty")
        }
    }

    private fun readClipboardText(): String {
        val item = readClipboardItem(includeMedia = false)
        return if (item["kind"] == "text") (item["text"] as? String).orEmpty() else ""
    }

    private fun writeClipboardText(text: String): Boolean {
        if (text.isEmpty()) return false
        return try {
            val cm = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return false
            lastObservedClip = text
            DesktopMediaService.lastBackgroundClip = text
            cm.setPrimaryClip(ClipData.newPlainText("HyprLink", text))
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun emitPhoneClipboardIfChanged() {
        val allowText = DesktopMediaService.isAutoClipboardEnabled(this)
        val allowMedia = DesktopMediaService.isAutoClipboardMediaEnabled(this)
        if (!allowText && !allowMedia) return
        val item = readClipboardItem(includeMedia = allowMedia)
        val kind = item["kind"] as? String ?: "empty"
        val sig = item["sig"] as? String ?: ""
        if (kind == "empty" || sig.isBlank() || sig == lastObservedClip) return
        if (kind == "text" && (!allowText || sig == DesktopMediaService.lastBackgroundClip)) return
        if (kind != "text" && !allowMedia) return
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

    private fun guessMimeType(filename: String): String {
        val ext = filename.substringAfterLast('.', "").lowercase()
        if (ext.isNotEmpty()) {
            MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)?.let { return it }
            val extra = mapOf(
                "md" to "text/markdown",
                "markdown" to "text/markdown",
                "json" to "application/json",
                "yaml" to "text/plain",
                "yml" to "text/plain",
                "toml" to "text/plain",
                "log" to "text/plain",
                "py" to "text/plain",
                "dart" to "text/plain",
                "kt" to "text/plain",
                "lua" to "text/plain",
                "qml" to "text/plain",
                "sh" to "text/plain",
                "webp" to "image/webp",
                "heic" to "image/heic",
                "mkv" to "video/x-matroska",
                "flac" to "audio/flac",
                "opus" to "audio/opus",
                "apk" to "application/vnd.android.package-archive",
            )
            extra[ext]?.let { return it }
        }
        return URLConnection.guessContentTypeFromName(filename) ?: "*/*"
    }

    private fun sanitizeFilename(raw: String, fallback: String): String {
        val base = raw.replace('\\', '/').substringAfterLast('/')
        val cleaned = base.replace(Regex("[\\x00-\\x1F\\x7F/\\\\:*?\"<>|]"), "_").trim().trimStart('.')
        return cleaned.take(200).ifBlank { fallback }
    }

    private fun openBytesExternally(filename: String, bytes: ByteArray): Boolean {
        return try {
            val safeName = sanitizeFilename(filename, "hyprlink_file")
            val dir = File(cacheDir, "hyprlink_open").apply { mkdirs() }
            // Keep cache tidy (at most 16 recent previewed files)
            dir.listFiles()?.sortedByDescending { it.lastModified() }?.drop(15)?.forEach { it.delete() }
            val outFile = File(dir, safeName)
            FileOutputStream(outFile).use {
                it.write(bytes)
                it.flush()
            }
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", outFile)
            val mime = guessMimeType(safeName)
            val viewIntent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mime)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            try {
                startActivity(viewIntent)
            } catch (_: Exception) {
                val fallback = Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "*/*")
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(Intent.createChooser(fallback, "Open with"))
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == voiceRequestCode) {
            val callback = pendingVoiceResult
            pendingVoiceResult = null
            if (callback == null) return
            val matches = if (resultCode == Activity.RESULT_OK) {
                data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)
            } else {
                null
            }
            callback.success(matches?.firstOrNull()?.trim())
            return
        }
        if (requestCode == pickFileRequestCode) {
            val callback = pendingPickResult
            pendingPickResult = null
            if (callback == null) return

            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                callback.success(null)
                return
            }

            val uri: Uri = data.data!!
            try {
                val filename = resolveDisplayName(uri) ?: "shared_file"
                val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
                if (bytes == null) {
                    callback.error("READ_ERROR", "Unable to read selected file", null)
                    return
                }
                callback.success(
                    mapOf(
                        "filename" to filename,
                        "bytes" to bytes,
                        "size" to bytes.size
                    )
                )
            } catch (e: Exception) {
                callback.error("READ_ERROR", e.message, null)
            }
        }
    }

    private fun resolveDisplayName(uri: Uri): String? {
        var name: String? = null
        contentResolver.query(uri, null, null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0) {
                    name = cursor.getString(idx)
                }
            }
        }
        return name ?: uri.lastPathSegment
    }

    private fun saveBytesToDownloads(filename: String, bytes: ByteArray): String {
        val safeName = sanitizeFilename(filename, "hyprlink_download.bin")
        val mimeType = URLConnection.guessContentTypeFromName(safeName) ?: "application/octet-stream"

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = contentResolver
            val candidates = listOf(
                safeName,
                run {
                    val dot = safeName.lastIndexOf('.')
                    if (dot > 0) {
                        "${safeName.substring(0, dot)}_${System.currentTimeMillis()}${safeName.substring(dot)}"
                    } else {
                        "${safeName}_${System.currentTimeMillis()}"
                    }
                }
            )
            for (candName in candidates) {
                try {
                    val values = ContentValues().apply {
                        put(MediaStore.Downloads.DISPLAY_NAME, candName)
                        put(MediaStore.Downloads.MIME_TYPE, mimeType)
                        put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/HyprLink")
                        put(MediaStore.Downloads.IS_PENDING, 1)
                    }
                    val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values) ?: continue
                    val stream = resolver.openOutputStream(uri)
                    if (stream != null) {
                        stream.use { out ->
                            out.write(bytes)
                            out.flush()
                        }
                        val doneValues = ContentValues().apply {
                            put(MediaStore.Downloads.IS_PENDING, 0)
                        }
                        resolver.update(uri, doneValues, null, null)
                        return "Downloads/HyprLink/$candName"
                    }
                } catch (_: Exception) {
                    continue
                }
            }
        }

        // Direct filesystem fallback (Downloads/HyprLink or app external Downloads)
        val fallbackDirs = listOfNotNull(
            File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "HyprLink"),
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
            getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS),
            filesDir
        )
        for (dir in fallbackDirs) {
            try {
                if (!dir.exists()) dir.mkdirs()
                var outFile = File(dir, safeName)
                if (outFile.exists()) {
                    val dot = safeName.lastIndexOf('.')
                    val altName = if (dot > 0) {
                        "${safeName.substring(0, dot)}_${System.currentTimeMillis()}${safeName.substring(dot)}"
                    } else {
                        "${safeName}_${System.currentTimeMillis()}"
                    }
                    outFile = File(dir, altName)
                }
                FileOutputStream(outFile).use {
                    it.write(bytes)
                    it.flush()
                }
                return outFile.absolutePath
            } catch (_: Exception) {
                continue
            }
        }
        throw IllegalStateException("Could not write file to phone storage")
    }
}
