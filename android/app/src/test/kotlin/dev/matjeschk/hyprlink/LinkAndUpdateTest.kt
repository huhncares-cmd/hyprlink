package dev.matjeschk.hyprlink

import android.content.pm.PackageInstaller
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.InetAddress

class LinkPolicyTest {
    private val wifi = LinkPolicy.Net(1, local = true, vpn = false)
    private val mobile = LinkPolicy.Net(2, local = false, vpn = false)
    private val mobileVpn = LinkPolicy.Net(3, local = false, vpn = true)
    private val wifiVpn = LinkPolicy.Net(4, local = true, vpn = true)

    private fun allows(net: LinkPolicy.Net?, hotspot: Boolean = false, onMobile: Boolean = true, public: Boolean = false) =
        LinkPolicy.allows(net, hotspot, onMobile, public)

    @Test
    fun plainMobileDataNeverSearches() {
        assertFalse(allows(mobile))
        assertFalse(allows(null))
    }

    @Test
    fun localNetworksAndVpnSearch() {
        assertTrue(allows(wifi))
        assertTrue(allows(wifiVpn))
        assertTrue(allows(mobileVpn))
        assertTrue(allows(mobile, hotspot = true))
        assertTrue(allows(null, hotspot = true))
        assertTrue(allows(mobile, public = true))
    }

    @Test
    fun switchedOffOnMobileOnlyLocalNetworksCount() {
        assertFalse(allows(mobileVpn, onMobile = false))
        assertFalse(allows(mobile, onMobile = false, public = true))
        assertTrue(allows(wifi, onMobile = false))
        assertTrue(allows(wifiVpn, onMobile = false))
        assertTrue(allows(mobile, onMobile = false, hotspot = true))
    }

    @Test
    fun pausesGrowToTenMinutes() {
        assertEquals(listOf(3L, 6L, 12L, 24L, 48L, 96L, 192L, 384L, 600L, 600L), (0..9).map { LinkPolicy.retryDelayMs(it) / 1000 })
        assertEquals(600_000L, LinkPolicy.retryDelayMs(Int.MAX_VALUE))
        assertEquals(3_000L, LinkPolicy.retryDelayMs(-1))
    }

    @Test
    fun publicAddressesAreToldFromLocalOnes() {
        for (local in listOf("https://192.168.1.20:8765", "https://100.80.1.2:8765", "https://[fd00::1]:8765", "https://arch-pc.local:8765", "https://arch-pc:8765", "https://pc.home.arpa:8765", "", "::")) {
            assertFalse(local, LinkPolicy.isPublicAddress(local))
        }
        for (public in listOf("https://pc.example.org:8765", "https://203.0.113.7:8765", "https://[2003:db::1]:8765")) {
            assertTrue(public, LinkPolicy.isPublicAddress(public))
        }
    }

    @Test
    fun onlyAnOwnInterfaceWithAPrivateAddressIsAHotspot() {
        fun ip(s: String) = listOf(InetAddress.getByName(s))
        assertTrue(LinkPolicy.hasHotspot(mapOf("wwan1" to ip("10.113.79.224"), "wlan1" to ip("192.168.43.1")), setOf("wwan1")))
        assertFalse(LinkPolicy.hasHotspot(mapOf("wwan1" to ip("10.113.79.224")), setOf("wwan1")))
        assertFalse(LinkPolicy.hasHotspot(mapOf("rmnet_data2" to ip("10.0.0.4")), emptySet()))
        assertFalse(LinkPolicy.hasHotspot(mapOf("wlan0" to ip("192.168.1.5")), setOf("wlan0")))
        assertFalse(LinkPolicy.hasHotspot(mapOf("v4-wwan1" to ip("192.0.0.4"), "foo0" to ip("fe80::1")), emptySet()))
    }
}

class ReleaseRulesTest {
    private val hash = "dc9114b00af553f6427fe49fe8e5d46ebef80dd6ea30b156917fe02d2e40a7c0"
    private val base = "https://github.com/huhncares-cmd/hyprlink/releases/download"

    private fun asset(name: String, url: String, size: Long = 58_074_181, digest: String? = "sha256:$hash") =
        JSONObject().put("name", name).put("browser_download_url", url).put("size", size).apply { digest?.let { put("digest", it) } }

    private fun release(tag: String = "v3.1.0", asset: JSONObject = asset("hyprlink-v3.1.0.apk", "$base/v3.1.0/hyprlink-v3.1.0.apk")) =
        JSONObject()
            .put("tag_name", tag)
            .put("body", "## HyprLink Android v3.1.0\r\n\r\n- One\r\n- Two\r\n\r\n### Verification\r\n- **APK SHA-256:** `x`\r\n")
            .put("assets", JSONArray().put(asset("hyprlink-v3.1.0.apk.sha256", "$base/v3.1.0/hyprlink-v3.1.0.apk.sha256")).put(asset))

