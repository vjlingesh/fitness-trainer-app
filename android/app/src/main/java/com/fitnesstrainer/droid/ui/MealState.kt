package com.fitnesstrainer.droid.ui

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.fitnesstrainer.droid.ai.MealEstimate
import com.fitnesstrainer.droid.data.AppDatabase
import com.fitnesstrainer.droid.data.LogDao
import com.fitnesstrainer.droid.data.MealLog
import com.fitnesstrainer.droid.plan.PlanDates
import kotlinx.serialization.json.Json
import java.io.ByteArrayOutputStream
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId

@Composable
fun rememberMealLogs(date: LocalDate): List<MealLog> {
    val context = LocalContext.current
    val dao = remember { AppDatabase.get(context).logs() }
    val dayKey = PlanDates.key(date)
    val logs by remember(dayKey) { dao.mealLogs(dayKey) }.collectAsStateWithLifecycle(emptyList())
    return logs
}

private val STORED: Json = Json {
    ignoreUnknownKeys = true
    encodeDefaults = true
}

/**
 * Save what was actually eaten.
 *
 * The numbers written are the user's, not the model's — every figure stays editable — and the model's
 * original answer rides along in [MealLog.estimateJson] so the pair is the record. A later
 * re-estimate reads both.
 */
suspend fun LogDao.logMeal(
    date: LocalDate,
    slot: String,
    name: String,
    estimate: MealEstimate,
    original: MealEstimate? = null,
    at: LocalDateTime = LocalDateTime.now(),
) {
    put(
        MealLog(
            dayKey = PlanDates.key(date),
            slot = slot,
            name = name.ifBlank { estimate.described.take(60).ifBlank { slot } },
            kcal = estimate.kcal,
            proteinG = estimate.proteinG,
            carbsG = estimate.carbsG,
            fatG = estimate.fatG,
            calciumMg = estimate.calciumMg,
            described = estimate.described.takeIf { it.isNotBlank() },
            estimateJson = (original ?: estimate).let {
                runCatching { STORED.encodeToString(MealEstimate.serializer(), it) }.getOrNull()
            },
            stampedAt = at.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli(),
        ),
    )
}

/**
 * Read a picked image, downscale it, and hand back JPEG bytes.
 *
 * **Nothing is written to disk.** The bytes exist for the length of one estimate and are gone —
 * a photo of every meal is a far more sensitive record than the macros it produced, and keeping
 * it buys nothing the model's one-sentence description does not.
 *
 * Downscaled first because a modern phone photo is several megabytes, and a base64 data URI of
 * that is both slow to send and large enough that some free models refuse it outright. The long
 * edge is capped rather than the file size: what matters to the answer is that the plate is
 * legible, and 1024px is well past that.
 *
 * Returns null rather than throwing on an unreadable pick — a failed photo should fall back to
 * typing the meal in, not crash the sheet.
 */
fun readDownscaledJpeg(context: Context, uri: Uri, maxEdge: Int = 1024, quality: Int = 80): ByteArray? =
    runCatching {
        // Two passes: measure, then decode subsampled. Decoding a 12MP image at full size only
        // to shrink it is how a meal photo turns into an out-of-memory crash on a cheap phone.
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        context.contentResolver.openInputStream(uri).use { BitmapFactory.decodeStream(it, null, bounds) }
        val longest = maxOf(bounds.outWidth, bounds.outHeight)
        if (longest <= 0) return null

        var sample = 1
        while (longest / sample > maxEdge * 2) sample *= 2

        val decoded = context.contentResolver.openInputStream(uri).use { stream ->
            BitmapFactory.decodeStream(
                stream,
                null,
                BitmapFactory.Options().apply {
                    inSampleSize = sample
                }
            )
        } ?: return null

        val scale = maxEdge.toFloat() / maxOf(decoded.width, decoded.height)
        val bitmap = if (scale >= 1f) {
            decoded
        } else {
            Bitmap.createScaledBitmap(
                decoded,
                (decoded.width * scale).toInt().coerceAtLeast(1),
                (decoded.height * scale).toInt().coerceAtLeast(1),
                true,
            )
        }

        ByteArrayOutputStream().use { out ->
            bitmap.compress(Bitmap.CompressFormat.JPEG, quality, out)
            if (bitmap !== decoded) bitmap.recycle()
            decoded.recycle()
            out.toByteArray()
        }
    }.getOrNull()
