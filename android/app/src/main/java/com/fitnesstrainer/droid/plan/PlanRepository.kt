package com.fitnesstrainer.droid.plan

import android.content.Context
import kotlinx.serialization.json.Json

/**
 * Reads the bundled `plan.json` once and holds it. Read-only by design: the repo owns plan
 * data, the phone owns logs, and the only crossings are `plan export` and a log export.
 */
object PlanRepository {
    private val json = Json {
        ignoreUnknownKeys = true
        explicitNulls = false
        coerceInputValues = true
    }

    @Volatile
    private var cached: Plan? = null

    fun plan(context: Context): Plan =
        cached ?: synchronized(this) {
            cached ?: load(context).also { cached = it }
        }

    private fun load(context: Context): Plan =
        context.assets.open(ASSET).bufferedReader().use { json.decodeFromString(Plan.serializer(), it.readText()) }

    const val ASSET = "plan.json"
}
