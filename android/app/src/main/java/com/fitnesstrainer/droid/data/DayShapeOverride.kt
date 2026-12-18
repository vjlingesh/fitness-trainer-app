package com.fitnesstrainer.droid.data

import androidx.room.Entity
import androidx.room.Index
import androidx.room.PrimaryKey

/**
 * A one-day change to when a planned event happens.
 *
 * Keyed by `(dayKey, eventId)` so a second edit to the same event replaces rather than
 * accumulates, and an absolute stamp rather than an offset because "dinner at 8 tonight" means
 * eight o'clock — an override only ever applies to one day.
 *
 * Separate from the tick tables on purpose. A tick says "this happened, at this time"; an
 * override says "this hasn't happened and I've said when it should". `DayPlanner` treats them
 * differently — `settled` versus `moved` — and one table answering both questions would collapse
 * a distinction the planner depends on.
 */
@Entity(
    tableName = "day_shape_override",
    indices = [Index(value = ["dayKey", "eventId"], unique = true)],
)
data class DayShapeOverride(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val dayKey: String,
    /** A `day.yaml` event id, or the planner's synthetic `session.<title>`. */
    val eventId: String,
    val at: Long,
)
