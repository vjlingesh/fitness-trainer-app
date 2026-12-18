package com.fitnesstrainer.droid.ai

import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import java.util.Base64
import kotlinx.serialization.json.Json as KotlinJson

/**
 * What went wrong. The body travels with an HTTP failure because OpenRouter's refusals are
 * specific — an unroutable model id, a rate limit, an expired key — and a bare status code
 * would send you to the website to find out which.
 */
sealed class OpenRouterException(message: String) : Exception(message) {
    object MissingKey : OpenRouterException("No OpenRouter key. Add one in More.")

    class Transport(detail: String) : OpenRouterException(detail)

    class Http(val status: Int, val body: String) : OpenRouterException(
        when (status) {
            429 ->
                "Rate limited. Free models allow a limited number of requests a day — " +
                    "try again later, or set a paid model in More."
            else -> "OpenRouter returned $status. ${body.take(200)}"
        },
    )

    object Empty : OpenRouterException("The model returned nothing.")

    class Malformed(detail: String) : OpenRouterException("Couldn't read the model's answer. $detail")
}

/**
 * One call to OpenRouter's chat-completions endpoint.
 *
 * Values in, values out. No Room, no `now()`, no view state — which is what lets the whole thing
 * be tested against a canned response.
 */
class OpenRouterClient(
    private val apiKey: String,
    /**
     * The models to try, best first.
     *
     * A free model's daily allowance is small enough that running out mid-question is routine
     * rather than exceptional, so one id was never enough. Each step also says whether it can be
     * given a JSON schema — the free pool is split on that, and sending a schema to a model that
     * doesn't support it fails the request outright.
     */
    private val models: List<Step>,
    private val transport: HttpTransport = HttpUrlConnectionTransport(),
    private val endpoint: String = ENDPOINT,
) {
    data class Step(
        val id: String,
        /**
         * False for models without `structured_outputs`. Their JSON still arrives, fenced or
         * wrapped in prose, and [decode] handles it.
         */
        val supportsSchema: Boolean = true,
        /** True for anything that costs money, so the answer can say it was used. */
        val paid: Boolean = false,
    )

    /**
     * An answer, and which model actually produced it.
     *
     * The model travels with the reply rather than being logged and forgotten: a fallback that
     * quietly spends money, or quietly answers with a weaker model, is worse than one that says
     * so.
     */
    data class Reply<T>(val value: T, val model: String, val fellBack: Boolean, val paid: Boolean)

    data class Message(
        val role: Role,
        val text: String,
        /** JPEG bytes, sent inline as a data URI. Bytes rather than a Bitmap so this file stays free of the UI layer. */
        val images: List<ByteArray> = emptyList(),
    ) {
        enum class Role(val wire: String) { SYSTEM("system"), USER("user"), ASSISTANT("assistant") }

        companion object {
            fun system(text: String) = Message(Role.SYSTEM, text)

            fun user(text: String, images: List<ByteArray> = emptyList()) = Message(Role.USER, text, images)

            fun assistant(text: String) = Message(Role.ASSISTANT, text)
        }
    }

    /**
     * A response shape the model is asked to honour. Free models vary in how well they obey it,
     * which is why [decode] still copes with prose wrapped around the JSON.
     */
    data class ResponseSchema(val name: String, val schema: Json)

    /**
     * The assistant's reply, as text, from the first model in the chain that answers.
     *
     * Walks the chain on a *retryable* failure only — the allowance is spent, the account is out
     * of credit, the model has no provider today, the provider is down. A rejected key or a
     * request this code built wrong fails immediately, because trying six models with the same
     * bad key just takes six times as long to say the same thing.
     */
    suspend fun complete(
        messages: List<Message>,
        schema: ResponseSchema? = null,
        maxTokens: Int = 1200,
        temperature: Double = 0.2,
    ): Reply<String> {
        if (apiKey.isEmpty()) throw OpenRouterException.MissingKey
        if (models.isEmpty()) throw OpenRouterException.Transport("No model configured.")

        var firstFailure: Exception? = null
        for ((index, step) in models.withIndex()) {
            try {
                val text = ask(step, messages, schema, maxTokens, temperature)
                return Reply(text, step.id, fellBack = index > 0, paid = step.paid)
            } catch (failure: Exception) {
                if (firstFailure == null) firstFailure = failure
                // A failure that says nothing about this particular model — a rejected key, a
                // malformed request — is reported as-is and stops the walk.
                if (!isRetryable(failure)) throw failure
            }
        }
        // Everything refused. Report the preferred model's reason rather than the last resort's:
        // "the free allowance is spent" is the useful sentence, and "some model you have never
        // heard of returned a 500" is not.
        throw firstFailure ?: OpenRouterException.Empty
    }

    /** The reply, decoded into [T]. */
    suspend fun <T> complete(
        messages: List<Message>,
        serializer: KSerializer<T>,
        schema: ResponseSchema? = null,
        maxTokens: Int = 1200,
        temperature: Double = 0.2,
    ): Reply<T> {
        val reply = complete(messages, schema, maxTokens, temperature)
        return Reply(decode(serializer, reply.value), reply.model, reply.fellBack, reply.paid)
    }

    /** One model, one request. */
    private suspend fun ask(
        step: Step,
        messages: List<Message>,
        schema: ResponseSchema?,
        maxTokens: Int,
        temperature: Double,
    ): String {
        val body = requestBody(step, messages, if (step.supportsSchema) schema else null, maxTokens, temperature)
        val response = try {
            transport.send(endpoint, headers(), body)
        } catch (timeout: TimeoutCancellationException) {
            // One provider having a bad minute. The next model in the chain is often served by
            // someone else entirely, so this is worth advancing on.
            throw OpenRouterException.Transport("Timed out waiting for ${step.id}.")
        }

        if (response.status !in 200..299) {
            throw OpenRouterException.Http(response.status, response.body)
        }

        val decoded = try {
            LENIENT.decodeFromString(Completion.serializer(), response.body)
        } catch (failure: Exception) {
            throw OpenRouterException.Malformed(failure.message ?: "unreadable response")
        }
        // OpenRouter reports upstream provider failures inside a 200 body, so a null error field
        // is part of the success check rather than an edge case.
        decoded.error?.message?.let { throw OpenRouterException.Transport(it) }
        val text = decoded.choices?.firstOrNull()?.message?.content.orEmpty()
        if (text.isBlank()) throw OpenRouterException.Empty
        return text
    }

    private fun headers(): Map<String, String> = mapOf(
        "Authorization" to "Bearer $apiKey",
        "Content-Type" to "application/json",
        // OpenRouter uses these two for its own attribution page. Harmless, and they keep the
        // requests identifiable in the dashboard when a bill looks wrong.
        "HTTP-Referer" to "https://github.com/fitness-trainer",
        "X-Title" to "Fitness Trainer",
    )

    internal fun requestBody(
        step: Step,
        messages: List<Message>,
        schema: ResponseSchema?,
        maxTokens: Int,
        temperature: Double,
    ): String {
        val fields = linkedMapOf(
            "model" to Json.str(step.id),
            "max_tokens" to Json.num(maxOf(maxTokens, MINIMUM_TOKENS)),
            "temperature" to Json.num(temperature),
            "messages" to Json.arr(messages.map(::encode)),
        )
        if (schema != null) {
            fields["response_format"] = Json.obj(
                "type" to Json.str("json_schema"),
                "json_schema" to Json.obj(
                    "name" to Json.str(schema.name),
                    "strict" to Json.bool(true),
                    "schema" to schema.schema,
                ),
            )
        }
        return Json.obj(fields).render()
    }

    private fun encode(message: Message): Json {
        // A text-only message can use the string form, which every model accepts. The array form
        // is only needed once there's an image to carry.
        if (message.images.isEmpty()) {
            return Json.obj(
                "role" to Json.str(message.role.wire),
                "content" to Json.str(message.text),
            )
        }
        val parts = buildList {
            add(Json.obj("type" to Json.str("text"), "text" to Json.str(message.text)))
            message.images.forEach { image ->
                val encoded = Base64.getEncoder().encodeToString(image)
                add(
                    Json.obj(
                        "type" to Json.str("image_url"),
                        "image_url" to Json.obj("url" to Json.str("data:image/jpeg;base64,$encoded")),
                    ),
                )
            }
        }
        return Json.obj("role" to Json.str(message.role.wire), "content" to Json.arr(parts))
    }

    @Serializable
    private data class Completion(
        val choices: List<Choice>? = null,
        val error: Failure? = null,
    ) {
        @Serializable
        data class Choice(val message: Content = Content())

        @Serializable
        data class Content(val content: String? = null)

        @Serializable
        data class Failure(val message: String? = null)
    }

    companion object {
        const val ENDPOINT = "https://openrouter.ai/api/v1/chat/completions"

        /**
         * Below this, a reasoning model spends the whole budget thinking and returns **empty
         * content** rather than an error — verified live against three of the free fallbacks,
         * all of which answer normally at a realistic budget and return nothing at twenty
         * tokens. Silently raising a too-small ceiling beats an unexplained empty answer.
         */
        const val MINIMUM_TOKENS = 400

        private val LENIENT = KotlinJson {
            ignoreUnknownKeys = true
            isLenient = true
        }

        /**
         * Worth asking the next model about.
         *
         * A 402 is an empty account and a 404 is a model with no provider routing it today; both
         * are about *this* model rather than about the request, so the next one may well work. A
         * 401 is the key, and no other model will like it better.
         */
        fun isRetryable(error: Throwable): Boolean = when (error) {
            is OpenRouterException.Http -> when {
                // A withdrawn or renamed id comes back as a 400, not the 404 you'd expect —
                // verified against the live API. Without this a single stale id in the chain
                // stops the walk dead, which is the one moment the fallback exists for.
                error.status == 400 -> namesABadModel(error.body)
                else ->
                    error.status == 429 ||
                        error.status == 402 ||
                        error.status == 404 ||
                        error.status in 500..599
            }
            // Includes an upstream provider failure reported inside a 200 body, and a timeout.
            is OpenRouterException.Transport -> true
            // A model that answered with nothing, or with something unreadable, has failed at
            // the only thing being asked of it. The next one gets a turn.
            is OpenRouterException.Empty, is OpenRouterException.Malformed -> true
            is OpenRouterException.MissingKey -> false
            else -> false
        }

        /**
         * Whether a 400 is about the model rather than about the request. Every other 400 is
         * this code's fault, and retrying it just fails five more times.
         */
        private fun namesABadModel(body: String): Boolean {
            val text = body.lowercase()
            return "not a valid model" in text ||
                "no endpoints found" in text ||
                "no allowed providers" in text
        }

        /**
         * Pull a [T] out of whatever the model actually said.
         *
         * A model that honours the schema returns bare JSON and the first attempt works. The free
         * ones often don't: they fence it in triple backticks, or open with a sentence about how
         * happy they are to help. Rather than fail the whole estimate on punctuation, take the
         * outermost braces and try again.
         */
        fun <T> decode(serializer: KSerializer<T>, text: String): T {
            val candidates = listOfNotNull(text, fenced(text), braced(text))
            var last: Exception? = null
            for (candidate in candidates) {
                val trimmed = candidate.trim()
                if (trimmed.isEmpty()) continue
                try {
                    return LENIENT.decodeFromString(serializer, trimmed)
                } catch (failure: Exception) {
                    last = failure
                }
            }
            throw OpenRouterException.Malformed(last?.message ?: "no JSON in the reply")
        }

        /** The body of a ``` fence, if there is one. */
        internal fun fenced(text: String): String? {
            val open = text.indexOf("```")
            if (open < 0) return null
            var start = open + 3
            // The fence's language tag, when present, runs to the end of that line.
            if (start < text.length && text[start] != '\n') {
                val newline = text.indexOf('\n', start)
                if (newline < 0) return null
                start = newline + 1
            } else {
                start += 1
            }
            if (start > text.length) return null
            val close = text.indexOf("```", start)
            return if (close < 0) text.substring(start) else text.substring(start, close)
        }

        /** Everything from the first brace to the last. */
        internal fun braced(text: String): String? {
            val first = text.indexOf('{')
            val last = text.lastIndexOf('}')
            return if (first in 0..<last) text.substring(first, last + 1) else null
        }
    }
}
