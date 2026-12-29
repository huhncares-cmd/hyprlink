package dev.matjeschk.hyprlink

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.File
import java.io.InputStream
import java.nio.file.Files
import java.security.KeyPairGenerator
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.util.Base64
import javax.crypto.AEADBadTagException
import javax.crypto.KeyGenerator

class SecureStoreCryptoTest {
    private val key = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()

    @Test
    fun roundTripWithMatchingAad() {
        val sealed = SecureStoreCrypto.seal(key, "hl_dev_secret", aad = "device_token")
        assertTrue(sealed.startsWith("v2:"))
        assertEquals("hl_dev_secret", SecureStoreCrypto.open(key, sealed.removePrefix("v2:"), aad = "device_token"))
    }

    @Test
    fun valueCannotBeMovedToAnotherKey() {
        val sealed = SecureStoreCrypto.seal(key, "hl_dev_secret", aad = "device_token").removePrefix("v2:")
        try {
            SecureStoreCrypto.open(key, sealed, aad = "allow_screenshots")
            fail("AAD mismatch must fail")
        } catch (_: AEADBadTagException) {
        }
    }

    @Test
    fun tamperedCiphertextIsRejected() {
        val (iv, ct) = SecureStoreCrypto.seal(key, "value", aad = "k").removePrefix("v2:").split(":")
        val bytes = Base64.getDecoder().decode(ct).also { it[0] = (it[0].toInt() xor 1).toByte() }
        try {
            SecureStoreCrypto.open(key, iv + ":" + Base64.getEncoder().encodeToString(bytes), aad = "k")
            fail("tampering must fail")
        } catch (_: AEADBadTagException) {
        }
    }

    @Test
    fun freshIvPerValue() {
        val a = SecureStoreCrypto.seal(key, "same", aad = "k")
        val b = SecureStoreCrypto.seal(key, "same", aad = "k")
        assertNotEquals(a, b)
    }

    @Test
    fun malformedValuesThrowIllegalArgument() {
        for (bad in listOf("no-separator", "!!!:AAAA", "AAAA:%%%")) {
            try {
                SecureStoreCrypto.open(key, bad, aad = "k")
                fail("expected IllegalArgumentException for $bad")
            } catch (_: IllegalArgumentException) {
            }
        }
    }

    @Test
    fun legacyUnboundFormatStillDecrypts() {
        // Legacy values were sealed without AAD and without the v2 prefix.
        val cipher = javax.crypto.Cipher.getInstance("AES/GCM/NoPadding").apply { init(javax.crypto.Cipher.ENCRYPT_MODE, key) }
        val ct = cipher.doFinal("old".toByteArray())
        val legacy = Base64.getEncoder().encodeToString(cipher.iv) + ":" + Base64.getEncoder().encodeToString(ct)
        assertEquals("old", SecureStoreCrypto.open(key, legacy, aad = null))
    }
}

class VaultChallengeTest {
    @Test
    fun acceptsDesktopNoncesAndRejectsBadOnes() {
        val nonce = ByteArray(32) { it.toByte() }
        val b64 = Base64.getEncoder().encodeToString(nonce)
        assertNull(VaultChallenge.problem(b64))
        assertArrayEquals(nonce, VaultChallenge.decode(b64))
        assertArrayEquals(nonce, VaultChallenge.decode(b64.chunked(10).joinToString("\n")))

        assertEquals("Empty challenge", VaultChallenge.problem("  "))
        assertEquals("Invalid challenge", VaultChallenge.problem("not base64!!"))
        assertEquals("Invalid challenge length", VaultChallenge.problem(Base64.getEncoder().encodeToString(ByteArray(15))))
        assertEquals("Invalid challenge length", VaultChallenge.problem(Base64.getEncoder().encodeToString(ByteArray(129))))
        assertNull(VaultChallenge.decode(Base64.getEncoder().encodeToString(ByteArray(8))))
        assertNull(VaultChallenge.decode(""))
    }

