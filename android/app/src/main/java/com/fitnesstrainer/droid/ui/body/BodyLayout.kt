package com.fitnesstrainer.droid.ui.body

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Path

/**
 * The body map's geometry: a drawn silhouette with muscle groups inset into it, in the manner
 * of an anatomy plate rather than a diagram of boxes.
 *
 * All coordinates are normalised (0..1 across, 0..1 down) and scaled to whatever the canvas is
 * given. Paired muscles are authored once on the right-hand side and mirrored, so the two
 * halves can never drift apart.
 *
 * **The numbers are ported, not redrawn.** They are the same values as
 * `ios/FitnessTrainer/Views/BodyMapShapes.swift`, so a correction to the anatomy stays a
 * copyable diff between the two repos.
 *
 * **This is the superset of what either catalog needs.** The two apps serve different people
 * and their `body.yaml`s have diverged — the iOS one declares a serratus group, this one declares adductors
 * instead. Rather than forking the geometry, both regions live here and each app draws only
 * the ones its own catalog names. An unused region costs nothing; a *drawn* one that no group
 * backs would sit inert forever and read as a fully recovered muscle, which is why
 * `BodyMapContractTest` checks that the drawn set is exactly the catalog's groups.
 */
data class BodyRegion(
    /** Matches a `MuscleGroup` id from `body.yaml`. */
    val id: String,
    val mirrored: Boolean,
    val points: List<Offset>,
) {
    /** Normalised bounding box, used by the sweep ordering and the selected-muscle bump. */
    val bounds: Rect
        get() = Rect(
            left = points.minOf { it.x },
            top = points.minOf { it.y },
            right = points.maxOf { it.x },
            bottom = points.maxOf { it.y },
        )
}

private fun region(id: String, mirrored: Boolean = false, points: List<Pair<Float, Float>>) =
    BodyRegion(id, mirrored, points.map { Offset(it.first, it.second) })

/**
 * Closed Catmull-Rom spline through every point, converted to cubic Béziers, so muscles read
 * as organic bellies rather than polygons.
 */
fun smoothClosed(points: List<Offset>, tension: Float = 0.22f): Path {
    val path = Path()
    if (points.isEmpty()) return path
    if (points.size <= 2) {
        path.moveTo(points[0].x, points[0].y)
        points.drop(1).forEach { path.lineTo(it.x, it.y) }
        path.close()
        return path
    }

    val count = points.size
    path.moveTo(points[0].x, points[0].y)
    for (index in 0 until count) {
        val previous = points[(index - 1 + count) % count]
        val current = points[index]
        val next = points[(index + 1) % count]
        val following = points[(index + 2) % count]

        val c1x = current.x + (next.x - previous.x) * tension
        val c1y = current.y + (next.y - previous.y) * tension
        val c2x = next.x - (following.x - current.x) * tension
        val c2y = next.y - (following.y - current.y) * tension
        path.cubicTo(c1x, c1y, c2x, c2y, next.x, next.y)
    }
    path.close()
    return path
}

/**
 * Ray-casting containment, used to decide which muscle a tap landed on.
 *
 * Tests the authored polygon rather than the smoothed spline. The spline bulges a fraction of
 * a percent outside its control points, so a tap in that sliver misses — against a muscle drawn
 * at this size that is not a real difference, and it buys hit-testing that is pure Kotlin and
 * therefore unit-testable, which converting to `android.graphics.Region` would not.
 */
fun pointInPolygon(x: Float, y: Float, polygon: List<Offset>): Boolean {
    var inside = false
    var j = polygon.size - 1
    for (i in polygon.indices) {
        val a = polygon[i]
        val b = polygon[j]
        if ((a.y > y) != (b.y > y) && x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x) {
            inside = !inside
        }
        j = i
    }
    return inside
}

object BodyLayout {
    /** Right-hand half of the standing figure, head to foot. Mirrored at draw time. */
    private val halfOutline: List<Pair<Float, Float>> = listOf(
        0.500f to 0.014f, // crown
        0.552f to 0.030f,
        0.563f to 0.072f,
        0.541f to 0.106f, // jaw
        0.532f to 0.128f, // neck
        0.598f to 0.146f, // trapezius slope
        0.663f to 0.180f, // deltoid
        0.692f to 0.222f,
        0.699f to 0.302f, // elbow
        0.712f to 0.398f,
        0.700f to 0.468f, // wrist
        0.690f to 0.512f, // hand
        0.645f to 0.506f,
        0.651f to 0.438f,
        0.640f to 0.330f,
        0.612f to 0.244f,
        0.598f to 0.206f, // armpit
        0.575f to 0.302f, // waist
        0.634f to 0.366f, // hip
        0.646f to 0.422f,
        0.601f to 0.628f, // knee
        0.616f to 0.702f, // calf
        0.566f to 0.872f, // ankle
        0.588f to 0.928f, // foot
        0.516f to 0.926f,
        0.521f to 0.860f,
        0.531f to 0.630f,
        0.500f to 0.442f, // crotch
    )

