package dev.matjeschk.hyprlink

import android.app.Activity
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Handles Flutter calls for the persistent desktop media & clipboard background service. */
class MediaChannelHandler(
    private val activity: Activity,
    private val consumeOpenMedia: () -> Boolean,
) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "dev.matjeschk.hyprlink/media"
        private const val NOTIF_PERMISSION_REQ = 9043
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "consumeOpenMedia" -> result.success(consumeOpenMedia())
            "start" -> {
                val known = (call.argument<List<*>>("known_urls") ?: emptyList<Any?>())
                    .mapNotNull { it?.toString()?.trim() }
                    .filter { it.isNotEmpty() }
                DesktopMediaService.configure(
                    activity,
                    call.argument<String>("base_url").orEmpty(),
                    call.argument<String>("token").orEmpty(),
                    call.argument<String>("pin").orEmpty(),
                    call.argument<String>("host").orEmpty(),
                    known,
                    call.argument<String>("slot").orEmpty(),
                )
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                    activity.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                ) {
                    activity.requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), NOTIF_PERMISSION_REQ)
                }
                if (DesktopMediaService.isEnabled(activity)) DesktopMediaService.start(activity)
                result.success(null)
            }
            "stop" -> {
                DesktopMediaService.setVaultToken("")
                PhoneNotificationListener.setVaultToken(activity, "")
                DesktopMediaService.stop(activity, call.argument<Boolean>("forget") == true)
                result.success(null)
            }
            "setVaultToken" -> {
                val vtok = call.argument<String>("vault_token").orEmpty().trim()
                DesktopMediaService.setVaultToken(vtok)
                PhoneNotificationListener.setVaultToken(activity, vtok)
                if (vtok.isEmpty()) FileStorageHelper.clearPrivateCaches(activity)
                result.success(null)
            }
            "setEnabled" -> {
                val enabled = call.argument<Boolean>("enabled") == true
                DesktopMediaService.setEnabled(activity, enabled)
                if (enabled) DesktopMediaService.start(activity) else DesktopMediaService.stop(activity, false)
                result.success(null)
            }
            "isEnabled" -> result.success(DesktopMediaService.isEnabled(activity))
            "setAlwaysRun" -> {
                LinkPolicy.setAlways(activity, call.argument<Boolean>("enabled") == true)
                // Starting the running service again only wakes it up, so it looks at the new rule.
                if (DesktopMediaService.isEnabled(activity) && DesktopMediaService.hasToken(activity)) DesktopMediaService.start(activity)
                result.success(null)
            }
            "appHasToAsk" -> result.success(DesktopMediaService.appHasToAsk(activity))
            "isAlwaysRun" -> result.success(LinkPolicy.isAlways(activity))
            else -> result.notImplemented()
        }
    }
}
