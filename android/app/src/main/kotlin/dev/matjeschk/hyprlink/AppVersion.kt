package dev.matjeschk.hyprlink

import android.content.Context
import android.os.Build

/** The installed versionName (x.y.z), reported to the desktop for its compatibility check. */
internal object AppVersion {
    @Volatile private var cached: String? = null

    private val STRICT = Regex("^\\d{1,4}\\.\\d{1,4}\\.\\d{1,4}$")

    fun name(ctx: Context): String {
        cached?.let { return it }
        val raw = try {
            val pm = ctx.packageManager
            val pi = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getPackageInfo(ctx.packageName, android.content.pm.PackageManager.PackageInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageInfo(ctx.packageName, 0)
            }
            pi.versionName.orEmpty()
        } catch (_: Exception) {
            ""
        }
        return sanitize(raw).also { cached = it }
    }

    /** Only a plain x.y.z leaves the phone; anything else (e.g. "-debug" suffixes) is cut or dropped. */
    fun sanitize(raw: String): String {
        val core = raw.trim().substringBefore('-').substringBefore('+')
        return if (STRICT.matches(core)) core else ""
    }
}