    @Test
    fun signsForOnePcAndOnePurpose() {
        // Mirrored in hyprlink-desktop (test_signature_version.py)
        val pin = "E1:E8:53:68:4A:20:6F:16:2E:E8:00:A5:4B:69:5C:9C:C1:A8:D1:D5:54:A4:7F:CB:13:FE:51:22:9C:17:77:3F"
        val nonce = ByteArray(32) { it.toByte() }
        val message = VaultChallenge.message(2, "vault", "a1b2c3", pin, nonce)!!
        val sum = java.security.MessageDigest.getInstance("SHA-256").digest(message).joinToString("") { "%02x".format(it) }
        assertEquals("8dff8af3c31141a31a92e8d07a0e3593c084999a98e6cb4f3756d8a14a34d5f8", sum)

        assertArrayEquals(nonce, VaultChallenge.message(1, "vault", "a1b2c3", pin, nonce))
        // A PC that asks for the old way must not get a signature for another PC.
        assertNull(VaultChallenge.message(1, "vault", "a1b2c3", pin, message))
        assertNull(VaultChallenge.message(2, "vault", "", pin, nonce))
        assertNull(VaultChallenge.message(2, "vault", "a1b2c3", "", nonce))
        assertNull(VaultChallenge.message(2, "vault", "a1b2c3", "ZZ" + pin.drop(2), nonce))
        assertEquals(listOf(1, 1, 2, 2), listOf(0, 1, 2, 7).map { VaultChallenge.version(it) })
    }

    @Test
    fun signatureVerifiesWithPublicKeyOnlyForTheSameNonce() {
        val kp = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1")) }.generateKeyPair()
        val nonce = ByteArray(32) { 7 }
        val sig = VaultChallenge.sign(kp.private, nonce)
        val verify = { data: ByteArray ->
            Signature.getInstance("SHA256withECDSA").apply { initVerify(kp.public); update(data) }.verify(sig)
        }
        assertTrue(verify(nonce))
        assertFalse(verify(ByteArray(32) { 8 }))
        assertEquals(sig.toList(), Base64.getDecoder().decode(VaultChallenge.encode(sig)).toList())
    }
}

class ClipboardMediaFileTest {
    @Test
    fun everyPictureHasItsOwnAddressAndOldOnesGo() {
        val dir = Files.createTempDirectory("clip").toFile()
        try {
            val first = ClipboardBridge.mediaFile(dir, "clipboard.png", byteArrayOf(1)).apply { writeBytes(byteArrayOf(1)) }
            val second = ClipboardBridge.mediaFile(dir, "clipboard.png", byteArrayOf(2)).apply { writeBytes(byteArrayOf(2)) }
            assertNotEquals(first, second)
            assertEquals("clipboard.png", second.name)
            assertArrayEquals(byteArrayOf(1), first.readBytes())
            assertEquals(first, ClipboardBridge.mediaFile(dir, "clipboard.png", byteArrayOf(1)))
            File(dir, "clipboard.png").writeBytes(byteArrayOf(9)) // from older versions
            dir.listFiles()!!.forEach { it.setLastModified(1000) }
            val last = (3..14).map { ClipboardBridge.mediaFile(dir, "clipboard.png", byteArrayOf(it.toByte())) }.last()
            assertEquals(10, dir.listFiles()!!.size)
            assertFalse(first.exists())
            assertTrue(last.parentFile!!.isDirectory)
        } finally {
            dir.deleteRecursively()
        }
    }
}

class ClipboardSensitivityTest {
    @Test
    fun sensitiveFlagHidesClip() {
        val on = { _: String -> true }
        val off = { _: String -> false }
        assertTrue(ClipboardBridge.isSensitiveFlag(33, on))
        assertTrue(ClipboardBridge.isSensitiveFlag(30, on))
        assertFalse(ClipboardBridge.isSensitiveFlag(33, off))
        assertFalse(ClipboardBridge.isSensitiveFlag(30, off))
        // Compat key alone (older password managers / AndroidX) must suffice on every API level.
        val compatOnly = { k: String -> k == "android.content.extra.IS_SENSITIVE" }
        assertTrue(ClipboardBridge.isSensitiveFlag(30, compatOnly))
        assertTrue(ClipboardBridge.isSensitiveFlag(34, compatOnly))
    }
}

class DesktopMediaServiceLogicTest {
    private fun err(code: Int, body: String? = null) = BridgeHttp.errorFromBody(code, body?.toByteArray())

    @Test
    fun pollErrorsMapToTheRightReaction() {
        val a = DesktopMediaService.Companion
        assertEquals(DesktopMediaService.Companion.PollErrorAction.RENEW_SESSION, a.pollErrorAction(err(401)))
        assertEquals(DesktopMediaService.Companion.PollErrorAction.FORGET_VAULT_AND_WAIT, a.pollErrorAction(err(403, """{"requires_vault":true}""")))
        assertEquals(DesktopMediaService.Companion.PollErrorAction.WAIT, a.pollErrorAction(err(403, """{"feature_disabled":true}""")))
        assertEquals(DesktopMediaService.Companion.PollErrorAction.WAIT, a.pollErrorAction(err(403)))
        assertEquals(DesktopMediaService.Companion.PollErrorAction.BACKOFF, a.pollErrorAction(err(500)))
        assertEquals(DesktopMediaService.Companion.PollErrorAction.BACKOFF, a.pollErrorAction(err(429)))
    }

