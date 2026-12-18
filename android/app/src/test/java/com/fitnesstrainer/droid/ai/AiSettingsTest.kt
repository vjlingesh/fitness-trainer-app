package com.fitnesstrainer.droid.ai

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The parts of the settings that are decisions rather than storage. Key persistence needs a
 * `Context` and is left to the device; the chain assembly and the masking are pure and are
 * where the reasoning lives.
 */
class AiSettingsTest {
    @Test
    fun `the chosen model leads the chain`() {
        val chain = AiSettings.chainFor("my/model", vision = false, allowPaid = false)
        assertEquals("my/model", chain.first().id)
    }

    @Test
    fun `the chosen model is not asked twice when it is also a fallback`() {
        // It has just refused; asking it again only wastes the time the fallback is for.
        val duplicated = AiSettings.Fallback.TEXT.first().id
        val chain = AiSettings.chainFor(duplicated, vision = false, allowPaid = false)
        assertEquals(1, chain.count { it.id == duplicated })
    }

    @Test
    fun `vision and text draw on different pools`() {
        // Reading a plate needs vision and only a handful of free models have it; a chat turn
        // needs neither vision nor a schema, so it falls through a much larger pool.
        val vision = AiSettings.chainFor("x", vision = true, allowPaid = false).map { it.id }
        val text = AiSettings.chainFor("x", vision = false, allowPaid = false).map { it.id }
        assertTrue(vision.containsAll(AiSettings.Fallback.VISION.map { it.id }))
        assertTrue(text.containsAll(AiSettings.Fallback.TEXT.map { it.id }))
        assertFalse("a text chain must not reach for a vision-only model", text == vision)
    }

    @Test
    fun `the paid step is last, and only when allowed`() {
        val allowed = AiSettings.chainFor("x", vision = false, allowPaid = true)
        assertEquals(AiSettings.Fallback.PAID.id, allowed.last().id)
        assertTrue(allowed.last().paid)
        assertEquals(1, allowed.count { it.paid })

        val refused = AiSettings.chainFor("x", vision = false, allowPaid = false)
        assertTrue("nothing in the chain may cost money", refused.none { it.paid })
    }

    @Test
    fun `only the last resort costs money`() {
        val chain = AiSettings.chainFor("x", vision = true, allowPaid = true)
        assertTrue(chain.dropLast(1).none { it.paid })
    }

    @Test
    fun `a masked key shows enough to recognise it and not enough to use it`() {
        val key = "sk-or-v1-0123456789abcdef0123456789abcdef"
        val masked = AiSettings.mask(key)
        assertTrue(masked.startsWith("sk-or-v"))
        assertTrue(masked.endsWith("cdef"))
        assertFalse("the mask must not contain the whole key", key in masked)
        assertTrue("the mask should be short", masked.length < 20)
    }

    @Test
    fun `a short key is masked away entirely rather than half-shown`() {
        assertEquals("…", AiSettings.mask("short"))
        assertEquals("…", AiSettings.mask("sk-or-v1-12"))
    }

    @Test
    fun `the default model is a free one`() {
        // The default has to take images and honour a schema, and it must not cost anything —
        // a paid default would spend money before anyone chose to.
        assertTrue(AiSettings.DEFAULT_MODEL.endsWith(":free"))
        assertFalse(AiSettings.chainFor(AiSettings.DEFAULT_MODEL, vision = true, allowPaid = false).any { it.paid })
    }
}
