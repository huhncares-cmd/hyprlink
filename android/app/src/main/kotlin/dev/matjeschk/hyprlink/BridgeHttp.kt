package dev.matjeschk.hyprlink

import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLContext
import javax.net.ssl.X509TrustManager

/** Strictly TLS-pinned HTTP client for native Android background services talking to hyprlink-desktop. */
class BridgeHttp(
    private val baseUrl: String,
    private val token: String,
    private val pinSha256: String,
    private val vaultToken: String = "",
    private val vaultTokenProvider: (() -> String)? = null,
) {
    /**
     * Non-200 response. [body] is the desktop's JSON error payload (if any), which tells a
     * locked Vault (`requires_vault`) apart from a module switched off on the desktop
     * (`feature_disabled`); both arrive as HTTP 403.
     */
    class HttpError(val code: Int, val body: JSONObject? = null) : Exception("HTTP $code") {
        val requiresVault: Boolean get() = body?.opt("requires_vault") == true
        val featureDisabled: Boolean get() = body?.opt("feature_disabled") == true
    }

    fun fits(baseUrl: String, token: String, pin: String): Boolean = baseUrl == this.baseUrl && token == this.token && pin == pinSha256

    private val sslFactory by lazy {
        val trustPinned = object : X509TrustManager {
            override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
            override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) =
                throw CertificateException("client certs unsupported")

            override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {
                if (pinSha256.isEmpty()) {
                    throw CertificateException("missing pinned certificate fingerprint")
                }
                val leaf = chain?.firstOrNull() ?: throw CertificateException("empty chain")
                if (!fingerprint(leaf.encoded).equals(pinSha256, ignoreCase = true)) {
                    throw CertificateException("certificate pin mismatch")
                }
            }
        }
        SSLContext.getInstance("TLS").apply { init(null, arrayOf(trustPinned), null) }.socketFactory
    }

    private fun open(path: String, readTimeoutMs: Int, extraHeaders: Map<String, String> = emptyMap()): HttpURLConnection {
        if (!isValidPinnedHttpsUrl(baseUrl, pinSha256)) {
            throw CertificateException("Refusing unpinned or non-HTTPS connection")
        }
        val conn = URL(baseUrl.trimEnd('/') + path).openConnection() as? HttpsURLConnection
            ?: throw CertificateException("Expected HTTPS connection")
        conn.sslSocketFactory = sslFactory
        conn.hostnameVerifier = javax.net.ssl.HostnameVerifier { _, _ -> true } // identity = pinned cert
        conn.instanceFollowRedirects = false
        conn.connectTimeout = 6000
        conn.readTimeout = readTimeoutMs
        if (token.isNotEmpty()) {
            conn.setRequestProperty("Authorization", "Bearer $token")
        }
        val effectiveVault = (vaultTokenProvider?.invoke() ?: vaultToken).trim()
        if (effectiveVault.isNotEmpty()) {
            conn.setRequestProperty("X-Vault-Token", effectiveVault)
            conn.setRequestProperty("X-Shell-Token", effectiveVault)
        }
        conn.setRequestProperty("Accept", "application/json")
        for ((k, v) in extraHeaders) {
            if (v.isNotEmpty()) conn.setRequestProperty(k, v)
        }
        return conn
    }

    /** A connection that is not started yet, for requests with a method or body of their own. */
    fun connect(path: String, extraHeaders: Map<String, String>, readTimeoutMs: Int): HttpURLConnection = open(path, readTimeoutMs, extraHeaders)

    /** The answer to a small request, or [HttpError]. */
    fun textOf(conn: HttpURLConnection): String {
        val code = conn.responseCode
        if (code != 200) throw errorOf(conn, code)
        val raw = conn.inputStream.use { FileStorageHelper.readBounded(it, MAX_JSON_BYTES) } ?: throw java.io.IOException("Response exceeds size limit")
        return String(raw, Charsets.UTF_8)
    }

    /** Opens a streaming HTTPS connection (caller must disconnect when finished). */
    fun openStream(path: String, extraHeaders: Map<String, String> = emptyMap(), readTimeoutMs: Int = 15000): HttpURLConnection {
        val conn = open(path, readTimeoutMs, extraHeaders)
        val code = conn.responseCode
        if (code != 200) {
            val err = errorOf(conn, code)
            conn.disconnect()
            throw err
        }
        return conn
    }

    fun getBytes(path: String, readTimeoutMs: Int = 15000, maxBytes: Int = MAX_RESPONSE_BYTES): ByteArray {
        val conn = open(path, readTimeoutMs)
        try {
            val code = conn.responseCode
            if (code != 200) throw errorOf(conn, code)
            return conn.inputStream.use { input ->
                val out = ByteArrayOutputStream()
                val buf = ByteArray(16384)
                var total = 0
                while (true) {
                    val n = input.read(buf)
                    if (n <= 0) break
                    total += n
                    if (total > maxBytes) throw java.io.IOException("Response exceeds size limit")
                    out.write(buf, 0, n)
                }
                out.toByteArray()
            }
        } finally {
            conn.disconnect()
        }
    }

    fun getJson(path: String, readTimeoutMs: Int = 15000, maxBytes: Int = MAX_JSON_BYTES): JSONObject =
        JSONObject(String(getBytes(path, readTimeoutMs, maxBytes = maxBytes), Charsets.UTF_8))

    fun postJson(path: String, body: JSONObject, maxBytes: Int = MAX_JSON_BYTES): JSONObject {
        val conn = open(path, 10000)
        try {
            conn.requestMethod = "POST"
            conn.doOutput = true
            conn.setRequestProperty("Content-Type", "application/json; charset=utf-8")
            conn.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
            val code = conn.responseCode
            if (code != 200) throw errorOf(conn, code)
            val bytes = conn.inputStream.use { input ->
                val out = ByteArrayOutputStream()
                val buf = ByteArray(16384)
                var total = 0
                while (true) {
                    val n = input.read(buf)
                    if (n <= 0) break
                    total += n
                    if (total > maxBytes) throw java.io.IOException("Response exceeds size limit")
                    out.write(buf, 0, n)
                }
                out.toByteArray()
            }
            return JSONObject(String(bytes, Charsets.UTF_8))
        } finally {
            conn.disconnect()
        }
    }

    fun errorOf(conn: HttpURLConnection, code: Int): HttpError {
        val raw = try {
            conn.errorStream?.use { FileStorageHelper.readBounded(it, MAX_ERROR_BYTES) }
        } catch (_: Exception) {
            null
        }
        return errorFromBody(code, raw)
    }

    companion object {
        private const val MAX_RESPONSE_BYTES = 48 * 1024 * 1024
        private const val MAX_JSON_BYTES = 4 * 1024 * 1024
        private const val MAX_ERROR_BYTES = 16 * 1024

        /** Builds an [HttpError] from a (possibly missing, oversized or non-JSON) error body. */
        fun errorFromBody(code: Int, raw: ByteArray?): HttpError {
            val body = try {
                if (raw == null || raw.isEmpty()) null else JSONObject(String(raw, Charsets.UTF_8))
            } catch (_: Exception) {
                null
            }
            return HttpError(code, body)
        }

        fun isValidPinnedHttpsUrl(baseUrl: String, pinSha256: String): Boolean {
            val trimmedUrl = baseUrl.trim()
            if (!trimmedUrl.startsWith("https://", ignoreCase = true)) return false
            if (pinSha256.trim().isEmpty()) return false
            return try {
                val u = URL(trimmedUrl)
                val pathOk = u.path.isNullOrEmpty() || u.path == "/"
                u.protocol.equals("https", ignoreCase = true) &&
                    !u.host.isNullOrBlank() &&
                    u.userInfo == null &&
                    pathOk &&
                    u.query == null
            } catch (_: Exception) {
                false
            }
        }

        fun fingerprint(der: ByteArray): String =
            MessageDigest.getInstance("SHA-256").digest(der).joinToString(":") { "%02X".format(it) }
    }
}