    @Test
    fun readsTheReleaseTheWorkflowPublishes() {
        val r = ReleaseRules.parse(release())!!
        assertEquals("3.1.0", r.version)
        assertEquals(hash, r.sha256)
        assertEquals(58_074_181L, r.size)
        assertEquals("$base/v3.1.0/hyprlink-v3.1.0.apk", r.url)
        assertEquals("- One\n- Two", r.notes)
    }

    @Test
    fun refusesEverythingElse() {
        val good = "$base/v3.1.0/hyprlink-v3.1.0.apk"
        val bad = listOf(
            release().put("draft", true),
            release().put("prerelease", true),
            release(tag = "v3.1.0-rc.1"),
            release(tag = "3.1.0"),
            release(asset = asset("other.apk", good)),
            release(asset = asset("hyprlink-v3.1.0.apk", "https://github.com/someone/else/releases/download/v3.1.0/hyprlink-v3.1.0.apk")),
            release(asset = asset("hyprlink-v3.1.0.apk", good.replace("https", "http"))),
            release(asset = asset("hyprlink-v3.1.0.apk", good, digest = null)),
            release(asset = asset("hyprlink-v3.1.0.apk", good, digest = "sha256:abc")),
            release(asset = asset("hyprlink-v3.1.0.apk", good, size = 0)),
            release(asset = asset("hyprlink-v3.1.0.apk", good, size = 1L shl 40)),
            JSONObject(),
        )
        bad.forEach { assertNull(it.toString(), ReleaseRules.parse(it)) }
    }

    @Test
    fun onlyAHigherVersionIsNewer() {
        assertTrue(ReleaseRules.isNewer("3.0.1", "3.0.0"))
        assertTrue(ReleaseRules.isNewer("3.10.0", "3.9.9"))
        assertFalse(ReleaseRules.isNewer("3.0.0", "3.0.0"))
        assertFalse(ReleaseRules.isNewer("2.9.9", "3.0.0"))
        assertFalse(ReleaseRules.isNewer("3.1.0", ""))
    }

    @Test
    fun checksByItselfOnceADay() {
        val day = 24 * 60 * 60_000L
        assertTrue(ReleaseRules.isDue(day * 100, 0))
        assertTrue(ReleaseRules.isDue(day * 100, day * 99))
        assertFalse(ReleaseRules.isDue(day * 100, day * 99 + 1))
        assertTrue(ReleaseRules.isDue(day * 100, day * 101))
    }

    @Test
    fun appsFromAStoreStartWithoutTheUpdater() {
        val self = "dev.matjeschk.hyprlink"
        fun store(name: String?, source: Int = PackageInstaller.PACKAGE_SOURCE_UNSPECIFIED) = ReleaseRules.isStore(name, source, self)
        for (name in listOf("org.fdroid.fdroid", "org.fdroid.basic", "com.machiav3lli.fdroid", "com.android.vending", "some.unknown.store")) {
            assertTrue(name, store(name))
        }
        assertTrue(store(null, PackageInstaller.PACKAGE_SOURCE_STORE))
        assertFalse(store(null))
        assertFalse(store(self))
        assertFalse(store("com.google.android.packageinstaller"))
        assertFalse(store("com.android.chrome", PackageInstaller.PACKAGE_SOURCE_DOWNLOADED_FILE))
    }

    @Test
    fun copyHashesAndInsistsOnTheAnnouncedSize() {
        val data = ByteArray(200_000) { it.toByte() }
        val out = ByteArrayOutputStream()
        val percents = mutableListOf<Int>()
        val expected = java.security.MessageDigest.getInstance("SHA-256").digest(data).joinToString("") { "%02x".format(it) }
        assertEquals(expected, ReleaseRules.copy(ByteArrayInputStream(data), out, data.size.toLong(), { percents += it }, { false }))
        assertArrayEquals(data, out.toByteArray())
        assertEquals(100, percents.last())
        assertEquals(percents.distinct(), percents)
        assertNull(ReleaseRules.copy(ByteArrayInputStream(data), ByteArrayOutputStream(), data.size.toLong(), {}, { true }))
        for (size in listOf(data.size - 1L, data.size + 1L)) {
            try {
                ReleaseRules.copy(ByteArrayInputStream(data), ByteArrayOutputStream(), size, {}, { false })
                fail("size $size must be refused")
            } catch (_: IOException) {
            }
        }
    }
}
