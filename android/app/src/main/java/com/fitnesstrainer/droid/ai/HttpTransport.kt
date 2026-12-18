package com.fitnesstrainer.droid.ai

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/** What came back. Kept as text because every caller here parses it themselves. */
data class HttpResponse(val status: Int, val body: String)

/**
 * Anything that can carry one HTTP request. `HttpURLConnection` in the app, a stub in the tests.
 *
 * The seam exists so the client obeys the same rule as the rest of `engine/`: plain values in,
 * plain values out, nothing of its own. It is also where an on-device model would slot in later
 * without the callers knowing.
 */
interface HttpTransport {
    suspend fun send(url: String, headers: Map<String, String>, body: String): HttpResponse
}

/**
 * The real one.
 *
 * **Two timeouts, and the second is the one that matters.** `readTimeout` measures the gap
 * between packets, so a provider that trickles keepalives while it thinks never trips it — a
 * free model stalled upstream held an iOS request for over two minutes, which on a phone is
 * indistinguishable from the app being broken, and it happened at exactly the moment the
 * fallback chain was supposed to be moving on to a model that works. [withTimeout] is a true
 * wall-clock cap on the whole exchange, which is what actually bounds it.
 *
 * No OkHttp: the app carries no third-party dependencies, and the only thing it would have
 * bought here is the total-time cap that a coroutine gives for free.
 */
class HttpUrlConnectionTransport(
    private val connectMillis: Int = 15_000,
    private val readMillis: Int = 45_000,
    private val totalMillis: Long = 75_000,
) : HttpTransport {
    override suspend fun send(
        url: String,
        headers: Map<String, String>,
        body: String,
    ): HttpResponse = withTimeout(totalMillis) {
        withContext(Dispatchers.IO) {
            val connection = (URL(url).openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = connectMillis
                readTimeout = readMillis
                doOutput = true
                // Offline should fail now rather than later.
                useCaches = false
                headers.forEach { (name, value) -> setRequestProperty(name, value) }
            }
            try {
                connection.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
                val status = connection.responseCode
                // A refusal's body arrives on the error stream, and it is the useful half:
                // OpenRouter's refusals name which of several very different problems occurred.
                val stream = if (status in 200..299) connection.inputStream else connection.errorStream
                val text = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }.orEmpty()
                HttpResponse(status, text)
            } catch (io: IOException) {
                throw OpenRouterException.Transport(io.message ?: "network error")
            } finally {
                connection.disconnect()
            }
        }
    }
}
