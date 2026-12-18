package com.fitnesstrainer.droid.ai

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.Serializable
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The client, driven entirely through the transport seam. No network, ever — the seam exists so
 * every rule below can be pinned against a canned response.
 *
 * Most of these encode facts about the live service that were learned by things breaking, so
 * they are the parts most likely to look arbitrary to someone tidying up later.
 */
class OpenRouterClientTest {
    /** Replies from a script, one per call, and records what it was asked. */
    private class Stub(private vararg val replies: Any) : HttpTransport {
        val bodies = mutableListOf<String>()
        val headers = mutableListOf<Map<String, String>>()
        var calls = 0

        override suspend fun send(
            url: String,
            headers: Map<String, String>,
            body: String,
        ): HttpResponse {
            bodies += body
            this.headers += headers
            val reply = replies[minOf(calls, replies.size - 1)]
            calls += 1
            return when (reply) {
                is HttpResponse -> reply
                is Exception -> throw reply
                else -> error("bad stub reply")
            }
        }
    }

    private fun ok(content: String) =
        HttpResponse(200, """{"choices":[{"message":{"content":${quote(content)}}}]}""")

    private fun quote(text: String) = buildString {
        append('"')
        text.forEach {
            when (it) {
                '"' -> append("\\\"")
                '\\' -> append("\\\\")
                '\n' -> append("\\n")
                else -> append(it)
            }
        }
        append('"')
    }

    private fun client(transport: HttpTransport, vararg steps: OpenRouterClient.Step) =
        OpenRouterClient("test-key", steps.toList(), transport)

    private val one = OpenRouterClient.Step("model-one")
    private val two = OpenRouterClient.Step("model-two")
    private val paid = OpenRouterClient.Step("model-paid", paid = true)

    // MARK: - The chain walk

    @Test
    fun `the first model that answers wins, and nothing else is asked`() = runBlocking {
        val stub = Stub(ok("hello"))
        val reply = client(stub, one, two).complete(listOf(OpenRouterClient.Message.user("hi")))
        assertEquals("hello", reply.value)
        assertEquals("model-one", reply.model)
        assertFalse(reply.fellBack)
        assertEquals(1, stub.calls)
    }

    @Test
    fun `a spent allowance moves to the next model`() = runBlocking {
        val stub = Stub(HttpResponse(429, "rate limited"), ok("second"))
        val reply = client(stub, one, two).complete(listOf(OpenRouterClient.Message.user("hi")))
        assertEquals("second", reply.value)
        assertEquals("model-two", reply.model)
        assertTrue(reply.fellBack)
    }

    @Test
    fun `a rejected key stops immediately rather than trying every model`() {
        // Six models with the same bad key just takes six times as long to say the same thing.
        val stub = Stub(HttpResponse(401, "invalid key"))
        val failure = runCatching {
            runBlocking { client(stub, one, two, paid).complete(listOf(OpenRouterClient.Message.user("hi"))) }
        }.exceptionOrNull()
        assertTrue(failure is OpenRouterException.Http)
        assertEquals(401, (failure as OpenRouterException.Http).status)
        assertEquals("only the first model should have been asked", 1, stub.calls)
    }

    @Test
    fun `a withdrawn model id comes back as 400 and must still advance the chain`() = runBlocking {
        // Verified against the live API: a withdrawn id is a 400, not the 404 you would expect.
        // Without this a single stale id stops the walk dead, at the one moment fallback exists
        // for.
        val stub = Stub(
            HttpResponse(400, """{"error":{"message":"model-one is not a valid model ID"}}"""),
            ok("recovered"),
        )
        val reply = client(stub, one, two).complete(listOf(OpenRouterClient.Message.user("hi")))
        assertEquals("recovered", reply.value)
        assertEquals(2, stub.calls)
    }

    @Test
    fun `any other 400 is our own bug and stops the walk`() {
        val stub = Stub(HttpResponse(400, """{"error":{"message":"temperature must be <= 2"}}"""))
        val failure = runCatching {
            runBlocking { client(stub, one, two).complete(listOf(OpenRouterClient.Message.user("hi"))) }
        }.exceptionOrNull()
        assertTrue(failure is OpenRouterException.Http)
        assertEquals(1, stub.calls)
    }

    @Test
    fun `when everything refuses, the preferred model's reason is the one reported`() {
        // "The free allowance is spent" is the useful sentence; "some model you have never heard
        // of returned a 500" is not.
        val stub = Stub(HttpResponse(429, "allowance spent"), HttpResponse(500, "upstream boom"))
        val failure = runCatching {
            runBlocking { client(stub, one, two).complete(listOf(OpenRouterClient.Message.user("hi"))) }
        }.exceptionOrNull()
        assertEquals(429, (failure as OpenRouterException.Http).status)
    }

    @Test
    fun `the reply says when it cost money`() = runBlocking {
        val stub = Stub(HttpResponse(429, "spent"), ok("paid answer"))
        val reply = client(stub, one, paid).complete(listOf(OpenRouterClient.Message.user("hi")))
        assertTrue(reply.paid)
        assertTrue(reply.fellBack)
    }