    /** The full silhouette, right half plus its mirror, scaled to the canvas. */
    /**
     * The closed figure as a normalised polygon — the same points [silhouette] scales and
     * smooths, before either happens.
     *
     * Exists so containment can be asked in a plain JVM test: [silhouette] returns a Compose
     * `Path`, which is backed by `android.graphics` and unavailable off-device, and a muscle
     * drawn outside the body is precisely the kind of mistake that is invisible until someone
     * looks at the screen.
     */
    val outline: List<Offset> = halfOutline.map { Offset(it.first, it.second) } +
        halfOutline.reversed().drop(1).dropLast(1).map { Offset(1f - it.first, it.second) }

    fun silhouette(width: Float, height: Float): Path {
        val points = halfOutline.map { Offset(it.first * width, it.second * height) } +
            halfOutline.reversed().drop(1).dropLast(1).map {
                Offset((1f - it.first) * width, it.second * height)
            }
        return smoothClosed(points, tension = 0.12f)
    }

    /** One muscle, scaled to the canvas and mirrored if asked. */
    fun regionPath(region: BodyRegion, mirrored: Boolean, width: Float, height: Float): Path =
        smoothClosed(
            region.points.map {
                Offset((if (mirrored) 1f - it.x else it.x) * width, it.y * height)
            },
        )

