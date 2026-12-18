package com.fitnesstrainer.droid.plan

/**
 * What a set is measured in.
 *
 * Three kinds and not two, because "no external load" and "a load with no number" are
 * different facts. A bodyweight plank has nothing to record; a band has something real to
 * record that simply is not a kilogram.
 */
enum class LoadType {
    WEIGHT,
    BAND,
    BODYWEIGHT,
    ;

    companion object {
        /** Unknown wire values fall back to WEIGHT — the shape the set logger was built for. */
        fun of(wire: String): LoadType = when (wire) {
            "band" -> BAND
            "bodyweight" -> BODYWEIGHT
            else -> WEIGHT
        }
    }
}

/**
 * A band's tension, as an ordinal rather than a number.
 *
 * **These cannot be compared across band types.** A medium loop band and a medium flat band
 * are different tensions, and the catalog makes no claim that they match — which is why a set
 * records which scale it was on as well as where on it. [ordinal] orders within one scale and
 * means nothing between two.
 */
enum class BandTension(val label: String, val short: String) {
    X_LIGHT("Extra light", "XL"),
    LIGHT("Light", "L"),
    MEDIUM("Medium", "M"),
    HEAVY("Heavy", "H"),
    X_HEAVY("Extra heavy", "XH"),
    ;

    companion object {
        fun of(wire: String?): BandTension? = entries.firstOrNull { it.name == wire }
    }
}
