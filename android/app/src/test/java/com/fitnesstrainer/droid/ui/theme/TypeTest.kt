package com.fitnesstrainer.droid.ui.theme

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Eleven steps, because a screen needing a twelfth is a screen doing too much — and because
 * sizes scattered through views drift into each other (13 and 14 competing for the same job)
 * until nothing means anything.
 */
class TypeTest {
    @Test
    fun `the scale has eleven steps`() {
        assertEquals(11, TextRole.entries.size)
    }

    @Test
    fun `the scale is strictly descending, so no two roles compete`() {
        val sizes = TextRole.entries.map { it.size }
        assertEquals(
            "roles must be declared largest first",
            sizes.sortedDescending(),
            sizes,
        )
        assertEquals(
            "two roles share a size, which is how a scale rots",
            sizes.size,
            sizes.toSet().size,
        )
    }

    @Test
    fun `the scale matches the iOS one it mirrors`() {
        assertEquals(30, TextRole.Display.size)
        assertEquals(26, TextRole.Verdict.size)
        assertEquals(22, TextRole.Title.size)
        assertEquals(18, TextRole.Heading.size)
        assertEquals(16, TextRole.RowTitle.size)
        assertEquals(15, TextRole.Body.size)
        assertEquals(14, TextRole.Callout.size)
        assertEquals(13, TextRole.Detail.size)
        assertEquals(12, TextRole.Caption.size)
        assertEquals(11, TextRole.Micro.size)
        assertEquals(10, TextRole.Tick.size)
    }

    @Test
    fun `nothing is small enough to be illegible`() {
        assertTrue(TextRole.entries.all { it.size >= 10 })
    }

    /**
     * Every slot of the typography handed to `MaterialTheme` must be a step in the scale.
     *
     * Leaving a slot unset does not leave it empty — it keeps Material's baseline, which is how
     * 57, 45, 36 and 14 sp were live in the typography this file exists to constrain. A stock
     * component reaching for `displayLarge` would have rendered at a size the scale forbids.
     */
    @Test
    fun `every typography slot is a step in the scale`() {
        val scale = TextRole.entries.map { it.size.toFloat() }.toSet()
        val slots = mapOf(
            "displayLarge" to Type.material.displayLarge,
            "displayMedium" to Type.material.displayMedium,
            "displaySmall" to Type.material.displaySmall,
            "headlineLarge" to Type.material.headlineLarge,
            "headlineMedium" to Type.material.headlineMedium,
            "headlineSmall" to Type.material.headlineSmall,
            "titleLarge" to Type.material.titleLarge,
            "titleMedium" to Type.material.titleMedium,
            "titleSmall" to Type.material.titleSmall,
            "bodyLarge" to Type.material.bodyLarge,
            "bodyMedium" to Type.material.bodyMedium,
            "bodySmall" to Type.material.bodySmall,
            "labelLarge" to Type.material.labelLarge,
            "labelMedium" to Type.material.labelMedium,
            "labelSmall" to Type.material.labelSmall,
        )
        assertEquals("Typography has 15 slots; all of them must be pinned", 15, slots.size)
        for ((name, style) in slots) {
            assertTrue(
                "$name is ${style.fontSize}, which is not a step in the scale $scale",
                style.fontSize.value in scale,
            )
        }
    }
}