    val front: List<BodyRegion> = listOf(
        region(
            "front_delts",
            mirrored = true,
            points = listOf(
                0.585f to 0.156f,
                0.634f to 0.166f,
                0.659f to 0.202f,
                0.643f to 0.238f,
                0.604f to 0.228f,
                0.583f to 0.190f,
            ),
        ),
        // The middle head of the deltoid. Lower than the anatomy suggests: above y=0.16 the
        // outline is still climbing the trapezius slope from (0.598, 0.146) toward the deltoid
        // at (0.663, 0.180), so a cap drawn at true shoulder height has its top corner off the
        // body. The ios containment test caught that; this is the corrected shape.
        //
        // iOS catalog only — this one has no lateral raise. Carried here as part of the superset.
        region(
            "lateral_delts",
            mirrored = true,
            points = listOf(
                0.600f to 0.160f,
                0.632f to 0.166f,
                0.640f to 0.190f,
                0.622f to 0.204f,
                0.600f to 0.188f,
            ),
        ),
        // Not mirrored: the neck is one midline structure, not a pair. iOS catalog only.
        region(
            "neck",
            points = listOf(
                0.470f to 0.112f,
                0.530f to 0.112f,
                0.534f to 0.134f,
                0.500f to 0.144f,
                0.466f to 0.134f,
            ),
        ),
        region(
            "chest",
            mirrored = true,
            points = listOf(
                0.505f to 0.176f,
                0.574f to 0.172f,
                0.609f to 0.202f,
                0.598f to 0.246f,
                0.544f to 0.256f,
                0.505f to 0.246f,
            ),
        ),
        region(
            "biceps",
            mirrored = true,
            points = listOf(
                0.640f to 0.238f,
                0.677f to 0.248f,
                0.684f to 0.306f,
                0.659f to 0.326f,
                0.634f to 0.306f,
                0.632f to 0.262f,
            ),
        ),
        region(
            "forearms",
            mirrored = true,
            points = listOf(
                0.650f to 0.346f,
                0.689f to 0.352f,
                0.699f to 0.420f,
                0.684f to 0.464f,
                0.659f to 0.458f,
                0.649f to 0.400f,
            ),
        ),
        region(
            "abs",
            points = listOf(
                0.456f to 0.272f,
                0.544f to 0.272f,
                0.552f to 0.340f,
                0.534f to 0.378f,
                0.500f to 0.388f,
                0.466f to 0.378f,
                0.448f to 0.340f,
            ),
        ),
        // The two structures that were split out of `abs`, drawn inside it and *after* it so
        // the parent does not paint over them — the plate draws in list order, same rule the
        // cuff shapes follow. The parent still draws, because `core` is still its own member
        // and most of both catalogs tags it.
        //
        // Upper column, above the navel: the part of the wall a crunch actually shortens.
        region(
            "rectus_abdominis",
            points = listOf(
                0.468f to 0.278f,
                0.532f to 0.278f,
                0.538f to 0.318f,
                0.500f to 0.330f,
                0.462f to 0.318f,
            ),
        ),
        // A transverse band low across the abdomen, because that is how the TVA runs — a
        // corset rather than a column. Not mirrored: it is one structure crossing the midline.
        region(
            "deep_core",
            points = listOf(
                0.462f to 0.346f,
                0.538f to 0.346f,
                0.530f to 0.378f,
                0.500f to 0.386f,
                0.470f to 0.378f,
            ),
        ),
        region(
            "obliques",
            mirrored = true,
            points = listOf(
                0.552f to 0.276f,
                0.584f to 0.292f,
                0.584f to 0.342f,
                0.559f to 0.366f,
                0.547f to 0.320f,
            ),
        ),
        // Lateral ribcage, tucked under the chest and above the obliques — where the anatomy
        // plate draws the serratus fingers. Both catalogs declare the group now: this one used to
        // carry the serratus inside `traps`, so this region was carried and never drawn here.
        //
        // Sits further medial than the anatomy wants it to. The outline runs from the armpit
        // at (0.598, 0.206) to the waist at (0.575, 0.302), so the torso is *narrowing*
        // exactly where the serratus belongs, and the first draft of this shape put its
        // bounding-box centre outside the body. Caught by the ios repo's
        // `BodyMapRenderTests`, which samples the centre column; ported here because these
        // coordinates are the same numbers in both apps and a fix to one is a copyable diff
        // to the other. Nothing here would have caught it: at the time, this app drew no serratus.
        region(
            "serratus",
            mirrored = true,
            points = listOf(
                0.552f to 0.250f,
                0.585f to 0.244f,
                0.596f to 0.266f,
                0.588f to 0.288f,
                0.562f to 0.290f,
                0.548f to 0.272f,
            ),
        ),
        region(
            "hip_flexors",
            mirrored = true,
            points = listOf(
                0.506f to 0.388f,
                0.559f to 0.378f,
                0.585f to 0.408f,
                0.559f to 0.432f,
                0.510f to 0.428f,
            ),
        ),
        // Inner thigh, hugging the centreline between the crotch and the knee, medial to the
        // quads. Authored here rather than ported — the iOS plate has no adductors because its
        // catalog has no such group. Back-port these coordinates if it ever gains one.
        region(
            "adductors",
            mirrored = true,
            points = listOf(
                0.504f to 0.452f,
                0.538f to 0.446f,
                0.548f to 0.500f,
                0.542f to 0.556f,
                0.522f to 0.580f,
                0.508f to 0.520f,
            ),
        ),
        region(
            "quads",
            mirrored = true,
            points = listOf(
                0.514f to 0.438f,
                0.585f to 0.428f,
                0.624f to 0.474f,
                0.614f to 0.560f,
                0.584f to 0.614f,
                0.546f to 0.620f,
                0.520f to 0.552f,
            ),
        ),
        // The foot itself, below the ankle. The outline runs ankle (0.566, 0.872) to foot
        // (0.588, 0.928), so this sits in the narrow column between that edge and the inner
        // one at about x=0.518.
        //
        // This catalog only for now — the iOS one declares no `feet` group.
        region(
            "feet",
            mirrored = true,
            points = listOf(
                0.528f to 0.882f,
                0.566f to 0.884f,
                0.578f to 0.906f,
                0.564f to 0.920f,
                0.530f to 0.914f,
            ),
        ),
        region(
            "tibialis",
            mirrored = true,
            points = listOf(
                0.534f to 0.668f,
                0.574f to 0.668f,
                0.584f to 0.752f,
                0.569f to 0.844f,
                0.546f to 0.844f,
                0.536f to 0.752f,
            ),
        ),
    )

