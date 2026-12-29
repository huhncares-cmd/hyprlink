package dev.matjeschk.hyprlink

import java.io.File
import java.io.IOException
import java.net.InetAddress
import java.net.Socket
import java.nio.file.Files
import java.security.KeyStore
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLServerSocket

/** A local HTTPS server with a self-signed certificate, like hyprlink-desktop. */
internal class TlsTestServer(val socket: SSLServerSocket, val pin: String) : AutoCloseable {
    val baseUrl = "https://127.0.0.1:${socket.localPort}"

    override fun close() = socket.close()

    companion object {
        /** [serve] gets every connection on a thread of its own. */
        fun start(serve: (Socket) -> Unit): TlsTestServer {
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
            dir.deleteRecursively()
            val kmf = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm()).apply { init(store, "changeit".toCharArray()) }
            val ctx = SSLContext.getInstance("TLS").apply { init(kmf.keyManagers, null, null) }
            val server = ctx.serverSocketFactory.createServerSocket(0, 16, InetAddress.getByName("127.0.0.1")) as SSLServerSocket
            Thread({
                while (!server.isClosed) {
                    val sock = try { server.accept() } catch (_: IOException) { break }
                    Thread({ serve(sock) }, "tls-test-conn").apply { isDaemon = true }.start()
                }
            }, "tls-test-accept").apply { isDaemon = true }.start()
            return TlsTestServer(server, BridgeHttp.fingerprint(store.getCertificate("hl").encoded))
        }
    }
}
