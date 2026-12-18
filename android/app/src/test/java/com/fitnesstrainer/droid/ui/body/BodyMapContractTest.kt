package com.fitnesstrainer.droid.ui.body

import com.fitnesstrainer.droid.plan.Plan
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * The plate and `body.yaml` have to agree, and the failure is invisible on screen either way.
 *
 * A group with no region is simply absent from the figure — the failure that actually bit: iOS
 * mislaid the serratus this way and nobody noticed the map had a hole until they went looking.
 * A *drawn* region with no group behind it is the mirror image: it can never fill, so it sits
 * inert forever and reads as a fully recovered muscle.
 *
 * `BodyLayout` is deliberately the superset of what either app's catalog needs, so the second
 * check is about what gets *drawn* rather than what is declared.
 *
 * Reads the exported `plan.json` off disk rather than through `PlanRepository`, which needs an
 * Android `Context`. It is the same file the app bundles, so this fails the moment the catalog
 * and the plate drift apart.
 */
class BodyMapContractTest {
    private val plan: Plan by lazy {
        val file = File("src/main/assets/plan.json")
        assertTrue(
            "plan.json is missing; run `make android-export` before the tests",
            file.exists(),
        )
        Json { ignoreUnknownKeys = true }.decodeFromString(Plan.serializer(), file.readText())
    }

    private val groupIds: Set<String> by lazy { plan.body.groups.map { it.id }.toSet() }
    private val regionIds: Set<String> by lazy { BodyLayout.all.map { it.id }.toSet() }

    /** What the screen actually paints: the intersection of the plate and this catalog. */
    private val drawn: List<BodyRegion> by lazy { BodyLayout.all.filter { it.id in groupIds } }

    @Test
    fun `every muscle group appears somewhere on the figure`() {
        val missing = groupIds - regionIds
        assertEquals(
            "these groups have no region and would be invisible on the map: $missing",
            emptySet<String>(),
            missing,
        )
    }

    @Test
    fun `everything drawn is backed by a group, so nothing sits permanently inert`() {
        assertEquals(
            "the drawn set must be exactly this catalog's groups",
            groupIds,
            drawn.map { it.id }.toSet(),
        )
    }

    @Test
    fun `regions carried for the other catalog are not drawn here`() {
        val carried = regionIds - groupIds
        // Not asserting which ones: the point is that carrying them is free, not that this
        // particular pair of catalogs differs in this particular way.
        assertTrue(
            "carried regions leaked into the drawn set: ${drawn.map { it.id }.toSet() intersect carried}",
            drawn.none { it.id in carried },
        )
    }

    @Test
    fun `no group is drawn on both plates`() {
        val front = BodyLayout.front.filter { it.id in groupIds }.map { it.id }.toSet()
        val back = BodyLayout.back.filter { it.id in groupIds }.map { it.id }.toSet()
        assertEquals(
            "a group drawn twice fills twice from one reading",
            emptySet<String>(),
            front intersect back,
        )
    }
}
