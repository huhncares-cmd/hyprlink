package dev.matjeschk.hyprlink

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.core.content.FileProvider
import java.io.File
import java.io.FileOutputStream

/** Shared Android system clipboard reader/writer for text, images, and files. */
object ClipboardBridge {
    private const val MAX_MEDIA_BYTES = 16 * 1024 * 1024

    fun readItem(ctx: Context, includeMedia: Boolean = true): Map<String, Any?> {
        return try {
            val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return mapOf("kind" to "empty")
            val clip = cm.primaryClip ?: return mapOf("kind" to "empty")
            if (clip.itemCount <= 0) return mapOf("kind" to "empty")
            val item = clip.getItemAt(0)
            val uri = item.uri
            if (uri != null) {
                if (!includeMedia) return mapOf("kind" to "empty")
                val mime = ctx.contentResolver.getType(uri) ?: "application/octet-stream"
                val name = FileStorageHelper.resolveDisplayName(ctx, uri)
                    ?: if (mime.startsWith("image/")) "clipboard.png" else "clipboard.bin"
                val bytes = ctx.contentResolver.openInputStream(uri)?.use { stream ->
                    val data = stream.readBytes()
                    if (data.size <= MAX_MEDIA_BYTES) data else null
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

    fun writeMedia(ctx: Context, filename: String, bytes: ByteArray): Boolean {
        if (bytes.isEmpty()) return false
        return try {
            val safeName = FileStorageHelper.sanitizeFilename(filename, "clipboard.png")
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
}
