package dev.matjeschk.hyprlink

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Build
import android.os.Process
import java.net.HttpURLConnection
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.max

/**
 * Streams raw 16-bit stereo PCM desktop audio from hyprlink-desktop (/api/v1/audio/stream)
 * straight into a low-latency Android AudioTrack over the TLS-pinned HTTPS connection.
 */
object DesktopAudioPlayer {
    private class AudioSession(val id: Long) {
        val active = AtomicBoolean(true)
        @Volatile var conn: HttpURLConnection? = null
        @Volatile var thread: Thread? = null

        fun cancel() {
            active.set(false)
            val c = conn
            conn = null
            try {
                c?.disconnect()
            } catch (_: Exception) {}
            thread?.interrupt()
        }
    }

    private val seq = AtomicLong(0L)
    private val currentSession = AtomicReference<AudioSession?>(null)

    fun isPlaying(): Boolean = currentSession.get()?.active?.get() == true

    /**
     * Starts a new desktop audio stream without holding a global monitor across network I/O,
     * so [stop] on the main UI thread never blocks waiting for connection setup.
     */
    fun start(
        baseUrl: String,
        token: String,
        pinSha256: String,
        shellToken: String,
        rate: Int = 48000,
    ): Boolean {
        stop()
        if (!BridgeHttp.isValidPinnedHttpsUrl(baseUrl, pinSha256) || token.isBlank()) return false

        val session = AudioSession(seq.incrementAndGet())
        val prev = currentSession.getAndSet(session)
        prev?.cancel()

        val sampleRate = clampSampleRate(rate)
        val readyLatch = CountDownLatch(1)
        val connected = AtomicBoolean(false)

        val thread = Thread({
            Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
            var track: AudioTrack? = null
            var conn: HttpURLConnection? = null
            try {
                if (!session.active.get()) return@Thread
                val http = BridgeHttp(baseUrl, token, pinSha256, vaultToken = shellToken)
                conn = http.openStream(
                    path = "/api/v1/audio/stream?rate=$sampleRate&channels=2",
                    readTimeoutMs = 15000,
                )
                session.conn = conn
                if (!session.active.get()) return@Thread
                connected.set(true)
                readyLatch.countDown()

                val channelMask = AudioFormat.CHANNEL_OUT_STEREO
                val encoding = AudioFormat.ENCODING_PCM_16BIT
                val minBuf = AudioTrack.getMinBufferSize(sampleRate, channelMask, encoding)
                val bufSize = max(minBuf, (sampleRate * 4) / 25)

                val builder = AudioTrack.Builder()
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                            .build()
                    )
                    .setAudioFormat(
                        AudioFormat.Builder()
                            .setEncoding(encoding)
                            .setSampleRate(sampleRate)
                            .setChannelMask(channelMask)
                            .build()
                    )
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .setBufferSizeInBytes(bufSize)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    builder.setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
                }
                track = builder.build()
                track.play()

                val out = track
                pumpFrames(conn.inputStream, { session.active.get() }) { b, len ->
                    out.write(b, 0, len, AudioTrack.WRITE_BLOCKING)
                }
            } catch (_: Exception) {
                readyLatch.countDown()
            } finally {
                readyLatch.countDown()
                session.active.set(false)
                currentSession.compareAndSet(session, null)
                try {
                    conn?.disconnect()
                } catch (_: Exception) {}
                try {
                    track?.pause()
                    track?.flush()
                    track?.stop()
                    track?.release()
                } catch (_: Exception) {}
            }
        }, "HyprLink-DesktopAudio-${session.id}").apply {
            isDaemon = true
        }
        session.thread = thread
        thread.start()

        val signaled = try {
            readyLatch.await(3000, TimeUnit.MILLISECONDS)
        } catch (_: InterruptedException) {
            false
        }
        if (!signaled || !connected.get() || !session.active.get()) {
            session.cancel()
            currentSession.compareAndSet(session, null)
            return false
        }
        return true
    }

    fun stop() {
        currentSession.getAndSet(null)?.cancel()
    }

    internal fun clampSampleRate(rate: Int): Int = rate.coerceIn(16000, 48000)

    /**
     * Copies PCM from [input] to [write] in whole 16-bit stereo frames (4 bytes). TCP reads can end
     * mid-frame; the unaligned tail is carried into the next read so channels never swap or click.
     */
    internal fun pumpFrames(
        input: java.io.InputStream,
        active: () -> Boolean,
        bufSize: Int = 3844,
        write: (ByteArray, Int) -> Unit,
    ) {
        val buf = ByteArray(bufSize)
        var carry = 0
        while (active()) {
            val n = input.read(buf, carry, buf.size - carry)
            if (n <= 0) break
            val total = carry + n
            val aligned = total and 3.inv()
            if (aligned > 0) write(buf, aligned)
            carry = total - aligned
            if (carry > 0) System.arraycopy(buf, aligned, buf, 0, carry)
        }
    }
}
