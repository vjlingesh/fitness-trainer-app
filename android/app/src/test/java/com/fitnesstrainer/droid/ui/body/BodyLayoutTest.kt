package com.fitnesstrainer.droid.ui.body

import androidx.compose.ui.geometry.Offset
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The figure's geometry. Coordinates are ported from the iOS plate rather than redrawn, so
 * these tests are about structural invariants — a region that escapes the box, or points
 * authored out of order — not about whether the anatomy looks right. Only a screenshot can
 * answer that.
 */
class BodyLayoutTest {
    private val all = BodyLayout.front + BodyLayout.back

    @Test
    fun `both plates carry regions`() {
        assertTrue(BodyLayout.front.size >= 10)
        assertTrue(BodyLayout.back.size >= 9)
    }

    @Test
    fun `every point is inside the normalised box`() {
        for (region in all) {
            for (point in region.points) {
                assertTrue(
                    "${region.id} has a point at (${point.x}, ${point.y}) outside 0..1",
                    point.x in 0f..1f && point.y in 0f..1f,
                )
            }
        }
    }

    @Test
    fun `a region has enough points to be a shape`() {
        for (region in all) {
            assertTrue("${region.id} has ${region.points.size} points", region.points.size >= 3)
        }
    }

    @Test
    fun `no plate declares the same region twice`() {
        assertEquals(BodyLayout.front.size, BodyLayout.front.map { it.id }.toSet().size)
        assertEquals(BodyLayout.back.size, BodyLayout.back.map { it.id }.toSet().size)
    }

    @Test
    fun `no group is drawn on both plates`() {
        val onBoth = BodyLayout.front.map { it.id }.toSet()
            .intersect(BodyLayout.back.map { it.id }.toSet())
        assertEquals("a group drawn twice fills twice from one reading", emptySet<String>(), onBoth)
    }

    @Test
    fun `bounds are the extent of the points`() {
        val region = BodyRegion(
            "test",
            false,
            listOf(
                Offset(0.2f, 0.4f),
                Offset(0.6f, 0.4f),
                Offset(0.6f, 0.8f),
                Offset(0.2f, 0.8f),
            ),
        )
        assertEquals(0.2f, region.bounds.left, 1e-5f)
        assertEquals(0.4f, region.bounds.top, 1e-5f)
        assertEquals(0.4f, region.bounds.width, 1e-5f)
        assertEquals(0.4f, region.bounds.height, 1e-5f)
        assertEquals(0.4f, region.bounds.center.x, 1e-5f)
        assertEquals(0.6f, region.bounds.center.y, 1e-5f)
    }

    @Test
    fun `point in polygon finds the inside and rejects the outside`() {
        val square = listOf(
            Offset(0f, 0f),
            Offset(1f, 0f),
            Offset(1f, 1f),
            Offset(0f, 1f),
        )
        assertTrue(pointInPolygon(0.5f, 0.5f, square))
        assertTrue(pointInPolygon(0.01f, 0.99f, square))
        assertFalse(pointInPolygon(1.5f, 0.5f, square))
        assertFalse(pointInPolygon(-0.5f, 0.5f, square))
        assertFalse(pointInPolygon(0.5f, 1.5f, square))
    }

    @Test
    fun `point in polygon handles a concave shape`() {
        // An L, so the notch is genuinely outside despite sitting inside the bounding box.
        val ell = listOf(
            Offset(0f, 0f),
            Offset(0.4f, 0f),
            Offset(0.4f, 0.6f),
            Offset(1f, 0.6f),
            Offset(1f, 1f),
            Offset(0f, 1f),
        )
        assertTrue(pointInPolygon(0.2f, 0.2f, ell))
        assertTrue(pointInPolygon(0.7f, 0.8f, ell))
        assertFalse("the notch is outside", pointInPolygon(0.7f, 0.2f, ell))
    }

    @Test
    fun `a real muscle contains its own centroid`() {
        // Every authored region is convex enough for this to hold. When it fails, a region's
        // points are out of order, which draws a bowtie rather than a belly — visible on a
        // screenshot but only if someone happens to look at that muscle.
        for (region in all) {
            val cx = region.points.map { it.x }.average().toFloat()
            val cy = region.points.map { it.y }.average().toFloat()
            assertTrue(
                "${region.id} does not contain its own centroid; its points may be out of order",
                pointInPolygon(cx, cy, region.points),
            )
        }
    }

    @Test
    fun `a mirrored region stays on its own half`() {
        // Authored on the right, mirrored at draw time. A mirrored region crossing the
        // centreline would overlap its own reflection.
        for (region in all.filter { it.mirrored }) {
            assertTrue(
                "${region.id} is mirrored but reaches x=${region.bounds.left}, across the centre",
                region.bounds.left >= 0.44f,
            )
        }
    }

    @Test
    fun `every muscle sits inside the silhouette`() {
        // The failure this catches is a muscle painted onto the background — invisible in
        // every unit test that only checks ids and bounds, and easy to miss on screen because
        // it still looks like a shape in roughly the right place.
        //
        // Ported from the ios repo's `BodyMapRenderTests`, which caught exactly that when the
        // serratus was added: the outline narrows from the armpit at (0.598, 0.206) to the
        // waist at (0.575, 0.302), so a shape authored at true anatomical width ends up
        // outside the body. Nothing here would have found it — this catalog declares no
        // serratus, so the region is carried and never drawn, and `BodyMapContractTest` only
        // checks what *is* drawn. `BodyLayout` is the superset of both catalogs, so this is
        // the one place every region can be checked regardless of which app draws it.
        for (region in all) {
            for (mirrored in listOf(false, true)) {
                if (mirrored && !region.mirrored) continue
                val points = region.points.map {
                    if (mirrored) Offset(1f - it.x, it.y) else it
                }
                val midX = (points.minOf { it.x } + points.maxOf { it.x }) / 2f
                val top = points.minOf { it.y }
                val bottom = points.maxOf { it.y }
                // Centre column at three heights, inset a hair so a point exactly on the
                // boundary isn't a coin toss.
                for ((label, y) in listOf(
                    "top" to top + 0.0025f,
                    "middle" to (top + bottom) / 2f,
                    "bottom" to bottom - 0.0025f,
                )) {
                    assertTrue(
                        "${region.id}${if (mirrored) " (mirrored)" else ""} escapes the body " +
                            "at its $label, (%.3f, %.3f)".format(midX, y),
                        pointInPolygon(midX, y, BodyLayout.outline),
                    )
                }
            }
        }
    }
}
