package com.fitnesstrainer.droid.ai

/**
 * Just enough JSON to write a request body and a response schema by hand.
 *
 * A schema is an arbitrarily shaped object, which a typed serialization model has no clean way
 * to express — the iOS twin solves it with an indirect enum for the same reason. Keeping it as
 * a value rather than a type also keeps the schema readable at the call site, which is where it
 * will actually be edited.
 */
sealed interface Json {
    data class Str(val value: String) : Json

    data class Num(val value: Double) : Json

    data class Bool(val value: Boolean) : Json

    data class Arr(val values: List<Json>) : Json

    data class Obj(val fields: Map<String, Json>) : Json

    companion object {
        fun str(value: String): Json = Str(value)

        fun num(value: Number): Json = Num(value.toDouble())

        fun bool(value: Boolean): Json = Bool(value)

        fun arr(values: List<Json>): Json = Arr(values)

        fun obj(vararg fields: Pair<String, Json>): Json = Obj(fields.toMap())

        fun obj(fields: Map<String, Json>): Json = Obj(fields)

        // MARK: - Schema shorthands

        fun type(name: String, description: String? = null): Json = Obj(
            buildMap {
                put("type", Str(name))
                if (description != null) put("description", Str(description))
            },
        )

        /**
         * An object schema. Every property is required and additional ones are refused, because
         * `strict: true` demands both and a half-filled estimate is worse than none.
         */
        fun objectSchema(properties: Map<String, Json>, required: List<String>? = null): Json = Obj(
            mapOf(
                "type" to Str("object"),
                "properties" to Obj(properties),
                "required" to Arr((required ?: properties.keys.sorted()).map { Str(it) }),
                "additionalProperties" to Bool(false),
            ),
        )

        fun arraySchema(element: Json, description: String? = null): Json = Obj(
            buildMap {
                put("type", Str("array"))
                put("items", element)
                if (description != null) put("description", Str(description))
            },
        )
    }
}

/** Render to wire JSON. */
fun Json.render(): String = StringBuilder().also { write(it) }.toString()

private fun Json.write(out: StringBuilder) {
    when (this) {
        is Json.Str -> out.writeQuoted(value)
        is Json.Bool -> out.append(if (value) "true" else "false")
        is Json.Num -> {
            // A whole number renders bare: `max_tokens: 400.0` is legal JSON but reads as a
            // mistake, and some providers have been fussy about it.
            if (value == value.toLong().toDouble() && value.isFinite()) {
                out.append(value.toLong())
            } else {
                out.append(value)
            }
        }
        is Json.Arr -> {
            out.append('[')
            values.forEachIndexed { index, element ->
                if (index > 0) out.append(',')
                element.write(out)
            }
            out.append(']')
        }
        is Json.Obj -> {
            out.append('{')
            var first = true
            for ((key, element) in fields) {
                if (!first) out.append(',')
                first = false
                out.writeQuoted(key)
                out.append(':')
                element.write(out)
            }
            out.append('}')
        }
    }
}

/**
 * A JSON string literal.
 *
 * The escaping is not decoration: an API key or a model's prose can carry a quote or a newline,
 * and an unescaped one turns the request body into something the service rejects with a message
 * that quotes the offending text back at you.
 */
private fun StringBuilder.writeQuoted(value: String) {
    append('"')
    for (char in value) {
        when (char) {
            '"' -> append("\\\"")
            '\\' -> append("\\\\")
            '\n' -> append("\\n")
            '\r' -> append("\\r")
            '\t' -> append("\\t")
            '\b' -> append("\\b")
            '' -> append("\\f")
            else ->
                if (char < ' ') {
                    append("\\u").append(String.format("%04x", char.code))
                } else {
                    append(char)
                }
        }
    }
    append('"')
}