    val back: List<BodyRegion> = listOf(
        region(
            "traps",
            points = listOf(
                0.442f to 0.138f,
                0.558f to 0.138f,
                0.598f to 0.178f,
                0.544f to 0.226f,
                0.500f to 0.236f,
                0.456f to 0.226f,
                0.402f to 0.178f,
            ),
        ),
        // The lower fibres, over the medial border of the scapula: a pair hugging the spine,
        // below the upper trap's mass and medial to the cuff shapes, which start at x=0.518.
        // Drawn after `traps` so the larger shape does not paint over it.
        region(
            "lower_traps",
            mirrored = true,
            points = listOf(
                0.502f to 0.196f,
                0.520f to 0.200f,
                0.524f to 0.222f,
                0.510f to 0.240f,
                0.501f to 0.220f,
            ),
        ),
        region(
            "rear_delts",
            mirrored = true,
            points = listOf(
                0.588f to 0.162f,
                0.636f to 0.172f,
                0.660f to 0.206f,
                0.644f to 0.242f,
                0.606f to 0.232f,
                0.586f to 0.196f,
            ),
        ),
        // ---- The cuff, over the scapula ----
        //
        // Four small shapes in the space between the trapezius and the rear delt, plus one for
        // the whole scapula: the parent group carries the generic `rotator_cuff` tag — work
        // that loads the cuff as a unit rather than one head — so it heats in its own right
        // and needs a shape of its own. The heads draw over it.
        //
        // iOS catalog only for now; this one still folds the cuff into one group. Carried here
        // regardless, because `BodyLayout` is the superset of both and a region nobody draws
        // costs nothing.
        //
        // All five stay well inside the torso. The outline runs from the armpit at
        // (0.598, 0.206) to the waist, so anything past about x=0.590 at this height is off the
        // body — see the serratus, which learned that the hard way.
        region(
            "rotator_cuff",
            mirrored = true,
            points = listOf(
                0.524f to 0.174f,
                0.586f to 0.170f,
                0.594f to 0.208f,
                0.582f to 0.242f,
                0.532f to 0.234f,
                0.518f to 0.202f,
            ),
        ),
        region(
            "supraspinatus",
            mirrored = true,
            points = listOf(
                0.548f to 0.176f,
                0.580f to 0.172f,
                0.590f to 0.186f,
                0.578f to 0.198f,
                0.550f to 0.196f,
            ),
        ),
        region(
            "infraspinatus",
            mirrored = true,
            points = listOf(
                0.546f to 0.200f,
                0.582f to 0.196f,
                0.592f to 0.210f,
                0.580f to 0.222f,
                0.548f to 0.220f,
            ),
        ),
        region(
            "teres_minor",
            mirrored = true,
            points = listOf(
                0.552f to 0.224f,
                0.582f to 0.222f,
                0.590f to 0.232f,
                0.578f to 0.242f,
                0.554f to 0.240f,
            ),
        ),
        // Anatomically this lines the *front* of the scapula. There is no way to draw that on
        // a front view — the ribcage is in the way — so it sits medial to the others here,
        // which is where it is in depth if not in aspect.
        region(
            "subscapularis",
            mirrored = true,
            points = listOf(
                0.522f to 0.198f,
                0.550f to 0.196f,
                0.556f to 0.212f,
                0.548f to 0.226f,
                0.524f to 0.222f,
            ),
        ),
        region(
            "lats",
            mirrored = true,
            points = listOf(
                0.546f to 0.218f,
                0.599f to 0.228f,
                0.598f to 0.302f,
                0.558f to 0.336f,
                0.534f to 0.300f,
                0.532f to 0.242f,
            ),
        ),
        region(
            "mid_back",
            points = listOf(
                0.456f to 0.228f,
                0.544f to 0.228f,
                0.552f to 0.286f,
                0.500f to 0.302f,
                0.448f to 0.286f,
            ),
        ),
        region(
            "triceps",
            mirrored = true,
            points = listOf(
                0.632f to 0.238f,
                0.672f to 0.248f,
                0.681f to 0.312f,
                0.655f to 0.332f,
                0.632f to 0.302f,
            ),
        ),
        region(
            "spinal_erectors",
            points = listOf(
                0.470f to 0.302f,
                0.530f to 0.302f,
                0.536f to 0.376f,
                0.500f to 0.392f,
                0.464f to 0.376f,
            ),
        ),
        // Superior and lateral to the glute max, which is where the medius actually is — and
        // drawn *before* it, so the larger shape does not paint over it.
        region(
            "glute_medius",
            mirrored = true,
            points = listOf(
                0.556f to 0.358f,
                0.598f to 0.362f,
                0.612f to 0.386f,
                0.590f to 0.402f,
                0.556f to 0.390f,
            ),
        ),
        region(
            "glutes",
            mirrored = true,
            points = listOf(
                0.506f to 0.376f,
                0.574f to 0.372f,
                0.624f to 0.406f,
                0.619f to 0.456f,
                0.559f to 0.470f,
                0.510f to 0.450f,
            ),
        ),
        region(
            "hamstrings",
            mirrored = true,
            points = listOf(
                0.516f to 0.476f,
                0.609f to 0.470f,
                0.617f to 0.546f,
                0.589f to 0.614f,
                0.550f to 0.620f,
                0.523f to 0.546f,
            ),
        ),
        region(
            "calves",
            mirrored = true,
            points = listOf(
                0.531f to 0.668f,
                0.584f to 0.668f,
                0.594f to 0.746f,
                0.574f to 0.836f,
                0.546f to 0.836f,
                0.533f to 0.746f,
            ),
        ),
    )

    /** Every region either catalog might name. */
    val all: List<BodyRegion> = front + back
}
