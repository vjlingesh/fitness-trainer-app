package com.fitnesstrainer.droid.ui.body

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import com.fitnesstrainer.droid.engine.MuscleHeat
import com.fitnesstrainer.droid.plan.MuscleGroup
import com.fitnesstrainer.droid.ui.theme.heat

/**
 * What the 3D body map sends across the bridge to its web shell. Twin of ios's
 * `BodyMeshPayload.swift`.
 *
 * **The page paints; it never computes.** [heat] is tuned by eye and pinned by `PaletteTest` and
 * `HeatRampTest`, and `MuscleHeat.shown` is the same compression the 2D plate used — a second
 * implementation of either in JavaScript would be a third copy of the ramp that no test pins.
 */
object BodyMeshPayload {
    /**
     * `body.yaml` group id to `#rrggbb`, for every group — heated or not.
     *
     * [dark] has no default on purpose: [heat] takes the flag explicitly because the two schemes
     * were tuned separately, and a default that is right half the time is worse than an argument.
     * `heat` is raw debt, so it goes through [MuscleHeat.shown] first — clamping instead would
     * cost the ramp its top half (FT-024).
     */
    fun colours(
        heatByGroup: Map<String, Double>,
        groups: List<MuscleGroup>,
        dark: Boolean,
        /**
         * How far to lift the ramp towards the page it is being painted on, 0 for not at all.
         *
         * The map takes the **dark** ramp in both themes — its cold end is what a recovered
         * muscle is painted, and the light ramp's cold end is nearly the paper, so on a light
         * page every untrained group would vanish. But the dark ramp's cold end is `INERT_DARK`,
         * which on paper crushes the whole musculature into a silhouette: correct, and much too
         * heavy for the ground it is standing on.
         *
         * So light mode takes the dark ramp lifted a third of the way to the paper. It stays one
         * ramp with one cold end and one hot end, ordered the same way, and lifting it is a
         * statement about the ground rather than about recovery — which is why it is a parameter
         * here and not a third branch inside `heat`, where it would be a third tuning nobody can
         * see the other two from.
         */
        lift: Float = 0f,
        page: Color = Color.White,
    ): Map<String, String> =
        groups.associate { group ->
            val shown = MuscleHeat.shown(heatByGroup[group.id] ?: 0.0)
            group.id to lerp(heat(shown.toFloat(), dark), page, lift).toHex()
        }

    /**
     * The lift light mode asks for.
     *
     * Just under half: enough that a recovered group is a soft warm grey rather than a weight on
     * the page, and short of the point where a *recovering* group turns dusty and the ramp stops
     * having a top. A third was tried first and still read as heavy against paper.
     *
     * The oxide end survives it because chroma is squared into the ramp — the hot end has far
     * more saturation to lose than the cold end has darkness.
     */
    const val PAPER_LIFT = 0.46f

    /**
     * Sorted, so an unchanged payload serialises identically and a repaint that changes nothing is
     * recognisable as such.
     */
    fun json(colours: Map<String, String>): String =
        colours.keys.sorted().joinToString(",", "{", "}") { "\"$it\":\"${colours[it]}\"" }

    /**
     * The structures hidden until the deep layer is asked for — spec decision D1. These are the ids
     * with no honest surface representation: the cuff heads, the TVA, the psoas, the glute medius.
     * Folding them onto a surface mesh is what FT-023's split existed to stop.
     */
    fun deepGroupIds(groups: List<MuscleGroup>): List<String> =
        groups.map { it.id }.filter { it in DEEP_IDS }.sorted()

    private val DEEP_IDS =
        setOf(
            "supraspinatus",
            "infraspinatus",
            "subscapularis",
            "teres_minor",
            "rotator_cuff",
            "deep_core",
            "neck",
            "tibialis",
            "spinal_erectors",
            "hip_flexors",
            "glute_medius",
        )
}

/**
 * `#rrggbb`, for handing a colour to the body map's web shell.
 *
 * The only place a theme colour becomes a CSS string, so the ramp stays the single source of truth.
 */
private fun androidx.compose.ui.graphics.Color.toHex(): String {
    val r = (red * 255).toInt().coerceIn(0, 255)
    val g = (green * 255).toInt().coerceIn(0, 255)
    val b = (blue * 255).toInt().coerceIn(0, 255)
    return "#%02x%02x%02x".format(r, g, b)
}
