package dev.matjeschk.hyprlink

import android.app.Notification
import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream

class SecurityUnitTest {

    @Test
    fun bridgeHttp_enforcesHttpsAndNonEmptyPin() {
        assertTrue(BridgeHttp.isValidPinnedHttpsUrl("https://192.168.1.10:8765", "AA:BB:CC"))
        assertTrue(BridgeHttp.isValidPinnedHttpsUrl("https://[fd00::1]:8765/", "AA:BB:CC"))
        assertFalse(BridgeHttp.isValidPinnedHttpsUrl("http://192.168.1.10:8765", "AA:BB:CC"))
        assertFalse(BridgeHttp.isValidPinnedHttpsUrl("https://192.168.1.10:8765", ""))
        assertFalse(BridgeHttp.isValidPinnedHttpsUrl("https://192.168.1.10:8765", "   "))
        assertFalse(BridgeHttp.isValidPinnedHttpsUrl("https://user:pass@192.168.1.10:8765", "AA:BB:CC"))
        assertFalse(BridgeHttp.isValidPinnedHttpsUrl("https://192.168.1.10:8765/prefix", "AA:BB:CC"))
        assertFalse(BridgeHttp.isValidPinnedHttpsUrl("https://192.168.1.10:8765?q=1", "AA:BB:CC"))
        assertFalse(BridgeHttp.isValidPinnedHttpsUrl("not-a-url", "AA:BB:CC"))
    }

    @Test
    fun fileStorageHelper_validatesShareUrisAndBoundsReads() {
        val pkg = "dev.matjeschk.hyprlink"
        assertTrue(FileStorageHelper.isAllowedShareUri("content", "com.android.providers.downloads", pkg))
        assertFalse(FileStorageHelper.isAllowedShareUri("file", "com.android.providers.downloads", pkg))
        assertFalse(FileStorageHelper.isAllowedShareUri("content", "$pkg.fileprovider", pkg))
        assertFalse(FileStorageHelper.isAllowedShareUri("content", "$pkg.internal", pkg))
        assertFalse(FileStorageHelper.isAllowedShareUri("content", "", pkg))

        assertEquals("report.pdf", FileStorageHelper.sanitizeFilename("../../etc/report.pdf", "fallback"))
        assertEquals("fallback", FileStorageHelper.sanitizeFilename("...", "fallback"))

        val exact = ByteArray(16) { it.toByte() }
        assertNotNull(FileStorageHelper.readBounded(ByteArrayInputStream(exact), 16))
        assertNull(FileStorageHelper.readBounded(ByteArrayInputStream(exact), 15))
    }

    @Test
    fun desktopMediaService_filtersLanIpsStrictly() {
        assertTrue(DesktopMediaService.isAllowedLanIp("192.168.1.42"))
        assertTrue(DesktopMediaService.isAllowedLanIp("10.0.0.1"))
        assertTrue(DesktopMediaService.isAllowedLanIp("172.16.5.9"))
        assertTrue(DesktopMediaService.isAllowedLanIp("100.64.1.2"))
        assertTrue(DesktopMediaService.isAllowedLanIp("169.254.10.20"))
        assertTrue(DesktopMediaService.isAllowedLanIp("fe80::1"))
        assertTrue(DesktopMediaService.isAllowedLanIp("fd00::1234"))

        assertFalse(DesktopMediaService.isAllowedLanIp("8.8.8.8"))
        assertFalse(DesktopMediaService.isAllowedLanIp("127.0.0.1"))
        assertFalse(DesktopMediaService.isAllowedLanIp("172.32.0.1"))
        assertFalse(DesktopMediaService.isAllowedLanIp("attacker.example"))
        assertFalse(DesktopMediaService.isAllowedLanIp(""))

        assertEquals("https://[fe80::1]:8765", DesktopMediaService.formatHostUrl("fe80::1%wlan0", 8765))
        assertEquals("https://192.168.1.42:8765", DesktopMediaService.formatHostUrl("192.168.1.42", 8765))
    }

    @Test
    fun phoneNotificationListener_blocksLocalOnlyByDefault() {
        // Regular notification allowed regardless of allowLocalOnly
        assertTrue(PhoneNotificationListener.shouldMirrorFlags(isOngoing = false, flags = 0, allowLocalOnly = false))
        // Ongoing / foreground / group summary always blocked
        assertFalse(PhoneNotificationListener.shouldMirrorFlags(isOngoing = true, flags = 0, allowLocalOnly = true))
        assertFalse(PhoneNotificationListener.shouldMirrorFlags(false, Notification.FLAG_ONGOING_EVENT, true))
        assertFalse(PhoneNotificationListener.shouldMirrorFlags(false, Notification.FLAG_FOREGROUND_SERVICE, true))
        assertFalse(PhoneNotificationListener.shouldMirrorFlags(false, Notification.FLAG_GROUP_SUMMARY, true))
        // FLAG_LOCAL_ONLY physically blocked by default, permitted only when explicitly enabled
        assertFalse(PhoneNotificationListener.shouldMirrorFlags(false, Notification.FLAG_LOCAL_ONLY, allowLocalOnly = false))
        assertTrue(PhoneNotificationListener.shouldMirrorFlags(false, Notification.FLAG_LOCAL_ONLY, allowLocalOnly = true))
    }

    /** The PC runs the same examples (tests/data/otp.json). */
    @Test
    fun findsOneTimeCodesAndNothingElse() {
        val examples = JSONArray(javaClass.getResource("/otp.json")!!.readText())
        assertTrue(examples.length() > 30)
        for (i in 0 until examples.length()) {
            val (code, title, text) = List(3) { examples.getJSONArray(i).getString(it) }
            assertEquals("$title | $text", code, OneTimeCode.find(title, text))
        }
    }
}
