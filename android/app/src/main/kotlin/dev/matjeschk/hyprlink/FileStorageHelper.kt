package dev.matjeschk.hyprlink

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import androidx.core.content.IntentCompat
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.net.URLConnection
import java.nio.channels.FileChannel

/** Shared helpers for filename sanitization, MediaStore downloads, FileProvider previews, and share intents. */
object FileStorageHelper {
    private const val MAX_FILES = 500
    private const val MAX_PREVIEW_BYTES = 200L * 1024 * 1024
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
        for (sub in listOf("hyprlink_open", "hyprlink_clip", "hyprlink_send")) runCatching { emptyFolder(File(ctx.cacheDir, sub)) }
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

    /** What another app shares: text and the addresses of files, which are read only when they are sent. */
    fun parseShareIntent(ctx: Context, intent: Intent?): Map<String, Any?>? {
        val action = intent?.action
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return null
        val uris = runCatching {
            if (action == Intent.ACTION_SEND) {
                listOfNotNull(IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java))
            } else {
                IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, Uri::class.java).orEmpty()
            }
        }.getOrDefault(emptyList())
        val text = intent.getStringExtra(Intent.EXTRA_TEXT).orEmpty()
        val files = describe(ctx, uris)
        if (text.isBlank() && files.isEmpty()) return null
        return mapOf("text" to text, "subject" to intent.getStringExtra(Intent.EXTRA_SUBJECT).orEmpty(), "files" to files)
    }

    /** Name and size for the screen. Our own provider is refused: it would send files of this app. */
    fun describe(ctx: Context, uris: List<Uri>): List<Map<String, Any>> =
        uris.filterNotNull().take(MAX_FILES).filter { isAllowedShareUri(it.scheme, it.authority, ctx.packageName) }.map { uri ->
            val (name, size) = nameAndSize(ctx, uri)
            mapOf("uri" to uri.toString(), "name" to sanitizeFilename(name, "file"), "size" to size)
        }

    /** What the other app says. The size is -1 if it does not know it. */
    fun nameAndSize(ctx: Context, uri: Uri): Pair<String, Long> = runCatching {
        ctx.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { row ->
            if (row.moveToFirst()) row.getString(0)?.let { it to (if (row.isNull(1)) -1L else row.getLong(1)) } else null
        }
    }.getOrNull() ?: (uri.lastPathSegment.orEmpty() to -1L)

    fun openExternally(ctx: Context, uri: Uri, name: String): Boolean = runCatching {
        fun view(type: String) = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, type)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        try {
            ctx.startActivity(view(guessMimeType(name)))
        } catch (_: Exception) {
            ctx.startActivity(Intent.createChooser(view("*/*"), ctx.getString(R.string.open_with)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }.isSuccess

    /** A private copy that other apps may only look at. */
    fun previewFile(ctx: Context, filename: String): File {
        val dir = File(ctx.cacheDir, "hyprlink_open").apply { mkdirs() }
        trim(dir, MAX_PREVIEW_BYTES)
        return File(dir, sanitizeFilename(filename, "hyprlink_file"))
    }

    fun previewUri(ctx: Context, file: File): Uri = FileProvider.getUriForFile(ctx, "${ctx.packageName}.fileprovider", file)

    /** Keeps the newest files up to [maxBytes] in total, and never more than 15. */
    internal fun trim(dir: File, maxBytes: Long) {
        var total = 0L
        dir.listFiles().orEmpty().sortedByDescending { it.lastModified() }.forEachIndexed { index, file ->
            total += file.length()
            if (index >= 15 || total > maxBytes) file.deleteRecursively()
        }
    }

    fun openBytesExternally(ctx: Context, filename: String, bytes: ByteArray): Boolean = runCatching {
        val file = previewFile(ctx, filename).apply { writeBytes(bytes) }
        openExternally(ctx, previewUri(ctx, file), file.name)
    }.getOrDefault(false)

    class SavedFile(val uri: Uri, val path: String)

    /** Creates a file in Downloads/HyprLink. Other apps see it once [write] is through; if it fails, nothing stays. */
    fun saveToDownloads(ctx: Context, filename: String, write: (FileChannel) -> Unit): SavedFile {
        val name = sanitizeFilename(filename, "hyprlink_download.bin")
        val resolver = ctx.contentResolver
        fun create(title: String): Uri? = runCatching {
            resolver.insert(
                MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                ContentValues().apply {
                    put(MediaStore.Downloads.DISPLAY_NAME, title)
                    put(MediaStore.Downloads.MIME_TYPE, URLConnection.guessContentTypeFromName(title) ?: "application/octet-stream")
                    put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/HyprLink")
                    put(MediaStore.Downloads.IS_PENDING, 1)
                },
            )
        }.getOrNull()
        val uri = create(name) ?: create(timestampedFilename(name)) ?: throw FileTransfer.StorageError()
        try {
            val target = resolver.openFileDescriptor(uri, "rw") ?: throw FileTransfer.StorageError()
            target.use { FileOutputStream(it.fileDescriptor).channel.use(write) }
            resolver.update(uri, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null)
        } catch (e: Exception) {
            runCatching { resolver.delete(uri, null, null) }
            throw e
        }
        // Android adds a number if the name is taken.
        val shown = resolver.query(uri, arrayOf(MediaStore.Downloads.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
        return SavedFile(uri, "Downloads/HyprLink/${shown ?: name}")
    }
}
