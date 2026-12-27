package dev.matjeschk.hyprlink

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import java.net.Inet4Address
import java.net.InetAddress
import java.net.NetworkInterface

/**
 * Decides whether the background services may look for the PC at all.
 *
 * They run in local networks: Wi-Fi, a cable or the phone's own hotspot. On mobile data they sleep,
 * unless the user lets them always run ([KEY_ALWAYS]), for example for a VPN to the home network.
 */
internal object LinkPolicy {
    const val KEY_ALWAYS = "always_run"

    /** Networks an app cannot see in ConnectivityManager although they have an address. */
    private val NOT_A_HOTSPOT = Regex("^(v4-)?(rmnet|ccmni|wwan|pdp|seth|ppp|ipsec|tun|dummy).*")

    /** The network the phone uses right now. [local] stays true for a VPN on top of Wi-Fi. */
    data class Net(val id: Long, val local: Boolean)

    fun describe(network: Network, caps: NetworkCapabilities) = Net(
        id = network.networkHandle,
        local = caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) ||
            caps.hasTransport(NetworkCapabilities.TRANSPORT_BLUETOOTH),
    )

    fun allows(net: Net?, hotspot: Boolean, always: Boolean): Boolean =
        hotspot || net?.local == true || (always && net != null)

    /** Pause after the [failures]th try in a row: quick at first, at most every ten minutes later. */
    fun retryDelayMs(failures: Int): Long = (3_000L shl failures.coerceIn(0, 8)).coerceAtMost(600_000L)

    /** An interface with a private address that belongs to no network of the phone: its own hotspot. */
    fun hasHotspot(addresses: Map<String, List<InetAddress>>, networks: Set<String>): Boolean =
        addresses.any { (name, ips) ->
            name !in networks && !NOT_A_HOTSPOT.matches(name) && ips.any { it is Inet4Address && it.isSiteLocalAddress }
        }

    fun mayTry(ctx: Context): Boolean {
        val cm = ctx.getSystemService(ConnectivityManager::class.java) ?: return true
        val net = cm.activeNetwork?.let { n -> cm.getNetworkCapabilities(n)?.let { describe(n, it) } }
        if (net?.local == true) return true
        return allows(net, hotspotIsOn(cm), isAlways(ctx))
    }

    private fun hotspotIsOn(cm: ConnectivityManager): Boolean = try {
        @Suppress("DEPRECATION") // The callback API would need a listener just for this one look.
        val networks = cm.allNetworks.mapNotNull { cm.getLinkProperties(it)?.interfaceName }.toSet()
        val addresses = NetworkInterface.getNetworkInterfaces().asSequence()
            .filter { it.isUp && !it.isLoopback }
            .associate { it.name to it.inetAddresses.toList() }
        hasHotspot(addresses, networks)
    } catch (_: Exception) {
        false
    }

    fun isAlways(ctx: Context): Boolean =
        ctx.getSharedPreferences(DesktopMediaService.PREFS, Context.MODE_PRIVATE).getBoolean(KEY_ALWAYS, false)

    fun setAlways(ctx: Context, enabled: Boolean) {
        ctx.getSharedPreferences(DesktopMediaService.PREFS, Context.MODE_PRIVATE).edit()
            .putBoolean(KEY_ALWAYS, enabled)
            .apply()
    }
}
