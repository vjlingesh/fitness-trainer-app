package com.fitnesstrainer.droid.ui.body

import androidx.compose.ui.geometry.Offset
import com.fitnesstrainer.droid.plan.MuscleGroup
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class BodyReadingsTest {
    private fun group(id: String, name: String = id) =
        MuscleGroup(id = id, name = name, members = listOf(id))

    @Test
    fun `most recovered first`() {
        val groups = listOf(group("a"), group("b"), group("c"))
        val order = readiness(
            groups,
            heat = mapOf("a" to 0.9, "b" to 0.1, "c" to 0.5),
            lastTrained = emptyMap(),
        ).map { it.group.id }
        assertEquals(listOf("b", "c", "a"), order)
    }

    @Test
    fun `among equally recovered groups the one left alone longest comes first`() {
        val order = readiness(
            listOf(group("recent"), group("stale")),
            heat = mapOf("recent" to 0.0, "stale" to 0.0),
            lastTrained = mapOf("recent" to 1, "stale" to 12),
        ).map { it.group.id }
        assertEquals(listOf("stale", "recent"), order)
    }

    @Test
    fun `never trained sorts as the largest gap`() {
        // The decision the list exists to express: heat alone cannot separate a group that
        // recovered yesterday from one never trained, and only the second is neglected.
        val order = readiness(
            listOf(group("yesterday"), group("never")),
            heat = mapOf("yesterday" to 0.0, "never" to 0.0),
            lastTrained = mapOf("yesterday" to 1),
        ).map { it.group.id }
        assertEquals(listOf("never", "yesterday"), order)
    }

    @Test
    fun `name breaks a total tie, so the order is stable`() {
        val order = readiness(
            listOf(group("z", "Zulu"), group("a", "Alpha")),
            emptyMap(),
            emptyMap(),
        ).map { it.group.id }
        assertEquals(listOf("a", "z"), order)
    }

    @Test
    fun `a group with no reading is treated as fully recovered and never trained`() {
        val row = readiness(listOf(group("a")), emptyMap(), emptyMap()).single()
        assertEquals(0.0, row.heat, 1e-9)
        assertNull(row.days)
    }

    @Test
    fun `heat outranks days, so a hot but stale group is not offered first`() {
        val order = readiness(
            listOf(group("hot_stale"), group("cold_recent")),
            heat = mapOf("hot_stale" to 0.8, "cold_recent" to 0.0),
            lastTrained = mapOf("hot_stale" to 30, "cold_recent" to 0),
        ).map { it.group.id }
        assertEquals(listOf("cold_recent", "hot_stale"), order)
    }

    private fun regionAt(id: String, top: Float) = BodyRegion(
        id,
        false,
        listOf(Offset(0.4f, top), Offset(0.6f, top), Offset(0.5f, top + 0.1f)),
    )

    @Test
    fun `the sweep runs head to foot`() {
        // Declared foot-first on purpose: the order must come from where the muscle sits on
        // the figure, not from its place in the array, or the two plates fall out of step.
        val delays = sweepDelays(listOf(regionAt("foot", 0.80f), regionAt("head", 0.10f)))
        assertTrue(delays.getValue("head") < delays.getValue("foot"))
    }

    @Test
    fun `the sweep starts only after the outline has begun drawing`() {
        assertTrue(sweepDelays(BodyLayout.front).values.all { it >= 0.18 })
    }

    @Test
    fun `both plates start their sweeps at the same moment`() {
        // They sit side by side; a plate that started late would read as two gestures.
        assertEquals(
            sweepDelays(BodyLayout.front).values.minOrNull(),
            sweepDelays(BodyLayout.back).values.minOrNull(),
        )
    }

    @Test
    fun `a recovered group does not breathe at all`() {
        // Zero amplitude is what keeps a cold map genuinely idle rather than animating an
        // invisible change.
        assertEquals(0.0, breath(0.0), 1e-9)
        assertEquals(0.0, breath(0.2), 1e-9)
        assertEquals(0.0, breath(0.45), 1e-9)
    }

    @Test
    fun `breath rises with real debt and stays subtle`() {
        assertTrue(breath(0.6) > 0.0)
        assertTrue(breath(1.0) > breath(0.6))
        assertTrue("the breath must stay felt rather than watched", breath(1.0) <= 0.30)
    }

    // MARK: - Rolling children up

    private val cuffGroups = listOf(
        MuscleGroup(
            id = "quads",
            name = "Quads",
            side = "front",
            members = listOf("quads"),
            recoveryHours = 48
        ),
        MuscleGroup(
            id = "rotator_cuff",
            name = "Rotator Cuff",
            side = "back",
            members = listOf("rotator_cuff"),
            recoveryHours = 48
        ),
        MuscleGroup(
            id = "supraspinatus",
            name = "Supraspinatus",
            side = "back",
            members = listOf("supraspinatus"),
            recoveryHours = 48,
            parent = "rotator_cuff"
        ),
        MuscleGroup(
            id = "subscapularis",
            name = "Subscapularis",
            side = "back",
            members = listOf("subscapularis"),
            recoveryHours = 48,
            parent = "rotator_cuff"
        ),
    )

    @Test
    fun `a child never gets a row of its own`() {
        val ids = readiness(cuffGroups, emptyMap(), emptyMap()).map { it.group.id }
        assertEquals(setOf("quads", "rotator_cuff"), ids.toSet())
    }

    @Test
    fun `a parent takes the warmest of its children, not their average`() {
        // A list of what is ready to train must not call a region cold because three of its
        // four muscles are — the one just loaded decides whether the shoulder can take more.
        val rows = readiness(
            cuffGroups,
            mapOf("supraspinatus" to 0.9, "subscapularis" to 0.1, "rotator_cuff" to 0.0),
            emptyMap(),
        )
        assertEquals(0.9, rows.first { it.group.id == "rotator_cuff" }.heat, 0.001)
    }

    @Test
    fun `a parent takes the most recent training among its children`() {
        // The other direction: a region must not read as neglected because one head was
        // missed while the rest were trained yesterday.
        val rows = readiness(
            cuffGroups,
            emptyMap(),
            mapOf("supraspinatus" to 1, "subscapularis" to 9),
        )
        assertEquals(1, rows.first { it.group.id == "rotator_cuff" }.days)
    }

    @Test
    fun `a never-trained child contributes nothing rather than zero`() {
        // `lastTrained` omits a group never trained, and zero would mean "trained today".
        val rows = readiness(cuffGroups, emptyMap(), mapOf("supraspinatus" to 3))
        assertEquals(3, rows.first { it.group.id == "rotator_cuff" }.days)
    }

    @Test
    fun `a parent with nothing trained reports no days at all`() {
        val rows = readiness(cuffGroups, emptyMap(), emptyMap())
        assertNull(rows.first { it.group.id == "rotator_cuff" }.days)
    }
}
