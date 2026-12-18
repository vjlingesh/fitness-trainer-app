package com.fitnesstrainer.droid.data

import androidx.room.Entity
import androidx.room.Index
import androidx.room.PrimaryKey

/**
 * One morning's bioimpedance scale reading. Room twin of ios's ScaleReading @Model.
 *
 * Only [weightLb] and [bodyFatPct] are required, matching the scale's own "Manual Input"
 * screen. [bmrKcal] is stored for reference only — EnergyTarget reads the catalog's measured
 * RMR, never the scale's own regression-based estimate.
 */
@Entity(tableName = "scale_log", indices = [Index(value = ["dayKey"])])
data class ScaleLog(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val dayKey: String,
    val stampedAt: Long,
    val weightLb: Double,
    val bodyFatPct: Double,
    val bmiPct: Double? = null,
    val fatFreeWeightLb: Double? = null,
    val subcutaneousFatPct: Double? = null,
    val visceralFat: Int? = null,
    val bodyWaterPct: Double? = null,
    val skeletalMusclePct: Double? = null,
    val boneMassLb: Double? = null,
    val bmrKcal: Int? = null,
    val muscleMassLb: Double? = null,
    val proteinPct: Double? = null,
    val metabolicAge: Int? = null,
    /** "manual" | "health" */
    val source: String,
)
