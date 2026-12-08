package dev.matjeschk.hyprlink

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Build
import android.os.Process
import java.net.HttpURLConnection
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max

/**
 * Streams raw 16-bit stereo PCM desktop audio from hyprlink-desktop (/api/v1/audio/stream)
 * straight into a low-latency Android AudioTrack over the TLS-pinned HTTPS connection.
 */
object DesktopAudioPlayer {
    private val running = AtomicBoolean(false)
    @Volatile private var activeConn: HttpURLConnection? = null
    @Volatile private var worker: Thread? = null

    fun isPlaying(): Boolean = running.get()

    fun start(
        baseUrl: String,
        token: String,
        pinSha256: String,
        shellToken: String,
        rate: Int = 48000,
    ): Boolean {
        stop()
        if (baseUrl.isBlank() || token.isBlank() || shellToken.isBlank()) return false
        running.set(true)
        val sampleRate = rate.coerceIn(16000, 48000)
        val thread = Thread({
            Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
            var track: AudioTrack? = null
            var conn: HttpURLConnection? = null
            try {
                val http = BridgeHttp(baseUrl, token, pinSha256)
                conn = http.openStream(
                    path = "/api/v1/audio/stream?rate=$sampleRate&channels=2",
                    extraHeaders = mapOf("X-Shell-Token" to shellToken),
                    readTimeoutMs = 15000,
                )
                activeConn = conn

                val channelMask = AudioFormat.CHANNEL_OUT_STEREO
                val encoding = AudioFormat.ENCODING_PCM_16BIT
                val minBuf = AudioTrack.getMinBufferSize(sampleRate, channelMask, encoding)
                // ~40 ms buffer for crisp low-latency playback without underruns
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

                val buf = ByteArray(3840) // 20 ms at 48 kHz stereo s16le
                val input = conn.inputStream
                while (running.get()) {
                    val n = input.read(buf)
                    if (n <= 0) break
                    track.write(buf, 0, n, AudioTrack.WRITE_BLOCKING)
                }
            } catch (_: Exception) {
                // Stream closed, network dropped, or stopped by user
            } finally {
                running.set(false)
                activeConn = null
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
        }, "HyprLink-DesktopAudio").apply {
            isDaemon = true
            start()
        }
        worker = thread
        return true
    }

    fun stop() {
        running.set(false)
        val conn = activeConn
        activeConn = null
        try {
            conn?.disconnect()
        } catch (_: Exception) {}
        worker?.interrupt()
        worker = null
    }
}
