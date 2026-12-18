package com.fitnesstrainer.droid.data

import androidx.room.Entity
import androidx.room.Index
import androidx.room.PrimaryKey

/**
 * One day's cycle record: whether it is a period day, and how it actually feels.
 *
 * **The severity is the operative field, not the date.** The obvious design — infer the phase
 * from the first day and prescribe an easier week — is not supported: a 2023 review found it
 * premature to say cycle phase appreciably affects strength or long-term adaptation, and
 * phase-based periodisation lacks the evidence to justify it. What does track performance is
 * self-reported symptoms and readiness. So the date is logged because the user was asked to log it
 * and because the record is worth having; the *training* responds to how the user says they feel.
 *
 * [isPeriodStart] marks day one, which is the thing `monthly.yaml` has been asking them to
 * record and which nothing in the app could hold until now.
 */
@Entity(tableName = "cycle_log", indices = [Index(value = ["dayKey"], unique = true)])
data class CycleLog(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val dayKey: String,
    /** Day one of a cycle. What makes a length computable at all. */
    val isPeriodStart: Boolean = false,
    /** NONE | MILD | MODERATE | HEAVY — see `CycleSymptoms`. */
    val symptoms: String = "NONE",
    val note: String? = null,
    val stampedAt: Long,
)
