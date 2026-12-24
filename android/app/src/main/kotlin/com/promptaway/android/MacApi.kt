package com.promptaway.android

import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.buffer
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

sealed interface Reply {
    data class Ok(val json: JSONObject) : Reply
    data class Refused(val status: Int, val message: String) : Reply
    data object Offline : Reply
}

class RefusedException(val status: Int) : IOException("Refused with $status")

/** Talks to the Mac with the platform's own HTTP client, so the app ships no networking library. */
class MacApi(private val host: String, private val port: Int, private val token: String?) {

    private fun open(path: String) = (URL("http", host, port, path).openConnection() as HttpURLConnection).apply {
        connectTimeout = 8_000
        readTimeout = 20_000
        useCaches = false
        token?.let { setRequestProperty("Authorization", "Bearer $it") }
    }

    /** The Mac's screen, with taps and keys going back the other way. See ScreenShare.swift on the Mac for the format. */
    fun screenLink(width: Int) = ScreenLink(host, port, token.orEmpty(), width)

    /** [timeout] is for answers that take long, such as plan usage, which asks Claude. */
    suspend fun get(path: String, timeout: Int = 20_000) = call(path, null, timeout)
    suspend fun recap(session: String) = get("/api/sessions/$session/recap")
    suspend fun post(path: String, body: JSONObject) = call(path, body)

    private suspend fun call(path: String, body: JSONObject?, timeout: Int = 20_000): Reply = withContext(Dispatchers.IO) {
        val connection = open(path).apply { readTimeout = timeout }
        try {
            if (body != null) {
                val bytes = body.toString().toByteArray()
                connection.requestMethod = "POST"
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", "application/json")
                connection.setFixedLengthStreamingMode(bytes.size)
                connection.outputStream.use { it.write(bytes) }
            }
            val status = connection.responseCode
            val text = (if (status < 400) connection.inputStream else connection.errorStream)?.bufferedReader()?.use { it.readText() }.orEmpty()
            val json = runCatching { JSONObject(text) }.getOrDefault(JSONObject())
            if (status < 400) Reply.Ok(json) else Reply.Refused(status, json.optString("error", "Something went wrong. Try again."))
        } catch (_: IOException) {
            connection.disconnect()
            Reply.Offline
        }
    }

    /**
     * Live updates. The Mac pings every 15 seconds, so 35 quiet seconds mean the connection is dead.
     * A [quiet] stream is for a phone in a pocket: only changes worth a notification, and a ping every 2 minutes.
     * [onData] runs as soon as something arrives, before it's read.
     * Ends with an exception when the connection drops, and closes the socket when nobody listens.
     */
    fun events(session: String?, quiet: Boolean = false, onData: () -> Unit = {}): Flow<Event> = callbackFlow {
        val connection = open("/api/events" + if (quiet) "?quiet=1" else if (session != null) "?session=$session" else "")
        connection.readTimeout = if (quiet) 150_000 else 35_000
        launch(Dispatchers.IO) {
            try {
                if (connection.responseCode != 200) throw RefusedException(connection.responseCode)
                connection.inputStream.bufferedReader().useLines { lines ->
                    for (line in lines) if (line.startsWith("data: ")) { onData(); Wire.event(line.substring(6))?.let { trySend(it) } }
                }
                close(IOException("The Mac closed the connection"))
            } catch (e: Exception) { close(e as? IOException ?: IOException(e)) }
        }
        awaitClose { Thread { connection.disconnect() }.start() }
    }.buffer(Channel.UNLIMITED)
}
