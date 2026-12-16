package dev.matjeschk.hyprlink

import org.json.JSONObject
import org.junit.AfterClass
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.BeforeClass
import org.junit.Test
import java.io.File
import java.io.IOException
import java.io.BufferedInputStream
import java.net.InetAddress
import java.net.Socket
import java.nio.file.Files
import java.security.KeyStore
import java.security.cert.CertificateException
import java.util.concurrent.ConcurrentHashMap
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLException
import javax.net.ssl.SSLServerSocket

/**
 * Exercises [BridgeHttp] against a real local HTTPS server with a self-signed certificate,
 * the same trust model as hyprlink-desktop (identity = pinned SHA-256 of the leaf cert).
 */
class BridgeHttpTlsTest {
    companion object {
        private lateinit var server: SSLServerSocket
        private lateinit var baseUrl: String
        private lateinit var pin: String
        private val seen = ConcurrentHashMap<String, Map<String, String>>()

        @BeforeClass
        @JvmStatic
        fun startServer() {
            val dir = Files.createTempDirectory("hl-tls").toFile()
            val ks = File(dir, "server.p12")
            val keytool = File(System.getProperty("java.home"), "bin/keytool").path
            val proc = ProcessBuilder(
                keytool, "-genkeypair", "-alias", "hl", "-keyalg", "EC", "-groupname", "secp256r1",
                "-dname", "CN=hyprlink-test", "-validity", "2", "-storetype", "PKCS12",
                "-keystore", ks.path, "-storepass", "changeit", "-keypass", "changeit",
            ).redirectErrorStream(true).start()
            check(proc.waitFor() == 0) { proc.inputStream.bufferedReader().readText() }

            val store = KeyStore.getInstance("PKCS12").apply { ks.inputStream().use { load(it, "changeit".toCharArray()) } }
            pin = BridgeHttp.fingerprint(store.getCertificate("hl").encoded)
            val kmf = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm()).apply { init(store, "changeit".toCharArray()) }
            val ctx = SSLContext.getInstance("TLS").apply { init(kmf.keyManagers, null, null) }

            server = ctx.serverSocketFactory.createServerSocket(0, 16, InetAddress.getByName("127.0.0.1")) as SSLServerSocket
            Thread({
                while (!server.isClosed) {
                    val sock = try { server.accept() } catch (_: IOException) { break }
                    Thread({ serve(sock) }, "tls-test-conn").apply { isDaemon = true }.start()
                }
            }, "tls-test-accept").apply { isDaemon = true }.start()
            baseUrl = "https://127.0.0.1:${server.localPort}"
            dir.deleteRecursively()
        }

        @AfterClass
        @JvmStatic
        fun stopServer() = server.close()

        /** Minimal HTTP/1.1 over TLS: one request per connection, then close. */
        private fun serve(sock: Socket) {
            sock.use { conn ->
                val input = try { BufferedInputStream(conn.getInputStream()) } catch (_: IOException) { return }
                fun line(): String? {
                    val sb = StringBuilder()
                    while (true) {
                        val c = try { input.read() } catch (_: IOException) { return null }
                        if (c < 0) return if (sb.isEmpty()) null else sb.toString()
                        if (c == '\n'.code) return sb.toString().trimEnd('\r')
                        sb.append(c.toChar())
                    }
                }
                val requestLine = line() ?: return // e.g. handshake aborted by a pin mismatch
                val path = requestLine.split(" ").getOrNull(1)?.substringBefore('?') ?: "/"
                val headers = LinkedHashMap<String, String>()
                while (true) {
                    val h = line() ?: break
                    if (h.isEmpty()) break
                    val idx = h.indexOf(':')
                    if (idx > 0) headers[h.substring(0, idx).trim().lowercase()] = h.substring(idx + 1).trim()
                }
                val len = headers["content-length"]?.toIntOrNull() ?: 0
                val body = ByteArray(len).also { var off = 0; while (off < len) { val n = input.read(it, off, len - off); if (n <= 0) break; off += n } }
                seen[path] = headers
                val (code, text, extra) = route(path, String(body))
                val bytes = text.toByteArray()
                val out = conn.getOutputStream()
                val head = StringBuilder("HTTP/1.1 $code X\r\nContent-Length: ${bytes.size}\r\nContent-Type: application/json\r\nConnection: close\r\n")
                extra.forEach { (k, v) -> head.append("$k: $v\r\n") }
                head.append("\r\n")
                out.write(head.toString().toByteArray())
                out.write(bytes)
                out.flush()
            }
        }

