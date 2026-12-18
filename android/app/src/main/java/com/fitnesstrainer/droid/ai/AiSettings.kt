package com.fitnesstrainer.droid.ai

import android.content.Context
import android.content.SharedPreferences

/**
 * The key and the model id — the two things the AI features need that aren't in the plan.
 *
 * **The key never goes near Room.** The log export walks the database, so a key in a row would
 * ride out of the app the first time a log was shared. It lives in its own `SharedPreferences`
 * file instead, which is app-private and — see `backup_rules.xml` and
 * `data_extraction_rules.xml` — explicitly excluded from cloud backup and device transfer. The
 * exclusion is written out rather than left implicit: the rules are include-only today, so
 * prefs are already skipped, but that is an accident of how they happen to be phrased and the
 * next person to add a `sharedpref` include would start shipping the key to Google Drive.
 *
 * `EncryptedSharedPreferences` was considered and rejected: it needs
 * `androidx.security:security-crypto`, which is either a 1.0.0 built on deprecated Keystore
 * APIs or a 1.1.0 that has been in alpha for years. What it buys on a non-rooted device is
 * protection from other apps reading the file, which app-private storage already gives; what it
 * does not buy is protection from the backup path, which was the real hole. Revisit if 1.1
 * stabilises.
 *
 * Read on demand rather than held in state — a secret in a `mutableStateOf` ends up in view
 * state, and view state ends up in snapshots.
 */
class AiSettings(context: Context) {
    private val prefs: SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    init {
        // The build-time seed from `.env` is copied in once and then ignored: after this the
        // prefs are the store of record, so clearing the key in the app isn't undone by the
        // next build.
        if (prefs.getString(KEY, null).isNullOrEmpty() && Secrets.OPENROUTER_API_KEY.isNotEmpty()) {
            prefs.edit().putString(KEY, Secrets.OPENROUTER_API_KEY).apply()
        }
    }

    val hasKey: Boolean get() = !apiKey.isNullOrEmpty()

    /** The key itself. Never cached, never held in composition state. */
    val apiKey: String? get() = prefs.getString(KEY, null)?.takeIf { it.isNotEmpty() }

    fun setKey(value: String) {
        prefs.edit().putString(KEY, value.trim()).apply()
    }

    fun clearKey() {
        prefs.edit().remove(KEY).apply()
    }

    /** Enough of the key to recognise which one is installed, and not enough to use it. */
    val maskedKey: String? get() = apiKey?.let(::mask)

    var model: String
        get() = prefs.getString(MODEL, null) ?: DEFAULT_MODEL
        set(value) = prefs.edit().putString(MODEL, value).apply()

    /**
     * Whether an exhausted free allowance may spend money rather than fail.
     *
     * On by default, because the alternative is a coach that stops working for the rest of the
     * day. Every answer carries the model that produced it, so a day that quietly fell through
     * to the paid step is visible rather than only showing up on a bill.
     */
    var allowPaidFallback: Boolean
        get() = prefs.getBoolean(PAID, true)
        set(value) = prefs.edit().putBoolean(PAID, value).apply()

    /**
     * The chain to try, best first: the chosen model, then the free pool that can do the job,
     * then — if allowed — one that costs money.
     *
     * The chosen model is filtered out of the fallbacks so it isn't asked twice when it has just
     * refused.
     */
    fun chain(vision: Boolean): List<OpenRouterClient.Step> =
        chainFor(model, vision, allowPaidFallback)

    /**
     * A client ready to send, or null when there's no key. Callers treat null as "the AI half is
     * missing" and fall back to manual entry rather than showing an error.
     */
    fun client(vision: Boolean, transport: HttpTransport = HttpUrlConnectionTransport()): OpenRouterClient? {
        val key = apiKey ?: return null
        return OpenRouterClient(key, chain(vision), transport)
    }

    /**
     * Where to go when the preferred model won't answer.
     *
     * A free model's daily allowance runs out, and it runs out mid-question. Verified against
     * `https://openrouter.ai/api/v1/models`: filter on zero pricing for both prompt and
     * completion, then on `image` in `input_modalities` and `structured_outputs` in
     * `supported_parameters` before changing any of this.
     *
     * Two chains, because the two features need different things. Reading a plate needs vision,
     * and only a handful of free models have it. A chat turn needs neither vision nor a schema,
     * so it can fall back through the much larger free text pool — which is why the coach should
     * almost never reach the paid step.
     */
    object Fallback {
        /**
         * Vision-capable. `openrouter/free` is a router across the free pool, so it's the last
         * free thing worth trying — it may find capacity when a named model can't.
         */
        val VISION = listOf(
            OpenRouterClient.Step("google/gemma-4-31b-it:free", supportsSchema = false),
            OpenRouterClient.Step("openrouter/free"),
            OpenRouterClient.Step("nvidia/nemotron-nano-12b-v2-vl:free", supportsSchema = false),
        )

        /** Text only, ordered roughly by how good the answer is likely to be. */
        val TEXT = listOf(
            OpenRouterClient.Step("nvidia/nemotron-3-super-120b-a12b:free", supportsSchema = false),
            OpenRouterClient.Step("openai/gpt-oss-20b:free", supportsSchema = false),
            OpenRouterClient.Step("openrouter/free"),
            OpenRouterClient.Step("inclusionai/ling-3.0-flash:free", supportsSchema = false),
        )

        /** The last resort, and the only step that costs anything. */
        val PAID = OpenRouterClient.Step("anthropic/claude-sonnet-5", paid = true)
    }

    companion object {
        /**
         * A free model that takes images *and* honours a JSON schema — the two things the meal
         * estimator can't work without. It is also a small model, so its portion estimates are a
         * first draft rather than an answer, which is why every number it produces stays
         * editable.
         */
        const val DEFAULT_MODEL = "google/gemma-4-26b-a4b-it:free"

        /** Its own file, so the backup exclusion can name it. */
        const val PREFS = "fitness_trainer_secrets"
        private const val KEY = "openrouter.apiKey"
        private const val MODEL = "ai.model"
        private const val PAID = "ai.allowPaidFallback"

        /**
         * The chain assembly, as a pure function so it can be tested without a `Context`.
         *
         * The chosen model leads and is filtered out of the fallbacks, so it isn't asked twice
         * when it has just refused.
         */
        fun chainFor(
            model: String,
            vision: Boolean,
            allowPaid: Boolean,
        ): List<OpenRouterClient.Step> = buildList {
            add(OpenRouterClient.Step(model))
            addAll((if (vision) Fallback.VISION else Fallback.TEXT).filter { it.id != model })
            if (allowPaid) add(Fallback.PAID)
        }

        /** Enough of a key to recognise it, and not enough to use it. */
        fun mask(key: String): String =
            if (key.length <= 11) "…" else "${key.take(7)}…${key.takeLast(4)}"
    }
}
