package com.fitnesstrainer.droid.spike

import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.testTag
import io.github.sceneview.SceneView
import io.github.sceneview.rememberCollisionSystem
import io.github.sceneview.rememberEngine
import io.github.sceneview.rememberModelInstance
import io.github.sceneview.rememberModelLoader
import io.github.sceneview.rememberView

/**
 * FT-003 phase-0 render-route spike, route A (SceneView / Filament).
 *
 * Answers the three criteria in decision D3 of
 * design note `2026-08-31-ft-003-3d-body-map-design.md` (not included):
 * drag rotates the model, the meshes named in the `.glb` are addressable from code, and a tap
 * reports the node name it hit. Each is surfaced as a callback rather than drawn on screen, so
 * `SpikeSceneViewTest` can assert it instead of a human squinting at an emulator.
 *
 * Throwaway. It lives in `src/debug/` so it cannot reach a release APK, and it is deleted once
 * the spike result is recorded.
 */
@Composable
fun SpikeSceneView(
    modifier: Modifier = Modifier,
    onRotationChanged: (Float) -> Unit = {},
    onNodeTapped: (String) -> Unit = {},
    onMeshesNamed: (List<String>) -> Unit = {},
) {
    val engine = rememberEngine()
    val modelLoader = rememberModelLoader(engine)
    val modelInstance = rememberModelInstance(modelLoader, "spike_body.glb")
    var rotation by remember { mutableStateOf(0f) }

    // The DSL path leaves nodes unregistered with the collision system — confirmed by the
    // diagnostic below reporting `collisionSystem=false` while the node did have a shape. Since
    // `hitTest` runs against the collision system, every ray missed. Build the view and system
    // explicitly so the node can be attached to it by hand.
    val view = rememberView(engine)
    val collisionSystem = rememberCollisionSystem(view)

    SceneView(
        modifier =
            modifier
                .fillMaxSize()
                .testTag("spike-scene")
                .pointerInput(Unit) {
                    // Criterion 1. The angle is accumulated here rather than left to SceneView's
                    // own camera manipulator so the mapping is a value a test can read back.
                    detectDragGestures { _, drag ->
                        rotation += drag.x
                        onRotationChanged(rotation)
                    }
                },
        engine = engine,
        modelLoader = modelLoader,
        view = view,
        collisionSystem = collisionSystem,
        // Tried and ruled out: autoCenterContent = false. The suspicion was that it translates
        // the content root after load while the colliders stay behind, so every ray misses. It
        // made no difference — taps demonstrably on the rendered box still report no hit, with
        // the model in an identical screen position either way.
        onTouchEvent = { event, hitResult ->
            // Criterion 3: ray-pick returns the node under the finger, by name. Reported even
            // when the ray misses, so "no touch reached SceneView" is distinguishable from
            // "the ray hit nothing" — the drag modifier above is a candidate for swallowing
            // events before they get here.
            onNodeTapped("action=${event.action} hit=${hitResult?.node?.name ?: "none"}")
            false
        },
    ) {
        // The loader is async, so the instance is null on the first composition and the model
        // simply is not in the scene yet. The test waits for idle rather than assuming frame one.
        modelInstance?.let { instance ->
            ModelNode(
                modelInstance = instance,
                scaleToUnits = 1f,
                apply = {
                    // Criterion 2: the meshes carry the node names build.py writes, so heat can
                    // be mapped onto them by body.yaml group id.
                    onMeshesNamed(childNodes.mapNotNull { it.name })
                    // Criterion 3, unresolved. The DSL leaves nodes unregistered with the
                    // collision system, so attach them by hand and give every child mesh a shape
                    // — a hit has to report the mesh name, not the model root. The diagnostic
                    // below confirms both preconditions are then met (`collisionSystem=true`,
                    // `children-with-shape=2`) and yet every ray still reports no hit, including
                    // taps landing on the rendered box. Left in place as the evidence.
                    this.collisionSystem = collisionSystem
                    childNodes.forEach { child ->
                        child.collisionSystem = collisionSystem
                        child.collisionShape = child.collisionShape ?: collisionShape
                    }
                    onMeshesNamed(
                        listOf(
                            "diag collisionSystem=${this.collisionSystem != null}",
                            "diag children-with-shape=${childNodes.count { it.collisionShape != null }}",
                        ),
                    )
                },
            )
        }
    }
}