        private fun route(path: String, body: String): Triple<Int, String, Map<String, String>> = when (path) {
            "/ok" -> Triple(200, """{"ok":true}""", emptyMap())
            "/redirect" -> Triple(302, "", mapOf("Location" to "$baseUrl/ok"))
            "/locked" -> Triple(403, """{"ok":false,"requires_vault":true}""", emptyMap())
            "/disabled" -> Triple(403, """{"ok":false,"feature_disabled":true}""", emptyMap())
            "/revoked" -> Triple(401, """{"ok":false}""", emptyMap())
            "/big" -> Triple(200, "x".repeat(4096), emptyMap())
            "/echo" -> Triple(200, body, emptyMap())
            else -> Triple(404, "", emptyMap())
        }
    }

    @Before
    fun reset() = seen.clear()

    @Test
    fun pinnedCertificateIsAccepted() {
        val res = BridgeHttp(baseUrl, "tok", pin).getJson("/ok")
        assertTrue(res.getBoolean("ok"))
        assertEquals("Bearer tok", seen["/ok"]?.get("authorization"))
    }

    @Test
    fun pinComparisonIsCaseInsensitive() {
        assertTrue(BridgeHttp(baseUrl, "tok", pin.lowercase()).getJson("/ok").getBoolean("ok"))
    }

    @Test
    fun wrongPinIsRejectedBeforeAnyRequestIsSent() {
        val wrongPin = pin.replaceRange(0, 2, if (pin.startsWith("00")) "11" else "00")
        try {
            BridgeHttp(baseUrl, "secret-token", wrongPin).getJson("/ok")
            fail("expected TLS failure")
        } catch (e: SSLException) {
            // expected: handshake aborted by the pinning trust manager
        }
        assertNull("token must never reach a server with the wrong certificate", seen["/ok"])
    }

    @Test
    fun emptyPinOrPlainHttpIsRefusedWithoutConnecting() {
        for ((url, p) in listOf(baseUrl to "", baseUrl.replace("https://", "http://") to pin)) {
            try {
                BridgeHttp(url, "secret-token", p).getJson("/ok")
                fail("expected refusal for $url / '$p'")
            } catch (_: CertificateException) {
            }
        }
        assertTrue(seen.isEmpty())
    }

    @Test
    fun redirectsAreNeverFollowed() {
        try {
            BridgeHttp(baseUrl, "tok", pin).getJson("/redirect")
            fail("expected HttpError")
        } catch (e: BridgeHttp.HttpError) {
            assertEquals(302, e.code)
        }
        assertNull("redirect target must not be requested", seen["/ok"])
    }

    @Test
    fun forbiddenBodiesAreClassified() {
        val http = BridgeHttp(baseUrl, "tok", pin)
        val locked = runCatching { http.getJson("/locked") }.exceptionOrNull() as BridgeHttp.HttpError
        assertTrue(locked.requiresVault)
        assertFalse(locked.featureDisabled)
        val disabled = runCatching { http.getJson("/disabled") }.exceptionOrNull() as BridgeHttp.HttpError
        assertTrue(disabled.featureDisabled)
        assertFalse(disabled.requiresVault)
        val revoked = runCatching { http.getJson("/revoked") }.exceptionOrNull() as BridgeHttp.HttpError
        assertEquals(401, revoked.code)
    }

    @Test
    fun vaultTokenProviderIsReadPerRequest() {
        var current = "vault-1"
        val http = BridgeHttp(baseUrl, "tok", pin, vaultTokenProvider = { current })
        http.getJson("/ok")
        assertEquals("vault-1", seen["/ok"]?.get("x-vault-token"))
        current = ""
        http.getJson("/ok")
        assertNull("cleared Vault token must not be sent anymore", seen["/ok"]?.get("x-vault-token"))
    }

    @Test
    fun healthProbeWithoutTokenSendsNoAuthorization() {
        BridgeHttp(baseUrl, "", pin).getJson("/ok")
        assertNull(seen["/ok"]?.get("authorization"))
    }

    @Test
    fun responseSizeLimitIsEnforced() {
        try {
            BridgeHttp(baseUrl, "tok", pin).getBytes("/big", maxBytes = 1024)
            fail("expected size limit")
        } catch (e: IOException) {
            assertTrue(e.message.orEmpty().contains("size limit"))
        }
    }

    @Test
    fun postJsonRoundTrip() {
        val res = BridgeHttp(baseUrl, "tok", pin).postJson("/echo", JSONObject().put("a", 1))
        assertEquals(1, res.getInt("a"))
        assertEquals("application/json; charset=utf-8", seen["/echo"]?.get("content-type"))
    }
}
