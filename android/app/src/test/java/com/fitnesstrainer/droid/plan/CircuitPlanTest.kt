package com.fitnesstrainer.droid.plan

import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Circuits and prescribed doses, both added to the wire at schemaVersion 8.
 *
 * Every field on this side carries a default, which is what makes an older plan still decode —
 * and is also why a renamed wire key is invisible: `circuits` would simply be empty and the
 * screen would show ungrouped rows with nothing to say anything went wrong. This reads the
 * exported file off disk, like `PeriodicPlanTest`, and asserts the data is actually there.
 */
class CircuitPlanTest {
    private val plan: Plan by lazy {
        val file = File("src/main/assets/plan.json")
        assertTrue(
            "plan.json is missing; run `make android-export` before the tests",
            file.exists(),
        )
        Json { ignoreUnknownKeys = true }.decodeFromString(Plan.serializer(), file.readText())
    }

    private val slots: List<Slot>
        get() = plan.phases.flatMap { phase -> phase.week.flatMap { it.slots } }

    @Test
    fun `the bundled plan carries its prescribed circuits`() {
        val grouped = slots.filter { it.circuits.isNotEmpty() }
        assertTrue("no circuits decoded", grouped.isNotEmpty())
        val circuit = grouped.first().circuits.first()
        assertTrue("a circuit decoded without a name", circuit.name.isNotBlank())
        assertTrue("a circuit decoded with no movements", circuit.exerciseIds.isNotEmpty())
    }

    @Test
    fun `a circuit only names movements the slot already has`() {
        // The same rule the exporter enforces, checked on this side of the wire: a circuit id
        // the slot doesn't contain would render a movement that logs nothing.
        for (slot in slots.filter { it.circuits.isNotEmpty() }) {
            val named = slot.circuits.flatMap { it.exerciseIds }
            assertTrue(
                "${slot.title}: a circuit names a movement outside the slot",
                slot.exerciseIds.containsAll(named),
            )
            assertEquals(
                "${slot.title}: a movement appears in two circuits",
                named.size,
                named.distinct().size,
            )
        }
    }

    @Test
    fun `every circuit movement resolves in the catalog`() {
        val byId = plan.exercisesById
        for (slot in slots) {
            for (circuit in slot.circuits) {
                for (id in circuit.exerciseIds) {
                    assertTrue("$id is in a circuit but not in the catalog", byId.containsKey(id))
                }
            }
        }
    }
}
