package com.fitnesstrainer.droid.spike

import android.os.Bundle
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent

/**
 * FT-003 spike host. Runs [SpikeSceneView] in an ordinary Activity, outside any test harness.
 *
 * Exists to tell two failure causes apart. The instrumented tests abort inside Filament with
 * "This thread has not been adopted", on both a SwiftShader and a Metal-backed emulator — so the
 * GPU is ruled out. The remaining suspect is the Compose test rule, whose test dispatcher is not
 * the thread Filament adopted. If the scene survives here, the library works and it is the test
 * harness that needs a different approach; if it aborts here too, route A is out on Android.
 *
 * Debug-only, throwaway, deleted with the rest of the spike.
 */
class SpikeActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            SpikeSceneView(
                onRotationChanged = { Log.i(TAG, "spike-rotation=$it") },
                onNodeTapped = { Log.i(TAG, "spike-tapped=$it") },
                onMeshesNamed = { Log.i(TAG, "spike-meshes=$it") },
            )
        }
    }

    companion object {
        const val TAG = "FT003Spike"
    }
}
