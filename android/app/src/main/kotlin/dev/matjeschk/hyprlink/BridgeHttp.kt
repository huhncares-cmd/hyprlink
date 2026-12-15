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
) {
    class HttpError(val code: Int) : Exception("HTTP $code")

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
        val conn = URL(baseUrl.trimEnd('/') + path).openConnection() as HttpURLConnection
        if (conn is HttpsURLConnection) {
            if (pinSha256.isEmpty()) {
                throw CertificateException("Refusing unpinned HTTPS connection")
            }
            conn.sslSocketFactory = sslFactory
            conn.hostnameVerifier = javax.net.ssl.HostnameVerifier { _, _ -> true } // identity = pinned cert
        }
        conn.connectTimeout = 6000
        conn.readTimeout = readTimeoutMs
        if (token.isNotEmpty()) {
            conn.setRequestProperty("Authorization", "Bearer $token")
        }
        if (vaultToken.isNotEmpty()) {
            conn.setRequestProperty("X-Vault-Token", vaultToken)
            conn.setRequestProperty("X-Shell-Token", vaultToken)
        }
        conn.setRequestProperty("Accept", "application/json")
        for ((k, v) in extraHeaders) {
            if (v.isNotEmpty()) conn.setRequestProperty(k, v)
        }
        return conn
    }

    /** Opens a streaming HTTPS connection (caller must disconnect when finished). */
    fun openStream(path: String, extraHeaders: Map<String, String> = emptyMap(), readTimeoutMs: Int = 15000): HttpURLConnection {
        val conn = open(path, readTimeoutMs, extraHeaders)
        val code = conn.responseCode
        if (code != 200) {
            conn.disconnect()
            throw HttpError(code)
        }
        return conn
    }

    fun getBytes(path: String, readTimeoutMs: Int = 15000): ByteArray {
        val conn = open(path, readTimeoutMs)
        try {
            if (conn.responseCode != 200) throw HttpError(conn.responseCode)
            return conn.inputStream.use { input ->
                ByteArrayOutputStream().also { input.copyTo(it) }.toByteArray()
            }
        } finally {
            conn.disconnect()
        }
    }

    fun getJson(path: String, readTimeoutMs: Int = 15000): JSONObject =
        JSONObject(String(getBytes(path, readTimeoutMs), Charsets.UTF_8))

    fun postJson(path: String, body: JSONObject): JSONObject {
        val conn = open(path, 10000)
        try {
            conn.requestMethod = "POST"
            conn.doOutput = true
            conn.setRequestProperty("Content-Type", "application/json; charset=utf-8")
            conn.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
            if (conn.responseCode != 200) throw HttpError(conn.responseCode)
            return JSONObject(conn.inputStream.bufferedReader().use { it.readText() })
        } finally {
            conn.disconnect()
        }
    }

    companion object {
        fun fingerprint(der: ByteArray): String =
            MessageDigest.getInstance("SHA-256").digest(der).joinToString(":") { "%02X".format(it) }
    }
}
