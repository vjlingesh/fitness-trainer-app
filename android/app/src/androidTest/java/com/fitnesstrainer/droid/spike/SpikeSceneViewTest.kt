package com.fitnesstrainer.droid.spike

import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/**
 * FT-003 phase-0 spike, route A — the three acceptance criteria, asserted rather than eyeballed.
 *
 * What a human is still needed for is whether the anatomy reads as a body and whether it feels
 * smooth. That is a phase-2 question about quality; these are the correctness questions, and
 * they are mechanical.
 */
class SpikeSceneViewTest {
    @get:Rule
    val rule = createComposeRule()

    @Test
    fun dragRotatesTheModel() {
        var rotation = 0f
        rule.setContent { SpikeSceneView(onRotationChanged = { rotation = it }) }
        rule.onNodeWithTag("spike-scene").performTouchInput { swipeLeft() }
        rule.waitForIdle()
        assertNotEquals("a horizontal swipe should have rotated the model", 0f, rotation)
    }

    @Test
    fun dragDirectionIsSigned() {
        val samples = mutableListOf<Float>()
        rule.setContent { SpikeSceneView(onRotationChanged = { samples.add(it) }) }
        rule.onNodeWithTag("spike-scene").performTouchInput { swipeLeft() }
        rule.waitForIdle()
        assertTrue("a leftward swipe should rotate negatively", samples.last() < 0f)
    }

    @Test
    fun theGlbsMeshesAreAddressableByName() {
        var names = emptyList<String>()
        rule.setContent { SpikeSceneView(onMeshesNamed = { names = it }) }
        rule.waitForIdle()
        assertTrue(
            "expected the chest and quads nodes build.py named, got $names",
            names.containsAll(listOf("chest", "quads")),
        )
    }
}
