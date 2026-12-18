package com.fitnesstrainer.droid.ui.body

import androidx.compose.ui.graphics.Color
import com.fitnesstrainer.droid.plan.MuscleGroup
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The twin of ios's `BodyMeshPayloadTests`.
 *
 * The page paints and never computes: `heat(t, dark)` is tuned by eye and pinned by
 * `PaletteTest` / `HeatRampTest`, and a JavaScript reimplementation would be a third copy that
 * no test pins. These assertions keep the colour on this side of the bridge.
 */
class BodyMeshPayloadTest {
    private val groups =
        listOf(
            MuscleGroup(id = "chest", name = "Chest", side = "front", members = listOf("chest")),
            MuscleGroup(
                id = "deep_core",
                name = "Deep Core",
                side = "front",
                members = listOf("deep_core"),
                parent = "abs",
            ),
        )

    @Test
    fun `every group gets a colour`() {
        val colours = BodyMeshPayload.colours(mapOf("chest" to 1.0), groups, dark = true)
        assertEquals(setOf("chest", "deep_core"), colours.keys)
    }

    @Test
    fun `a group with no heat is still painted`() {
        assertEquals(2, BodyMeshPayload.colours(emptyMap(), groups, dark = true).size)
    }

    @Test
    fun `colours are hex triplets`() {
        val colours = BodyMeshPayload.colours(mapOf("chest" to 0.5), groups, dark = true)
        colours.forEach { (id, hex) ->
            assertEquals("$id -> $hex", 7, hex.length)
            assertTrue("$id -> $hex", hex.startsWith("#"))
            hex.drop(1).toInt(16)
        }
    }

    /** The FT-024 bug in miniature: hot and cold must not paint the same colour. */
    @Test
    fun `hot and cold differ`() {
        val colours =
            BodyMeshPayload.colours(mapOf("chest" to 1.0, "deep_core" to 0.0), groups, dark = true)
        assertNotEquals(colours["chest"], colours["deep_core"])
    }

    /** Heat is raw debt and the map wants `shown()`. Two hits and three hits are not the same. */
    @Test
    fun `the ramp is not clamped`() {
        val two = BodyMeshPayload.colours(mapOf("chest" to 2.0), groups, dark = true)["chest"]
        val three = BodyMeshPayload.colours(mapOf("chest" to 3.0), groups, dark = true)["chest"]
        assertNotEquals(two, three)
    }

    /**
     * `heat(t, dark)` takes the flag with no default because the two schemes were tuned
     * separately. A payload built for the wrong scheme paints the map with the other theme's ramp.
     */
    @Test
    fun `light and dark produce different colours`() {
        val light = BodyMeshPayload.colours(mapOf("chest" to 1.0), groups, dark = false)
        val dark = BodyMeshPayload.colours(mapOf("chest" to 1.0), groups, dark = true)
        assertNotEquals(light["chest"], dark["chest"])
    }

    @Test
    fun `json is sorted so a repaint is recognisable`() {
        val json = BodyMeshPayload.json(mapOf("deep_core" to "#00ff00", "chest" to "#ff0000"))
        assertEquals("""{"chest":"#ff0000","deep_core":"#00ff00"}""", json)
    }

    @Test
    fun `deep groups are listed for the layer toggle`() {
        assertEquals(listOf("deep_core"), BodyMeshPayload.deepGroupIds(groups))
    }

    @Test
    fun `surface groups are not deep`() {
        assertFalse(BodyMeshPayload.deepGroupIds(groups).contains("chest"))
    }

    /**
     * The paper lift, which is what stops a fully recovered body reading as a black silhouette
     * on a light page.
     *
     * The map takes the dark ramp in both themes — the light ramp's cold end is nearly the paper
     * and would erase every untrained group — so on paper the dark ramp is raised towards the
     * page instead. A recovered group is the case that matters, because it is the ramp's darkest
     * value and the one most of the figure is wearing most of the time.
     */
    @Test
    fun `the paper lift raises a recovered group towards the page and leaves dark mode alone`() {
        val paper = Color(0xFFF9F5F4)
        val flat = BodyMeshPayload.colours(emptyMap(), groups, dark = true)["chest"]
        val lifted = BodyMeshPayload.colours(
            emptyMap(),
            groups,
            dark = true,
            lift = BodyMeshPayload.PAPER_LIFT,
            page = paper,
        )["chest"]

        assertNotEquals("the lift has to actually move the colour", flat, lifted)
        assertTrue(
            "a lifted recovered group is lighter than the ramp's own cold end",
            luminance(lifted!!) > luminance(flat!!),
        )
        assertTrue(
            "and still far from the page, or it stops being a muscle",
            luminance(lifted) < luminance("#f9f5f4") - 0.2,
        )
        assertEquals(
            "a zero lift is the ramp untouched, which is what dark mode passes",
            flat,
            BodyMeshPayload.colours(emptyMap(), groups, dark = true, lift = 0f, page = paper)["chest"],
        )
    }

    /** Rough perceptual weight, enough to say "lighter than" without pulling in a colour library. */
    private fun luminance(hex: String): Double {
        val v = hex.removePrefix("#").toLong(16)
        val r = (v shr 16 and 0xFF) / 255.0
        val g = (v shr 8 and 0xFF) / 255.0
        val b = (v and 0xFF) / 255.0
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }
}
