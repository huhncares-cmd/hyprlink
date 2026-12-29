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
    private val wifi = LinkPolicy.Net(1, local = true)
    private val mobile = LinkPolicy.Net(2, local = false)

    @Test
    fun runsOnlyInLocalNetworksByDefault() {
        assertTrue(LinkPolicy.allows(wifi, hotspot = false, always = false))
        assertTrue(LinkPolicy.allows(mobile, hotspot = true, always = false))
        assertTrue(LinkPolicy.allows(null, hotspot = true, always = false))
        assertFalse(LinkPolicy.allows(mobile, hotspot = false, always = false))
        assertFalse(LinkPolicy.allows(null, hotspot = false, always = false))
    }

    @Test
    fun alwaysMeansEveryNetwork() {
        assertTrue(LinkPolicy.allows(wifi, hotspot = false, always = true))
        assertTrue(LinkPolicy.allows(mobile, hotspot = false, always = true))
        assertFalse(LinkPolicy.allows(null, hotspot = false, always = true)) // offline
    }

    @Test
    fun pausesGrowToTenMinutes() {
        assertEquals(listOf(3L, 6L, 12L, 24L, 48L, 96L, 192L, 384L, 600L, 600L), (0..9).map { LinkPolicy.retryDelayMs(it) / 1000 })
        assertEquals(600_000L, LinkPolicy.retryDelayMs(Int.MAX_VALUE))
        assertEquals(3_000L, LinkPolicy.retryDelayMs(-1))
    }

    @Test
    fun waitsLongerWhileTheScreenIsOff() {
        assertEquals(110, DesktopMediaService.waitSeconds(reportsPushes = true, screenOn = false))
        assertEquals(25, DesktopMediaService.waitSeconds(reportsPushes = true, screenOn = true))
        assertEquals(25, DesktopMediaService.waitSeconds(reportsPushes = false, screenOn = false))
    }

    @Test
    fun aLostPhoneIsLoudButNeverQuieterThanBefore() {
        assertEquals(12, PhoneRinger.loudEnough(0, 15))
        assertEquals(6, PhoneRinger.loudEnough(1, 7))
        assertEquals(7, PhoneRinger.loudEnough(7, 7))
        assertEquals(1, PhoneRinger.loudEnough(0, 1))
    }

    @Test
    fun aClientIsKeptWhileNothingChanged() {
        val client = BridgeHttp("https://10.0.0.2:8765", "token", "AA")
        assertTrue(client.fits("https://10.0.0.2:8765", "token", "AA"))
        assertFalse(client.fits("https://10.0.0.3:8765", "token", "AA"))
        assertFalse(client.fits("https://10.0.0.2:8765", "new", "AA"))
        assertFalse(client.fits("https://10.0.0.2:8765", "token", "BB"))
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
    fun germanNotesForGermanPhones() {
        val both = release().apply { put("body", getString("body") + "\r\n### Deutsch\r\n- Eins\r\n- Zwei\r\n") }
        assertEquals("- Eins\n- Zwei", ReleaseRules.parse(both, "de")!!.notes)
        assertEquals("- One\n- Two", ReleaseRules.parse(both, "en")!!.notes)
        assertEquals("- One\n- Two", ReleaseRules.parse(release(), "de")!!.notes)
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
