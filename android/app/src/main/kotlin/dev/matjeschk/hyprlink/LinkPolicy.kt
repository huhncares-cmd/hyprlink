package dev.matjeschk.hyprlink

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import java.net.Inet4Address
import java.net.InetAddress
import java.net.NetworkInterface
import java.net.URI

/**
 * Decides whether the background services may look for the PC at all.
 *
 * The PC sits in a local network. On plain mobile data nobody answers there, so the services sleep
 * instead of trying every address again and again. Wi-Fi, a cable, the phone's own hotspot or a VPN
 * can reach it; the user can limit this to local networks ([KEY_ON_MOBILE] off).
 */
internal object LinkPolicy {
    const val KEY_ON_MOBILE = "sync_on_mobile"

    /** Networks an app cannot see in ConnectivityManager although they have an address. */
    private val NOT_A_HOTSPOT = Regex("^(v4-)?(rmnet|ccmni|wwan|pdp|seth|ppp|ipsec|tun|dummy).*")
    private val LOCAL_NAMES = listOf(".local", ".lan", ".internal", ".home.arpa")

    /** The network the phone uses right now. [local] stays true for a VPN on top of Wi-Fi. */
    data class Net(val id: Long, val local: Boolean, val vpn: Boolean)

    fun describe(network: Network, caps: NetworkCapabilities) = Net(
        id = network.networkHandle,
        local = caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) ||
            caps.hasTransport(NetworkCapabilities.TRANSPORT_BLUETOOTH),
        vpn = caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN),
    )

    fun allows(net: Net?, hotspot: Boolean, onMobile: Boolean, publicAddress: Boolean): Boolean = when {
        hotspot || net?.local == true -> true
        net == null || !onMobile -> false
        else -> net.vpn || publicAddress
    }

    /** Pause after the [failures]th try in a row: quick at first, at most every ten minutes later. */
    fun retryDelayMs(failures: Int): Long = (3_000L shl failures.coerceIn(0, 8)).coerceAtMost(600_000L)

    /** True for an address that can be reached from anywhere, e.g. a DynDNS name of the PC. */
    fun isPublicAddress(url: String): Boolean {
        val host = try {
            URI(url.trim()).host.orEmpty().trim('[', ']').lowercase()
        } catch (_: Exception) {
            ""
        }
        if (host.isEmpty()) return false
        val isIp = host.contains(':') || host.all { it.isDigit() || it == '.' }
        if (isIp) return !DesktopMediaService.isAllowedLanIp(host)
        return host.contains('.') && LOCAL_NAMES.none { host.endsWith(it) }
    }

    /** An interface with a private address that belongs to no network of the phone: its own hotspot. */
    fun hasHotspot(addresses: Map<String, List<InetAddress>>, networks: Set<String>): Boolean =
        addresses.any { (name, ips) ->
            name !in networks && !NOT_A_HOTSPOT.matches(name) && ips.any { it is Inet4Address && it.isSiteLocalAddress }
        }

    fun mayTry(ctx: Context): Boolean {
        val cm = ctx.getSystemService(ConnectivityManager::class.java) ?: return true
        val net = cm.activeNetwork?.let { n -> cm.getNetworkCapabilities(n)?.let { describe(n, it) } }
        if (net?.local == true) return true
        val prefs = ctx.getSharedPreferences(DesktopMediaService.PREFS, Context.MODE_PRIVATE)
        val urls = prefs.getString(DesktopMediaService.KEY_KNOWN_URLS, "").orEmpty().split("\n") +
            prefs.getString(DesktopMediaService.KEY_BASE_URL, "").orEmpty()
        return allows(net, hotspotIsOn(cm), isOnMobile(ctx), urls.any(::isPublicAddress))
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

    fun isOnMobile(ctx: Context): Boolean =
        ctx.getSharedPreferences(DesktopMediaService.PREFS, Context.MODE_PRIVATE).getBoolean(KEY_ON_MOBILE, true)

    fun setOnMobile(ctx: Context, enabled: Boolean) {
        ctx.getSharedPreferences(DesktopMediaService.PREFS, Context.MODE_PRIVATE).edit()
            .putBoolean(KEY_ON_MOBILE, enabled)
            .apply()
    }
}
