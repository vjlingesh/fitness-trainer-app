package com.fitnesstrainer.droid.spike

import android.annotation.SuppressLint
import android.os.Bundle
import android.util.Log
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.ComponentActivity
import java.io.IOException

/**
 * FT-003 phase-0 spike, route C: WebView + three.js.
 *
 * Route A (SceneView/Filament) passed drag-rotate and mesh naming but never returned a ray-pick,
 * with the collision system provably wired — see
 * design note `2026-08-31-ft-003-spike-result.md` (not included). Ray-picking
 * is a hard requirement (tap a muscle, open its detail sheet), so this tests the route where
 * picking is a `Raycaster` call rather than a collision system.
 *
 * Everything loads from `android_asset`: three.js is bundled, not fetched from a CDN, because the
 * design requires the body map to work offline with the model in the app bundle.
 *
 * Debug-only, throwaway, deleted with the rest of the spike.
 */
class SpikeWebActivity : ComponentActivity() {
    /** Bridges the page's three criteria back to logcat, so the adb harness can assert on them. */
    class SpikeBridge {
        @JavascriptInterface
        fun report(kind: String, value: String) {
            Log.i(TAG, "spike-$kind=$value")
        }

        /** The production shell's one-way channel: a single JSON `{name, payload}` string. */
        @JavascriptInterface
        fun post(message: String) {
            Log.i(TAG, "spike-bridge=$message")
        }
    }

    /**
     * Serves `android_asset` over an https origin.
     *
     * Loading the page from `file://` does not work: three's loaders use `fetch()`, and Chromium
     * refuses `fetch` on the file scheme ("URL scheme \"file\" is not supported"), so the `.glb`
     * never loads. Serving the same assets under a synthetic https origin gives the page a normal
     * web origin where fetch, ES modules and import maps all behave, and it avoids having to open
     * up `allowUniversalAccessFromFileURLs`.
     *
     * This is what `androidx.webkit`'s `WebViewAssetLoader` does; it is 20 lines here rather than
     * a new dependency for a throwaway spike.
     */
    private inner class AssetClient : WebViewClient() {
        override fun shouldInterceptRequest(
            view: WebView,
            request: WebResourceRequest,
        ): WebResourceResponse? {
            val url = request.url
            if (url.host != ASSET_HOST) return null
            val path = url.path?.trimStart('/') ?: return null
            return try {
                WebResourceResponse(mimeTypeOf(path), null, assets.open(path))
            } catch (e: IOException) {
                Log.w(TAG, "asset not found: $path", e)
                null
            }
        }

        private fun mimeTypeOf(path: String) =
            when {
                path.endsWith(".html") -> "text/html"
                path.endsWith(".js") -> "text/javascript"
                path.endsWith(".glb") -> "model/gltf-binary"
                else -> "application/octet-stream"
            }
    }

    // JavaScript is required to run three.js. The only content loaded is our own bundled asset,
    // served from a synthetic origin with no network access, and the bridge is a one-way logger.
    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val webView =
            WebView(this).apply {
                settings.javaScriptEnabled = true
                webViewClient = AssetClient()
                addJavascriptInterface(SpikeBridge(), "Spike")
                // Also used to smoke-test the real production shell against the real 31-group
                // model before the native hosts are built on top of it:
                //   adb shell am start -n .../.spike.SpikeWebActivity -e page bodymesh/body.html
                addJavascriptInterface(SpikeBridge(), "BodyBridge")
                val page = intent.getStringExtra("page") ?: "spike_viewer.html"
                loadUrl("https://$ASSET_HOST/$page")
            }
        setContentView(webView)
    }

    companion object {
        const val TAG = "FT003Spike"

        /** Synthetic host for bundled assets. Never resolved over the network. */
        const val ASSET_HOST = "appassets.androidplatform.net"
    }
}
