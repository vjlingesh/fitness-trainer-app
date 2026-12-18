package com.fitnesstrainer.droid.ui.body

import com.fitnesstrainer.droid.plan.MuscleGroup
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * The 3D body map's contract: every `body.yaml` group id is a node in `body.glb`, and every node
 * is a group id.
 *
 * The Python suite asserts the same mapping at build time against `mesh_map.yaml`. This is the
 * app-side half, and it is the one that catches the failure that reaches a phone: the asset in
 * `assets/bodymesh/` disagreeing with the catalog in `assets/plan.json`. A group with no mesh is a
 * region that can never light; a mesh with no group never fills and reads as fully recovered.
 * `BodyMapContractTest` made the same pair of assertions about the 2D regions.
 *
 * Both files are read straight off disk rather than through Android's AssetManager, so this stays
 * a JVM test — the module has no instrumented suite. Parsed with kotlinx.serialization rather than
 * org.json, which is a stub in unit tests and throws "not mocked" on every call.
 */
class BodyMeshContractTest {
    private val assets = File("src/main/assets")

    /**
     * Context geometry — bone and filler muscle — is namespaced `ctx_` and deliberately has no
     * group behind it. It fills the neck, hips, ankles, hands and feet so the body is not full of
     * holes. The join is asserted over the trainable nodes only.
     */
    private fun meshNames(): Set<String> = allNodeNames().filterNot { it.startsWith("ctx_") }.toSet()

    @Test
    fun `context geometry is present`() {
        val context = allNodeNames().filter { it.startsWith("ctx_") }
        assertTrue("no context geometry: the model will have visible gaps", context.isNotEmpty())
    }

    private fun allNodeNames(): Set<String> {
        val bytes = File(assets, "bodymesh/body.glb").readBytes()
        // glb: a 12-byte header, then a length-prefixed JSON chunk. The Swift and Python halves
        // walk the same bytes, so all three agree on what "a node name" is.
        val length = ByteBuffer.wrap(bytes, 12, 4).order(ByteOrder.LITTLE_ENDIAN).int
        val root = Json.parseToJsonElement(String(bytes, 20, length, Charsets.UTF_8)).jsonObject
        return root["meshes"]!!.jsonArray
            .mapNotNull { it.jsonObject["name"]?.jsonPrimitive?.content }
            .toSet()
    }

    private fun groupIds(): Set<String> {
        val plan = Json.parseToJsonElement(File(assets, "plan.json").readText()).jsonObject
        return plan["body"]!!.jsonObject["groups"]!!.jsonArray
            .map { it.jsonObject["id"]!!.jsonPrimitive.content }
            .toSet()
    }

    @Test
    fun `every group id has a mesh`() {
        val missing = groupIds() - meshNames()
        assertTrue("groups with no mesh: ${missing.sorted()}", missing.isEmpty())
    }

    @Test
    fun `every mesh maps back to a group id`() {
        val orphans = meshNames() - groupIds()
        assertTrue("meshes with no group: ${orphans.sorted()}", orphans.isEmpty())
    }

    /** Decision D1: the deep structures must actually be present, not quietly dropped. */
    @Test
    fun `the deep structures are present`() {
        val names = meshNames()
        val groups = groupIds()
        val deep = BodyMeshPayload.deepGroupIds(groups.map { MuscleGroup(id = it) })
        deep.forEach { assertTrue("$it has no mesh", it in names) }
    }
}
