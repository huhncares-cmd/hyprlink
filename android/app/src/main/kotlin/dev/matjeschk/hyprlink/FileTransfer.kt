package dev.matjeschk.hyprlink

import org.json.JSONObject
import java.io.FilterOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.HttpURLConnection
import java.net.URLEncoder
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.security.cert.CertificateException
import java.util.Base64

/**
 * One file on its way between phone and PC. It moves piece by piece, so its size does not matter, and
 * after a broken connection it goes on where it stopped.
 */
internal class FileTransfer(
    private val http: BridgeHttp,
    private val language: String = "",
    private val pause: (Long) -> Unit = { Thread.sleep(it) },
    private val onProgress: (done: Long, total: Long) -> Unit = { _, _ -> },
) {
    /** The file on this phone cannot be read or written. The connection is fine. */
    class StorageError(cause: Throwable? = null) : Exception(cause)

    /** PCs up to 3.3 take a file only in one piece of limited size. */
    class TooLarge : Exception()

    class Cancelled : Exception()

    @Volatile
    private var cancelled = false

    @Volatile
    private var connection: HttpURLConnection? = null

    private var moved = 0L

    fun cancel() {
        cancelled = true
        runCatching { connection?.disconnect() }
    }

    /** Writes the file at [path] of the PC to [out] and returns its size. */
    fun download(path: String, out: FileChannel): Long {
        var version = ""
        return persist {
            val have = if (version.isEmpty()) 0L else out.position()
            val headers = if (have > 0) mapOf("Range" to "bytes=$have-", "If-Range" to version) else emptyMap()
            connect(path, headers) { conn ->
                val code = conn.responseCode
                if (code != 200 && code != 206) throw http.errorOf(conn, code)
                val start = if (code == 206) have else 0L
                storage { out.truncate(start).position(start) }
                version = conn.getHeaderField("ETag").orEmpty()
                val left = conn.contentLengthLong
                val total = if (left < 0) -1L else start + left
                val done = conn.inputStream.use { copy(it, start, total) { buf, n -> storage { out.writeFully(buf, n) } } }
                if (total >= 0 && done != total) throw IOException("connection ended early")
                done
            }
        }
    }

    /**
     * Sends [size] bytes of [source]. [id] names this upload on the PC, the same one continues it.
     * The PC announces several files once: [count] is 0 for all but the last one.
     */
    fun upload(id: String, name: String, size: Long, open: Boolean, count: Int, source: () -> InputStream): JSONObject {
        val base = "$STREAM?id=$id&size=$size"
        return persist {
            val state = JSONObject(connect(base) { http.textOf(it) })
            val offset = state.getLong("offset")
            if (state.has("filename")) {
                state
            } else {
                val query = "&offset=$offset&count=$count&open=${if (open) 1 else 0}&name=${URLEncoder.encode(name, "UTF-8")}"
                JSONObject(
                    connect(base + query) { conn ->
                        conn.requestMethod = "POST"
                        conn.doOutput = true
                        conn.setRequestProperty("Content-Type", "application/octet-stream")
                        conn.setFixedLengthStreamingMode(size - offset)
                        conn.outputStream.use { send(source, it, offset, size) }
                        // Something was lost on the way: the PC says what it has at the next attempt.
                        if (conn.responseCode == 409) throw IOException("incomplete")
                        http.textOf(conn)
                    }
                )
            }
        }
    }

    /** The way for PCs up to 3.3: Base64 inside JSON. It is not repeated, the PC would save the file twice. */
    fun uploadInOnePiece(name: String, size: Long, open: Boolean, source: () -> InputStream): JSONObject {
        if (size > OLD_PC_LIMIT) throw TooLarge()
        val head = JSONObject().put("filename", name).put("open_on_desktop", open).toString().removeSuffix("}") + ",\"data_base64\":\""
        val headBytes = head.toByteArray()
        val tail = "\"}".toByteArray()
        try {
            return JSONObject(
                connect(SHARE) { conn ->
                    conn.requestMethod = "POST"
                    conn.doOutput = true
                    conn.setRequestProperty("Content-Type", "application/json; charset=utf-8")
                    conn.setFixedLengthStreamingMode(headBytes.size + (size + 2) / 3 * 4 + tail.size)
                    conn.outputStream.use { out ->
                        out.write(headBytes)
                        val open64 = object : FilterOutputStream(out) {
                            override fun write(b: ByteArray, off: Int, len: Int) = out.write(b, off, len)
                            override fun close() = Unit
                        }
                        Base64.getEncoder().wrap(open64).use { send(source, it, 0, size) }
                        out.write(tail)
                    }
                    http.textOf(conn)
                }
            )
        } catch (e: IOException) {
            throw if (cancelled) Cancelled() else e
        }
    }

    private fun send(source: () -> InputStream, out: OutputStream, offset: Long, size: Long) {
        storage(source).use { input ->
            var skipped = 0L
            while (skipped < offset) {
                val n = storage { input.skip(offset - skipped) }
                if (n > 0) {
                    skipped += n
                } else {
                    if (storage { input.read() } < 0) throw StorageError()
                    skipped++
                }
            }
            val limited = object : InputStream() {
                private var left = size - offset
                override fun read(): Int = throw UnsupportedOperationException()
                override fun read(b: ByteArray, off: Int, len: Int): Int {
                    if (left == 0L) return -1
                    val n = storage { input.read(b, off, minOf(left, len.toLong()).toInt()) }
                    if (n < 0) throw StorageError() // shorter than announced
                    left -= n
                    return n
                }
            }
            copy(limited, offset, size) { buf, n -> out.write(buf, 0, n) }
        }
    }

    private fun copy(input: InputStream, start: Long, total: Long, write: (ByteArray, Int) -> Unit): Long {
        val buf = ByteArray(64 * 1024)
        var done = start
        onProgress(done, total)
        while (true) {
            if (cancelled) throw Cancelled()
            val n = input.read(buf)
            if (n < 0) break
            write(buf, n)
            done += n
            moved += n
            onProgress(done, total)
        }
        return done
    }

    private fun <T> connect(path: String, headers: Map<String, String> = emptyMap(), use: (HttpURLConnection) -> T): T {
        if (cancelled) throw Cancelled()
        val conn = http.connect(path, headers + mapOf("Accept-Encoding" to "identity", "Accept-Language" to language), TIMEOUT_MS)
        connection = conn
        try {
            return use(conn)
        } finally {
            connection = null
            conn.disconnect()
        }
    }

    /** Repeats [step] while the connection breaks. Every attempt that got further counts as a new start. */
    private fun <T> persist(step: () -> T): T {
        var failures = 0
        while (true) {
            val before = moved
            try {
                return step()
            } catch (e: IOException) {
                if (cancelled) throw Cancelled()
                if (generateSequence<Throwable>(e) { it.cause }.any { it is CertificateException }) throw e // another PC
                failures = if (moved > before) 1 else failures + 1
                if (failures > MAX_FAILURES) throw e
                pause(minOf(1000L shl (failures - 1), 8000L))
            }
        }
    }

    private fun <T> storage(action: () -> T): T = try {
        action()
    } catch (e: IOException) {
        throw StorageError(e)
    } catch (e: SecurityException) { // the other app took its permission back
        throw StorageError(e)
    }

    private fun FileChannel.writeFully(buf: ByteArray, n: Int) {
        val part = ByteBuffer.wrap(buf, 0, n)
        while (part.hasRemaining()) write(part)
    }

    companion object {
        const val OLD_PC_LIMIT = 32L * 1024 * 1024
        const val MAX_FAILURES = 7 // about 40 seconds without any progress
        private const val TIMEOUT_MS = 30_000
        private const val STREAM = "/api/v1/files/stream"
        private const val SHARE = "/api/v1/share"
    }
}