    @Test
    fun discoveryReplyOnlyYieldsLanCandidates() {
        val reply = """{"service":"quickshell-ai-mobile-bridge","port":8765,
            "ips":["192.168.1.20","8.8.8.8","127.0.0.1","fe80::1%wlan0","100.64.3.4","evil.example"]}"""
        assertEquals(
            listOf("https://192.168.1.10:8765", "https://192.168.1.20:8765", "https://[fe80::1]:8765", "https://100.64.3.4:8765"),
            DesktopMediaService.parseDiscoveryReply(reply, "192.168.1.10"),
        )
        // Public sender address is ignored, advertised LAN IPs still count
        assertEquals(listOf("https://192.168.1.20:8765"),
            DesktopMediaService.parseDiscoveryReply("""{"service":"quickshell-ai-mobile-bridge","ips":["192.168.1.20"]}""", "203.0.113.9"))
    }

    @Test
    fun discoveryReplyRejectsForeignOrBrokenReplies() {
        assertTrue(DesktopMediaService.parseDiscoveryReply("""{"service":"other","ips":["192.168.1.2"]}""", "192.168.1.2").isEmpty())
        assertTrue(DesktopMediaService.parseDiscoveryReply("""{"service":"quickshell-ai-mobile-bridge","port":70000}""", "192.168.1.2").isEmpty())
        assertTrue(DesktopMediaService.parseDiscoveryReply("not json", "192.168.1.2").isEmpty())
    }

    @Test
    fun discoveryReplyCapsAdvertisedIps() {
        val ips = (1..20).joinToString(",") { "\"10.0.0.$it\"" }
        val got = DesktopMediaService.parseDiscoveryReply("""{"service":"quickshell-ai-mobile-bridge","ips":[$ips]}""", null)
        assertEquals(8, got.size)
    }
}

class DesktopAudioFramingTest {
    /** Returns at most [chunk] bytes per read, like a slow TCP socket. */
    private class Trickle(data: ByteArray, private val chunk: Int) : InputStream() {
        private val src = ByteArrayInputStream(data)
        override fun read(): Int = src.read()
        override fun read(b: ByteArray, off: Int, len: Int): Int = src.read(b, off, minOf(len, chunk))
    }

    @Test
    fun onlyWholeFramesAreWrittenAndNoBytesAreLost() {
        val pcm = ByteArray(4 * 1000) { (it % 251).toByte() }
        for (chunk in listOf(1, 3, 5, 7, 4096)) {
            val out = java.io.ByteArrayOutputStream()
            DesktopAudioPlayer.pumpFrames(Trickle(pcm, chunk), { true }, bufSize = 64) { b, len ->
                assertEquals("chunk=$chunk wrote a partial frame", 0, len % 4)
                out.write(b, 0, len)
            }
            assertArrayEquals("chunk=$chunk", pcm, out.toByteArray())
        }
    }

    @Test
    fun trailingPartialFrameIsDropped() {
        val out = java.io.ByteArrayOutputStream()
        DesktopAudioPlayer.pumpFrames(ByteArrayInputStream(ByteArray(10) { 1 }), { true }) { b, len -> out.write(b, 0, len) }
        assertEquals(8, out.size())
    }

    @Test
    fun stopsWhenSessionIsCancelled() {
        var calls = 0
        DesktopAudioPlayer.pumpFrames(ByteArrayInputStream(ByteArray(4096)), { calls++ < 1 }, bufSize = 64) { _, _ -> }
        assertEquals(2, calls)
    }

    @Test
    fun sampleRateIsClamped() {
        assertEquals(16000, DesktopAudioPlayer.clampSampleRate(8000))
        assertEquals(48000, DesktopAudioPlayer.clampSampleRate(96000))
        assertEquals(44100, DesktopAudioPlayer.clampSampleRate(44100))
    }
}

class PcSlotTest {
    @Test
    fun theFirstPcKeepsTheNamesOfOlderVersions() {
        val first = PcSlot.of("")!!
        assertEquals(
            listOf("hyprlink_device_key_v2", "hyprlink_vault_key_v2", "device_id", "vault_key_new"),
            listOf(first.deviceKey, first.vaultKey, first.deviceId, first.vaultKeyNew),
        )
    }

