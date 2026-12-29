package dev.matjeschk.hyprlink

import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.BufferedInputStream
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.net.Socket
import java.net.URLDecoder
import java.nio.channels.FileChannel
import java.nio.file.StandardOpenOption.READ
import java.nio.file.StandardOpenOption.WRITE
import java.util.Base64
import kotlin.random.Random

/** Files against a small copy of the PC side that drops the connection when it is told to. */
class FileTransferTest {
    private val data = Random(7).nextBytes(900_000)
    private val requests = mutableListOf<String>()
    private val pauses = mutableListOf<Long>()
    private lateinit var server: TlsTestServer
    private lateinit var file: File

    /** After this many bytes of the next bodies the connection breaks. */
    private val breaks = ArrayDeque<Int>()
    private val received = ByteArrayOutputStream()
    private var etag = "\"1\""
    private var saved = false
    private var loseAnswer = false
    private var refuse: Pair<Int, String>? = null

    @Before
    fun start() {
        server = TlsTestServer.start(::serve)
        file = File.createTempFile("transfer", ".bin")
    }

    @After
    fun stop() {
        server.close()
        file.delete()
    }

    private fun transfer(pin: String = server.pin, onProgress: (Long, Long) -> Unit = { _, _ -> }) =
        FileTransfer(BridgeHttp(server.baseUrl, "tok", pin), "de", { pauses += it }, onProgress)

    private fun serve(sock: Socket) = sock.use { conn ->
        val input = try { BufferedInputStream(conn.getInputStream()) } catch (_: IOException) { return@use }
        val head = StringBuilder()
        while (!head.endsWith("\r\n\r\n")) {
            val c = try { input.read() } catch (_: IOException) { -1 }
            if (c < 0) return@use
            head.append(c.toChar())
        }
        val lines = head.lines()
        val (method, address) = lines[0].split(" ")
        val header = lines.drop(1).filter { ':' in it }.associate { it.substringBefore(':').lowercase() to it.substringAfter(':').trim() }
        val query = address.substringAfter('?', "").split('&').associate { it.substringBefore('=') to URLDecoder.decode(it.substringAfter('='), "UTF-8") }
        synchronized(requests) { requests += "$method ${address.substringBefore('?')}" + (header["range"]?.let { " $it" } ?: "") + (query["offset"]?.let { " from $it" } ?: "") }

        fun answer(code: Int, body: ByteArray, extra: String = "", limit: Int = body.size) {
            val out = conn.getOutputStream()
            out.write("HTTP/1.1 $code X\r\nContent-Length: ${body.size}\r\n${extra}Connection: close\r\n\r\n".toByteArray())
            out.write(body, 0, limit)
            out.flush()
        }
        refuse?.let { (code, body) -> return@use answer(code, body.toByteArray()) }
        when {
            address.startsWith("/file") -> {
                val start = header["range"]?.takeIf { header["if-range"] == etag }?.filter(Char::isDigit)?.toInt() ?: 0
                val body = data.copyOfRange(start, data.size)
                val limit = breaks.removeFirstOrNull() ?: body.size
                answer(if (start > 0) 206 else 200, body, if (etag.isEmpty()) "" else "ETag: $etag\r\n", limit)
            }
            method == "GET" -> answer(200, (if (saved) """{"offset":${data.size},"filename":"a.bin"}""" else """{"offset":${received.size()}}""").toByteArray())
            else -> {
                val length = header.getValue("content-length").toInt()
                val limit = minOf(breaks.removeFirstOrNull() ?: length, length)
                val body = input.readNBytes(limit)
                received.write(body)
                if (body.size < length) return@use
                saved = true
                if (loseAnswer) return@use
                answer(200, JSONObject().put("ok", true).put("filename", query["name"] ?: "a.bin").toString().toByteArray())
            }
        }
    }

    private fun <T> channel(use: (FileChannel) -> T): T = FileChannel.open(file.toPath(), READ, WRITE).use(use)

    @Test
    fun aBrokenDownloadGoesOnWhereItStopped() {
        breaks += listOf(300_000, 0, 200_000)
        val steps = mutableListOf<Pair<Long, Long>>()
        assertEquals(900_000L, channel { transfer { done, total -> steps += done to total }.download("/file", it) })
        assertArrayEquals(data, file.readBytes())
        assertEquals(listOf("GET /file", "GET /file bytes=300000-", "GET /file bytes=300000-", "GET /file bytes=500000-"), requests)
        assertEquals(listOf(1000L, 2000L, 1000L), pauses) // progress resets the waiting time
        assertEquals(900_000L to 900_000L, steps.last())
        assertTrue(steps.all { it.second == 900_000L })
    }

