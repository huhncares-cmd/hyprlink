package dev.matjeschk.hyprlink

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

/** Runs the transfers that lib/services/transfers.dart asks for and tells it how far they are. */
class TransferChannel(context: Context, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val ctx = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, CHANNEL).apply { setMethodCallHandler(this@TransferChannel) }
    private val running = ConcurrentHashMap<String, FileTransfer>()
    private val executor = Executors.newCachedThreadPool { r -> Thread(r, "HyprLink-Transfer").apply { isDaemon = true } }

    fun close() {
        channel.setMethodCallHandler(null)
        running.values.forEach { it.cancel() }
        executor.shutdown()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id").orEmpty()
        val name = call.argument<String>("name").orEmpty()
        when (call.method) {
            "cancel" -> result.success(running[id]?.cancel() != null)
            "open" -> result.success(FileStorageHelper.openExternally(ctx, Uri.parse(call.argument<String>("uri").orEmpty()), name))
            "upload" -> run(call, id, result) { upload(call, it, id, name) }
            "download" -> run(call, id, result) { download(call, it, name) }
            else -> result.notImplemented()
        }
    }

    private fun run(call: MethodCall, id: String, result: MethodChannel.Result, work: (FileTransfer) -> Any?) {
        var told = 0L
        val transfer = FileTransfer(
            BridgeHttp(
                baseUrl = call.argument<String>("base_url").orEmpty(),
                token = call.argument<String>("token").orEmpty(),
                pinSha256 = call.argument<String>("pin").orEmpty(),
                vaultToken = call.argument<String>("shell_token").orEmpty(),
            ),
            call.argument<String>("language").orEmpty(),
        ) { done, total ->
            val now = SystemClock.elapsedRealtime()
            if (now - told >= PROGRESS_MS || done == total) {
                told = now
                main.post { runCatching { channel.invokeMethod("progress", mapOf("id" to id, "done" to done, "total" to total)) } }
            }
        }
        running[id] = transfer
        executor.execute {
            val answer: MethodChannel.Result.() -> Unit = try {
                val value = work(transfer)
                ({ success(value) })
            } catch (_: FileTransfer.Cancelled) {
                ({ error("CANCELLED", null, null) })
            } catch (_: FileTransfer.TooLarge) {
                ({ error("TOO_LARGE", null, null) })
            } catch (_: FileTransfer.StorageError) {
                ({ error("STORAGE", null, null) })
            } catch (e: BridgeHttp.HttpError) {
                ({ error(if (e.requiresVault) "VAULT" else "HTTP", e.body?.optString("error"), e.code) })
            } catch (_: IOException) {
                ({ error("OFFLINE", null, null) })
            } catch (e: Exception) {
                ({ error("FAILED", e.message, null) })
            }
            running.remove(id, transfer)
            main.post { runCatching { result.answer() } }
        }
    }

    private fun upload(call: MethodCall, transfer: FileTransfer, id: String, name: String): String {
        val uri = Uri.parse(call.argument<String>("uri").orEmpty())
        if (!FileStorageHelper.isAllowedShareUri(uri.scheme, uri.authority, ctx.packageName)) throw FileTransfer.StorageError()
        val stream = call.argument<Boolean>("stream") == true
        val open = call.argument<Boolean>("open") == true
        return withSource(uri, id) { size, source ->
            val res = if (stream) {
                transfer.upload(id, name, size, open, call.argument<Int>("count") ?: 1, source)
            } else {
                transfer.uploadInOnePiece(name, size, open, source)
            }
            res.optString("filename", name)
        }
    }

    /** The PC wants to know the exact size first. Apps that create a file while it is read do not know it. */
    private fun <T> withSource(uri: Uri, id: String, use: (Long, () -> InputStream) -> T): T {
        fun open() = ctx.contentResolver.openInputStream(uri) ?: throw FileTransfer.StorageError()
        val size = try {
            ctx.contentResolver.openAssetFileDescriptor(uri, "r")?.use { it.length } ?: -1L
        } catch (e: Exception) {
            throw FileTransfer.StorageError(e)
        }
        if (size >= 0) return use(size, ::open)
        val copy = File(File(ctx.cacheDir, "hyprlink_send").apply { mkdirs() }, FileStorageHelper.sanitizeFilename(id, "file"))
        try {
            try {
                open().use { input -> FileOutputStream(copy).use { input.copyTo(it) } }
            } catch (e: Exception) {
                throw FileTransfer.StorageError(e)
            }
            return use(copy.length()) { copy.inputStream() }
        } finally {
            copy.delete()
        }
    }

    private fun download(call: MethodCall, transfer: FileTransfer, name: String): Map<String, String> {
        val path = call.argument<String>("path").orEmpty()
        if (call.argument<Boolean>("preview") != true) {
            val saved = FileStorageHelper.saveToDownloads(ctx, name) { transfer.download(path, it) }
            return mapOf("uri" to saved.uri.toString(), "path" to saved.path)
        }
        val file = FileStorageHelper.previewFile(ctx, name)
        try {
            FileOutputStream(file).channel.use { transfer.download(path, it) }
        } catch (e: Exception) {
            file.delete()
            throw e
        }
        return mapOf("uri" to FileStorageHelper.previewUri(ctx, file).toString(), "path" to "")
    }

    companion object {
        const val CHANNEL = "dev.matjeschk.hyprlink/transfer"
        private const val PROGRESS_MS = 200L
    }
}
