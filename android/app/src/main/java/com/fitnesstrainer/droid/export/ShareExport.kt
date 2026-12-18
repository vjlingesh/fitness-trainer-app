package com.fitnesstrainer.droid.export

import android.content.Context
import android.content.Intent
import androidx.core.content.FileProvider
import com.fitnesstrainer.droid.data.AppDatabase
import java.io.File
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter

/**
 * The Android half of the export: write the JSON somewhere shareable, then hand it to the
 * share sheet.
 *
 * Kept apart from [LogExport] so the assembling and encoding stay pure and unit-testable.
 * Everything here needs a `Context` and none of it has logic worth testing.
 */
object ShareExport {
    private val STAMP = DateTimeFormatter.ofPattern("yyyy-MM-dd-HHmm")

    /**
     * Collect every log row and write it into `cache/exports/`.
     *
     * The cache directory is deliberate: this file is a hand-off, not a record. The database
     * is the record and it stays where it is, so the OS reclaiming an export nobody shared
     * costs nothing. Previous exports are cleared first — a folder of near-identical dumps is
     * a way to share the wrong one.
     */
    suspend fun write(context: Context, planGenerated: String, schemaVersion: Int, now: LocalDateTime): File {
        val payload = LogExport.collect(
            dao = AppDatabase.get(context).logs(),
            exportedAt = now.toString(),
            planGenerated = planGenerated,
            schemaVersion = schemaVersion,
        )
        val dir = File(context.cacheDir, "exports").apply {
            deleteRecursively()
            mkdirs()
        }
        return File(dir, "fitness-logs-${now.format(STAMP)}.json").apply {
            writeText(LogExport.encode(payload))
        }
    }

    /** A share intent for a file [write] produced. */
    fun intent(context: Context, file: File): Intent {
        val uri = FileProvider.getUriForFile(
            context,
            "${context.packageName}.fileprovider",
            file,
        )
        return Intent.createChooser(
            Intent(Intent.ACTION_SEND).apply {
                type = "application/json"
                putExtra(Intent.EXTRA_STREAM, uri)
                putExtra(Intent.EXTRA_SUBJECT, file.name)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            },
            "Share ${file.name}",
        )
    }
}