    @Test
    fun `an empty answer is a failure, and a retryable one`() = runBlocking {
        // A reasoning model given too small a budget returns empty content rather than an error.
        val stub = Stub(ok("   "), ok("real answer"))
        val reply = client(stub, one, two).complete(listOf(OpenRouterClient.Message.user("hi")))
        assertEquals("real answer", reply.value)
    }

    @Test
    fun `a failure reported inside a 200 body is still a failure`() = runBlocking {
        // OpenRouter reports upstream provider failures inside a successful body.
        val stub = Stub(
            HttpResponse(200, """{"error":{"message":"upstream provider is down"}}"""),
            ok("second"),
        )
        val reply = client(stub, one, two).complete(listOf(OpenRouterClient.Message.user("hi")))
        assertEquals("second", reply.value)
        assertEquals(2, stub.calls)
    }

    @Test
    fun `no key fails before any request is made`() {
        val stub = Stub(ok("never"))
        val failure = runCatching {
            runBlocking {
                OpenRouterClient("", listOf(one), stub).complete(listOf(OpenRouterClient.Message.user("hi")))
            }
        }.exceptionOrNull()
        assertTrue(failure is OpenRouterException.MissingKey)
        assertEquals(0, stub.calls)
    }

    // MARK: - What goes up

    @Test
    fun `the key travels as a bearer token`() = runBlocking {
        val stub = Stub(ok("x"))
        client(stub, one).complete(listOf(OpenRouterClient.Message.user("hi")))
        assertEquals("Bearer test-key", stub.headers.single()["Authorization"])
    }

    @Test
    fun `max tokens is floored, because a small budget returns empty content`() = runBlocking {
        val stub = Stub(ok("x"))
        client(stub, one).complete(listOf(OpenRouterClient.Message.user("hi")), maxTokens = 20)
        assertTrue(
            "asked for 20, should have sent ${OpenRouterClient.MINIMUM_TOKENS}",
            """"max_tokens":${OpenRouterClient.MINIMUM_TOKENS}""" in stub.bodies.single(),
        )
    }

    @Test
    fun `a step without schema support is not sent a schema`() = runBlocking {
        // Sending a schema to a model that lacks structured_outputs fails the request outright.
        val schema = OpenRouterClient.ResponseSchema(
            "answer",
            Json.objectSchema(mapOf("value" to Json.type("string"))),
        )
        val stub = Stub(HttpResponse(429, "spent"), ok("""{"value":"ok"}"""))
        client(
            stub,
            OpenRouterClient.Step("schema-model", supportsSchema = true),
            OpenRouterClient.Step("plain-model", supportsSchema = false),
        ).complete(listOf(OpenRouterClient.Message.user("hi")), schema = schema)

        assertTrue("response_format" in stub.bodies[0])
        assertFalse("response_format" in stub.bodies[1])
    }

    @Test
    fun `an image is carried as an inline data uri`() = runBlocking {
        val stub = Stub(ok("x"))
        client(stub, one).complete(
            listOf(OpenRouterClient.Message.user("what is this", images = listOf(byteArrayOf(1, 2, 3)))),
        )
        val body = stub.bodies.single()
        assertTrue("data:image/jpeg;base64,AQID" in body)
        assertTrue(""""type":"image_url"""" in body)
    }

    @Test
    fun `a text-only message uses the plain string form every model accepts`() = runBlocking {
        val stub = Stub(ok("x"))
        client(stub, one).complete(listOf(OpenRouterClient.Message.user("plain")))
        assertTrue(""""content":"plain"""" in stub.bodies.single())
    }

    // MARK: - Decoding what came back

    @Serializable
    private data class Answer(val value: String)

    @Test
    fun `bare json decodes`() {
        assertEquals("ok", OpenRouterClient.decode(Answer.serializer(), """{"value":"ok"}""").value)
    }

    @Test
    fun `fenced json decodes`() {
        val text = "Here you go:\n```json\n{\"value\":\"ok\"}\n```\nHope that helps!"
        assertEquals("ok", OpenRouterClient.decode(Answer.serializer(), text).value)
    }

    @Test
    fun `a fence with no language tag decodes`() {
        assertEquals(
            "ok",
            OpenRouterClient.decode(Answer.serializer(), "```\n{\"value\":\"ok\"}\n```").value,
        )
    }

    @Test
    fun `json wrapped in prose decodes from the outermost braces`() {
        val text = "I'd be happy to help! {\"value\":\"ok\"} Let me know if you need anything else."
        assertEquals("ok", OpenRouterClient.decode(Answer.serializer(), text).value)
    }

    @Test
    fun `text with no json in it fails rather than returning something wrong`() {
        val failure = runCatching {
            OpenRouterClient.decode(Answer.serializer(), "I'm sorry, I can't help with that.")
        }.exceptionOrNull()
        assertTrue(failure is OpenRouterException.Malformed)
    }
}
