package dev.matjeschk.hyprlink

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.media.ToneGenerator
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import java.io.IOException

/**
 * Makes a lost phone loud: the alarm sound again and again, also when the phone is on silent, until
 * somebody taps the notification or a minute has passed. Only used on the main thread.
 */
object PhoneRinger {
    private const val CHANNEL = "find_phone"
    private const val NOTIFICATION_ID = 4712
    private const val RING_MS = 60_000L

    /** Without a notification there is nothing to stop it with. */
    private const val SHORT_RING_MS = 15_000L

    private val alarm by lazy {
        AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ALARM)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
    }
    private val main by lazy { Handler(Looper.getMainLooper()) }
    private var stopNow: (() -> Unit)? = null
    private var timeout: Runnable? = null

    fun start(context: Context) {
        val ctx = context.applicationContext
        stop()
        val audio = ctx.getSystemService(AudioManager::class.java)
        val before = audio.getStreamVolume(AudioManager.STREAM_ALARM)
        val loud = loudEnough(before, audio.getStreamMaxVolume(AudioManager.STREAM_ALARM))
        if (loud != before) runCatching { audio.setStreamVolume(AudioManager.STREAM_ALARM, loud, 0) }

        val silence = play(ctx)
        val vibrator = ctx.getSystemService(Vibrator::class.java)
        @Suppress("DEPRECATION") // Its successor only exists since Android 13.
        runCatching { vibrator?.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 700, 500), 0), alarm) }

        val notifications = ctx.getSystemService(NotificationManager::class.java)
        val shown = notifications.areNotificationsEnabled()
        runCatching { notifications.notify(NOTIFICATION_ID, notification(ctx, notifications)) }

        stopNow = {
            silence()
            runCatching { vibrator?.cancel() }
            notifications.cancel(NOTIFICATION_ID)
            // Somebody who changed the volume meanwhile meant it.
            if (loud != before && audio.getStreamVolume(AudioManager.STREAM_ALARM) == loud) {
                runCatching { audio.setStreamVolume(AudioManager.STREAM_ALARM, before, 0) }
            }
        }
        timeout = Runnable { stop() }.also { main.postDelayed(it, if (shown) RING_MS else SHORT_RING_MS) }
    }

    fun stop() {
        timeout?.let(main::removeCallbacks)
        timeout = null
        stopNow?.invoke()
        stopNow = null
    }

    /** At least three quarters of the loudest alarm. A louder setting stays. */
    internal fun loudEnough(now: Int, max: Int): Int = maxOf(now, (max * 3 + 3) / 4)

    /** Starts the sound and returns how to end it. */
    private fun play(ctx: Context): () -> Unit {
        for (type in listOf(RingtoneManager.TYPE_ALARM, RingtoneManager.TYPE_RINGTONE, RingtoneManager.TYPE_NOTIFICATION)) {
            val uris = listOf(runCatching { RingtoneManager.getActualDefaultRingtoneUri(ctx, type) }.getOrNull(), RingtoneManager.getDefaultUri(type))
            val player = uris.filterNotNull().firstNotNullOfOrNull { looping(ctx, it) } ?: continue
            return { runCatching { player.stop() }; player.release() }
        }
        // A phone without any sound file, or one that this app may not read.
        val tone = runCatching { ToneGenerator(AudioManager.STREAM_ALARM, ToneGenerator.MAX_VOLUME) }.getOrNull() ?: return {}
        tone.startTone(ToneGenerator.TONE_SUP_RINGTONE, RING_MS.toInt())
        return { tone.release() }
    }

    private fun looping(ctx: Context, uri: Uri): MediaPlayer? {
        val player = MediaPlayer()
        try {
            player.setAudioAttributes(alarm)
            player.setDataSource(ctx, uri)
            player.isLooping = true
            player.prepare()
            player.start()
            return player
        } catch (_: IOException) {
        } catch (_: RuntimeException) {
        }
        player.release()
        return null
    }

    private fun notification(ctx: Context, notifications: NotificationManager): Notification {
        notifications.createNotificationChannel(
            NotificationChannel(CHANNEL, ctx.getString(R.string.channel_find), NotificationManager.IMPORTANCE_HIGH).apply {
                description = ctx.getString(R.string.channel_find_text)
                setSound(null, null) // The alarm itself is played here, so it can be stopped.
                enableVibration(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            },
        )
        val stop = PendingIntent.getBroadcast(ctx, 0, Intent(ctx, StopRingReceiver::class.java), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        return Notification.Builder(ctx, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_media)
            .setContentTitle(ctx.getString(R.string.find_title))
            .setContentText(ctx.getString(R.string.find_text))
            .setCategory(Notification.CATEGORY_ALARM)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
            .setContentIntent(stop)
            .setDeleteIntent(stop)
            .addAction(Notification.Action.Builder(Icon.createWithResource(ctx, R.drawable.ic_stat_media), ctx.getString(R.string.find_stop), stop).build())
            .build()
    }
}

/** "Stop" in the notification, a tap on it or swiping it away. */
class StopRingReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = PhoneRinger.stop()
}