    @Test
    fun aChangedFileOrAnOldPcStartsFromTheBeginning() {
        for (version in listOf("\"1\"", "")) {
            requests.clear()
            etag = version
            breaks += 300_000
            val changing = FileTransfer(BridgeHttp(server.baseUrl, "tok", server.pin), "", { if (etag.isNotEmpty()) etag = "\"2\"" })
            assertEquals(900_000L, channel { changing.download("/file", it) })
            assertArrayEquals(data, file.readBytes())
            assertEquals(2, requests.size)
        }
    }

    @Test
    fun aBrokenUploadGoesOnWhereItStopped() {
        breaks += listOf(100_000, 400_000)
        val res = transfer().upload("id", "Ä & ö.bin", data.size.toLong(), false, 1) { ByteArrayInputStream(data) }
        assertArrayEquals(data, received.toByteArray())
        assertEquals("Ä & ö.bin", res.getString("filename"))
        assertEquals(listOf("from 0", "from 100000", "from 500000"), requests.filter { it.startsWith("POST") }.map { it.substringAfter("stream ") })
    }

    @Test
    fun aLostAnswerDoesNotSendTheFileTwice() {
        loseAnswer = true
        assertEquals("a.bin", transfer().upload("id", "a.bin", data.size.toLong(), false, 1) { ByteArrayInputStream(data) }.getString("filename"))
        assertEquals(900_000, received.size())
    }

    @Test
    fun itGivesUpWithoutAnyProgress() {
        server.close()
        assertThrows(IOException::class.java) { channel { transfer().download("/file", it) } }
        assertEquals(FileTransfer.MAX_FAILURES, pauses.size)
    }

    @Test
    fun anotherPcIsNotAskedAgain() {
        assertThrows(IOException::class.java) { channel { transfer(pin = "AA:BB").download("/file", it) } }
        assertEquals(emptyList<Long>(), pauses)
    }

    @Test
    fun whatThePcRefusesIsNotRepeated() {
        refuse = 507 to """{"error":"full"}"""
        val error = assertThrows(BridgeHttp.HttpError::class.java) { transfer().upload("id", "a", 5, false, 1) { ByteArrayInputStream(data) } }
        assertEquals("full", error.body?.getString("error"))
        assertEquals(1, requests.size)
    }

    @Test
    fun problemsOfThePhoneAreNotTakenForTheConnection() {
        val broken = object : InputStream() {
            override fun read(): Int = throw IOException("card removed")
        }
        assertThrows(FileTransfer.StorageError::class.java) { transfer().upload("id", "a", 5, false, 1) { broken } }
        assertThrows(FileTransfer.StorageError::class.java) { transfer().upload("id", "a", 5, false, 1) { ByteArrayInputStream(ByteArray(3)) } }
        assertThrows(FileTransfer.StorageError::class.java) { transfer().upload("id", "a", 5, false, 1) { throw SecurityException() } }
        assertEquals(emptyList<Long>(), pauses)
    }

    @Test
    fun cancelStopsARunningTransfer() {
        lateinit var running: FileTransfer
        running = transfer { done, _ -> if (done > 100_000) running.cancel() }
        assertThrows(FileTransfer.Cancelled::class.java) { channel { running.download("/file", it) } }
        assertEquals(1, requests.size)
    }

    @Test
    fun oldPcsGetOneJsonBody() {
        for (size in listOf(0, 1, 2, 3, 70_001)) {
            received.reset()
            saved = false
            transfer().uploadInOnePiece("a \"b\".txt", size.toLong(), true) { ByteArrayInputStream(data) }
            val sent = JSONObject(String(received.toByteArray()))
            assertEquals("a \"b\".txt" to true, sent.getString("filename") to sent.getBoolean("open_on_desktop"))
            assertArrayEquals(data.copyOf(size), Base64.getDecoder().decode(sent.getString("data_base64")))
        }
        assertThrows(FileTransfer.TooLarge::class.java) { transfer().uploadInOnePiece("a", FileTransfer.OLD_PC_LIMIT + 1, false) { ByteArrayInputStream(data) } }
    }
}
