package dev.matjeschk.hyprlink

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.net.URLConnection

/** Shared helpers for filename sanitization, MediaStore downloads, FileProvider previews, and share intents. */
object FileStorageHelper {
    const val MAX_SHARE_BYTES = 32 * 1024 * 1024
    private val UNSAFE_CHARS = Regex("[\\x00-\\x1F\\x7F/\\\\:*?\"<>|]")

    fun readBounded(stream: InputStream, maxBytes: Int): ByteArray? {
        val out = ByteArrayOutputStream()
        val buf = ByteArray(16384)
        var total = 0
        while (true) {
            val n = stream.read(buf)
            if (n <= 0) break
            total += n
            if (total > maxBytes) return null
            out.write(buf, 0, n)
        }
        return out.toByteArray()
    }

    fun isAllowedShareUri(scheme: String?, authority: String?, packageName: String): Boolean {
        if (!scheme.equals("content", ignoreCase = true)) return false
        val auth = authority?.trim().orEmpty()
        if (auth.isEmpty()) return false
        if (auth.equals("$packageName.fileprovider", ignoreCase = true)) return false
        if (auth.equals(packageName, ignoreCase = true) || auth.startsWith("$packageName.", ignoreCase = true)) {
            return false
        }
        return true
    }

    fun clearPrivateCaches(ctx: Context) {
        for (sub in listOf("hyprlink_open", "hyprlink_clip")) runCatching { emptyFolder(File(ctx.cacheDir, sub)) }
    }

    /** Copied pictures are in folders of their own, which delete() alone does not remove. */
    internal fun emptyFolder(dir: File) {
        dir.listFiles()?.forEach { it.deleteRecursively() }
    }

    private val EXTRA_MIME_TYPES = mapOf(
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

    fun sanitizeFilename(raw: String, fallback: String): String {
        val base = raw.replace('\\', '/').substringAfterLast('/')
        val cleaned = base.replace(UNSAFE_CHARS, "_").trim().trimStart('.')
        return cleaned.take(200).ifBlank { fallback }
    }

    fun timestampedFilename(name: String): String {
        val dot = name.lastIndexOf('.')
        val ts = System.currentTimeMillis()
        return if (dot > 0) "${name.substring(0, dot)}_$ts${name.substring(dot)}" else "${name}_$ts"
    }

    fun extractBytes(raw: Any?): ByteArray? = when (raw) {
        is ByteArray -> raw
        is List<*> -> ByteArray(raw.size) { i -> (raw[i] as Number).toByte() }
        else -> null
    }

    fun guessMimeType(filename: String): String {
        val ext = filename.substringAfterLast('.', "").lowercase()
        if (ext.isNotEmpty()) {
            MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)?.let { return it }
            EXTRA_MIME_TYPES[ext]?.let { return it }
        }
        return URLConnection.guessContentTypeFromName(filename) ?: "*/*"
    }

    fun resolveDisplayName(ctx: Context, uri: Uri): String? {
        var name: String? = null
        ctx.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0) name = cursor.getString(idx)
            }
        }
        return name ?: uri.lastPathSegment
    }

    fun parseShareIntent(ctx: Context, intent: Intent?): Map<String, Any?>? {
        if (intent == null) return null
        val action = intent.action ?: return null
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return null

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

            if (streamUri != null && isAllowedShareUri(streamUri.scheme, streamUri.authority, ctx.packageName)) {
                filename = resolveDisplayName(ctx, streamUri) ?: "shared_file"
                fileBytes = ctx.contentResolver.openInputStream(streamUri)?.use { readBounded(it, MAX_SHARE_BYTES) }
            }
        } catch (_: Exception) {
        }

        if (sharedText.isBlank() && fileBytes == null) return null
        return mapOf(
            "text" to sharedText,
            "subject" to sharedSubject,
            "filename" to filename,
            "bytes" to fileBytes,
            "mimeType" to (intent.type ?: ""),
        )
    }

    fun openBytesExternally(ctx: Context, filename: String, bytes: ByteArray): Boolean {
        return try {
            val safeName = sanitizeFilename(filename, "hyprlink_file")
            val dir = File(ctx.cacheDir, "hyprlink_open").apply { mkdirs() }
            dir.listFiles()?.sortedByDescending { it.lastModified() }?.drop(15)?.forEach { it.delete() }
            val outFile = File(dir, safeName)
            FileOutputStream(outFile).use {
                it.write(bytes)
                it.flush()
            }
            val uri = FileProvider.getUriForFile(ctx, "${ctx.packageName}.fileprovider", outFile)
            val viewIntent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, guessMimeType(safeName))
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            try {
                ctx.startActivity(viewIntent)
            } catch (_: Exception) {
                val fallback = Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "*/*")
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                ctx.startActivity(Intent.createChooser(fallback, ctx.getString(R.string.open_with)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    fun saveBytesToDownloads(ctx: Context, filename: String, bytes: ByteArray): String {
        val safeName = sanitizeFilename(filename, "hyprlink_download.bin")
        val mimeType = URLConnection.guessContentTypeFromName(safeName) ?: "application/octet-stream"

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = ctx.contentResolver
            for (candName in listOf(safeName, timestampedFilename(safeName))) {
                try {
                    val values = ContentValues().apply {
                        put(MediaStore.Downloads.DISPLAY_NAME, candName)
                        put(MediaStore.Downloads.MIME_TYPE, mimeType)
                        put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/HyprLink")
                        put(MediaStore.Downloads.IS_PENDING, 1)
                    }
                    val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values) ?: continue
                    val stream = resolver.openOutputStream(uri) ?: continue
                    stream.use { out ->
                        out.write(bytes)
                        out.flush()
                    }
                    resolver.update(uri, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null)
                    return "Downloads/HyprLink/$candName"
                } catch (_: Exception) {
                    continue
                }
            }
        }

        val fallbackDirs = listOfNotNull(
            File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "HyprLink"),
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
            ctx.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS),
            ctx.filesDir,
        )
        for (dir in fallbackDirs) {
            try {
                if (!dir.exists()) dir.mkdirs()
                val target = File(dir, safeName).let { if (it.exists()) File(dir, timestampedFilename(safeName)) else it }
                FileOutputStream(target).use {
                    it.write(bytes)
                    it.flush()
                }
                return target.absolutePath
            } catch (_: Exception) {
                continue
            }
        }
        throw IllegalStateException("Could not write file to phone storage")
    }
}
