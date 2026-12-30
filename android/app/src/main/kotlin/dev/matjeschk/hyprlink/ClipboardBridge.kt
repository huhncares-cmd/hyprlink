package dev.matjeschk.hyprlink

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import androidx.core.content.FileProvider
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest

/** Shared Android system clipboard reader/writer for text, images, and files. */
object ClipboardBridge {
    private const val MAX_MEDIA_BYTES = 16 * 1024 * 1024
    internal const val EXTRA_IS_SENSITIVE_COMPAT = "android.content.extra.IS_SENSITIVE"
    // Value of ClipDescription.EXTRA_IS_SENSITIVE (kept literal so it is usable below API 33).
    internal const val EXTRA_IS_SENSITIVE_API33 = "android.content.extra.IS_SENSITIVE"

    private fun isSensitive(desc: ClipDescription?): Boolean {
        val extras = desc?.extras ?: return false
        return isSensitiveFlag(Build.VERSION.SDK_INT) { name -> extras.getBoolean(name, false) }
    }

    /**
     * Password managers mark secrets with `EXTRA_IS_SENSITIVE` (API 33+) or the identical string
     * key used by older releases and AndroidX. Either flag hides the clip from HyprLink sync.
     */
    internal fun isSensitiveFlag(sdkInt: Int, flag: (String) -> Boolean): Boolean {
        if (sdkInt >= Build.VERSION_CODES.TIRAMISU && flag(EXTRA_IS_SENSITIVE_API33)) return true
        return flag(EXTRA_IS_SENSITIVE_COMPAT)
    }

    fun readItem(ctx: Context, includeMedia: Boolean = true): Map<String, Any?> {
        return try {
            val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return mapOf("kind" to "empty")
            val clip = cm.primaryClip ?: return mapOf("kind" to "empty")
            if (isSensitive(clip.description)) return mapOf("kind" to "empty")
            if (clip.itemCount <= 0) return mapOf("kind" to "empty")
            val item = clip.getItemAt(0)
            val uri = item.uri
            if (uri != null) {
                if (!includeMedia) return mapOf("kind" to "empty")
                if (!FileStorageHelper.isAllowedShareUri(uri.scheme, uri.authority, ctx.packageName)) {
                    return mapOf("kind" to "empty")
                }
                val mime = ctx.contentResolver.getType(uri) ?: "application/octet-stream"
                val name = FileStorageHelper.nameAndSize(ctx, uri).first
                    .ifEmpty { if (mime.startsWith("image/")) "clipboard.png" else "clipboard.bin" }
                val bytes = ctx.contentResolver.openInputStream(uri)?.use { stream ->
                    FileStorageHelper.readBounded(stream, MAX_MEDIA_BYTES)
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
                // Never fall through to coerceToText() for an unreadable or >16 MB URI (prevents content:// URI leak)
                return mapOf("kind" to "empty")
            }
            val text = item.coerceToText(ctx)?.toString().orEmpty()
            if (text.isNotEmpty()) {
                mapOf("kind" to "text", "text" to text, "sig" to text)
            } else {
                mapOf("kind" to "empty")
            }
        } catch (_: Exception) {
            mapOf("kind" to "empty")
        }
    }

    fun readText(ctx: Context): String {
        val item = readItem(ctx, includeMedia = false)
        return if (item["kind"] == "text") (item["text"] as? String).orEmpty() else ""
    }

    fun writeText(ctx: Context, text: String): Boolean {
        if (text.isEmpty()) return false
        return try {
            val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return false
            DesktopMediaService.lastBackgroundClip = text
            cm.setPrimaryClip(ClipData.newPlainText("HyprLink", text))
            true
        } catch (_: Exception) {
            false
        }
    }

    /**
     * Every picture gets a folder of its own. Pictures from the PC are all called clipboard.png, and
     * with one shared address keyboards would show and paste the newest one for every older entry.
     */
    internal fun mediaFile(dir: File, safeName: String, bytes: ByteArray): File {
        val hash = MessageDigest.getInstance("SHA-256").digest(bytes).take(8).joinToString("") { "%02x".format(it) }
        val own = File(dir, hash).apply { mkdirs() }
        own.setLastModified(System.currentTimeMillis())
        dir.listFiles()?.filter { it != own }?.sortedByDescending { it.lastModified() }?.drop(9)?.forEach { it.deleteRecursively() }
        return File(own, safeName)
    }

    fun writeMedia(ctx: Context, filename: String, bytes: ByteArray): Boolean {
        if (bytes.isEmpty()) return false
        return try {
            val safeName = FileStorageHelper.sanitizeFilename(filename, "clipboard.png")
            val outFile = mediaFile(File(ctx.cacheDir, "hyprlink_clip"), safeName, bytes)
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
}