    @Test
    fun noTwoPcsShareAnything() {
        val names = listOf("", "2", "3", "22").flatMap { slot -> PcSlot.of(slot)!!.let { listOf(it.deviceKey, it.vaultKey, it.deviceId, it.vaultKeyNew) } }
        assertEquals(names.size, names.toSet().size)
    }

    @Test
    fun onlyNumbersAreSlots() {
        for (bad in listOf("a", "2.", " 2", "-1", "123456789", "٣")) assertNull(bad, PcSlot.of(bad))
    }
}

class DeviceReauthLogicTest {
    private fun body(json: String) = org.json.JSONObject(json)

    @Test
    fun onlyAnExplicitDesktopRejectEndsThePairing() {
        assertEquals(DeviceReauth.Outcome.REJECTED, DeviceReauth.classifyFailure(401, null))
        assertEquals(DeviceReauth.Outcome.REJECTED, DeviceReauth.classifyFailure(403, body("""{"device_unknown":true}""")))
        // Rate limits, server errors and the like must never wipe credentials.
        assertEquals(DeviceReauth.Outcome.TRANSIENT, DeviceReauth.classifyFailure(429, body("""{"ok":false}""")))
        assertEquals(DeviceReauth.Outcome.TRANSIENT, DeviceReauth.classifyFailure(500, null))
        assertEquals(DeviceReauth.Outcome.TRANSIENT, DeviceReauth.classifyFailure(403, body("""{"requires_vault":true}""")))
    }

    @Test
    fun aRenewedTokenNeverResurrectsASignedOutApp() {
        assertEquals(DeviceReauth.Commit.DISCARD_SIGNED_OUT, DeviceReauth.commitDecision(storedNow = "", staleToken = "hl_dev_old"))
    }

    @Test
    fun aNewerTokenFromTheAppWins() {
        assertEquals(DeviceReauth.Commit.KEEP_EXISTING, DeviceReauth.commitDecision("hl_dev_from_app", "hl_dev_old"))
        assertEquals(DeviceReauth.Commit.STORE, DeviceReauth.commitDecision("hl_dev_old", "hl_dev_old"))
    }

    @Test
    fun renewalsAreThrottled() {
        val now = 1_000_000L
        assertFalse(DeviceReauth.throttled(now, 0L))
        assertTrue(DeviceReauth.throttled(now, now - 1_000L))
        assertFalse(DeviceReauth.throttled(now, now - DeviceReauth.MIN_INTERVAL_MS))
    }

    @Test
    fun onlyDeviceSessionTokensAreStored() {
        assertTrue(DeviceReauth.isSessionToken("hl_dev_" + "a".repeat(43)))
        assertFalse(DeviceReauth.isSessionToken(""))
        assertFalse(DeviceReauth.isSessionToken("hl_vlt_" + "a".repeat(43))) // never a Vault token
        assertFalse(DeviceReauth.isSessionToken("hl_dev_" + "a".repeat(500)))
    }
}

class AppVersionTest {
    @Test
    fun onlyPlainSemverLeavesThePhone() {
        assertEquals("2.4.0", AppVersion.sanitize("2.4.0"))
        assertEquals("2.4.0", AppVersion.sanitize("2.4.0-debug"))
        assertEquals("2.4.0", AppVersion.sanitize("2.4.0+10"))
        assertEquals("", AppVersion.sanitize("2.4"))
        assertEquals("", AppVersion.sanitize("2.4.0&x=1"))
        assertEquals("", AppVersion.sanitize(""))
    }
}

class PrivateCacheTest {
    @Test
    fun copiedPicturesAreGoneAfterLocking() {
        val dir = Files.createTempDirectory("clip").toFile()
        try {
            File(dir, "opened.pdf").writeText("x")
            val picture = ClipboardBridge.mediaFile(dir, "clipboard.png", byteArrayOf(1, 2, 3)).apply { writeBytes(byteArrayOf(1, 2, 3)) }
            assertTrue(picture.exists())
            FileStorageHelper.emptyFolder(dir)
            assertEquals(emptyList<String>(), dir.list().orEmpty().toList())
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun previewsDoNotFillThePhone() {
        val dir = Files.createTempDirectory("open").toFile()
        try {
            for (n in 1..20) File(dir, "$n").apply { writeBytes(ByteArray(10)); setLastModified(n * 1000L) }
            FileStorageHelper.trim(dir, 1000)
            assertEquals((6..20).map { "$it" }.toSet(), dir.list().orEmpty().toSet())
            FileStorageHelper.trim(dir, 35)
            assertEquals(setOf("18", "19", "20"), dir.list().orEmpty().toSet())
        } finally {
            dir.deleteRecursively()
        }
    }
}
