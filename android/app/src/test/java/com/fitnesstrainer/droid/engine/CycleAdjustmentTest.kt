package com.fitnesstrainer.droid.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The evidence made three of these decisions, not taste, so they are pinned rather than left
 * to be "simplified" later by someone who reasons from the intuition instead.
 */
class CycleAdjustmentTest {
    @Test
    fun `a period day that feels fine changes nothing`() {
        // The whole reason severity is the trigger rather than the date. Cycle phase does not
        // appreciably affect strength; symptoms do. An automatic downgrade keyed to a date
        // takes work away on days the user felt fine.
        assertNull(CycleAdjustment.forSymptoms(CycleSymptoms.NONE))
        assertNull(CycleAdjustment.forSymptoms(CycleSymptoms.MILD))
    }

    @Test
    fun `a moderate day keeps the session and trims it`() {
        val adjustment = CycleAdjustment.forSymptoms(CycleSymptoms.MODERATE)
        assertNotNull(adjustment)
        assertTrue("the planned session should still stand", adjustment!!.keepPlanned)
        assertTrue("and it should be lighter", adjustment.lighten)
    }

    @Test
    fun `a heavy day offers the gentler session rather than crossing the day out`() {
        // Exercise reduces menstrual pain rather than aggravating it — every exercise type
        // helped in a 29-trial meta-analysis, with the gentle kind best. So a heavy day is an
        // offer of different work, not a rest day imposed.
        val adjustment = CycleAdjustment.forSymptoms(CycleSymptoms.HEAVY)
        assertNotNull(adjustment)
        assertFalse("the planned session steps aside", adjustment!!.keepPlanned)
        assertTrue(
            "it has to read as movement, not as a day off",
            adjustment.headline.contains("Mobility") || adjustment.headline.contains("walk"),
        )
    }

    @Test
    fun `the heavy day keeps strength reachable rather than removing it`() {
        // Skipping stays available and is never nagged about; so does training anyway.
        val adjustment = CycleAdjustment.forSymptoms(CycleSymptoms.HEAVY)!!
        assertTrue(adjustment.reason, adjustment.reason.contains("Strength is still"))
    }

    @Test
    fun `nothing ever proposes dropping the prehab`() {
        // Same rule as everywhere else in this plan: the rehab work is the reason the
        // programme exists, and it is unloaded anyway.
        val moderate = CycleAdjustment.forSymptoms(CycleSymptoms.MODERATE)!!
        assertTrue(moderate.reason, moderate.reason.contains("prehab stays"))
    }

    @Test
    fun `an unknown or missing symptom reads as none`() {
        // A row written by a newer build, or no row at all, must not adjust anything.
        assertEquals(CycleSymptoms.NONE, CycleSymptoms.of(null))
        assertEquals(CycleSymptoms.NONE, CycleSymptoms.of("EXCRUCIATING"))
    }
}
