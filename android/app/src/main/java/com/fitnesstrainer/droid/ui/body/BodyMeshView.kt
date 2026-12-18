package com.fitnesstrainer.droid.ui.body

import android.annotation.SuppressLint
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.viewinterop.AndroidView
import com.fitnesstrainer.droid.ui.theme.Space
import org.json.JSONObject
import java.io.IOException

/**
 * The 3D body map: `body.glb` rendered by a bundled three.js shell in a [WebView].
 *
 * Route C, chosen by the phase-0 spike — SceneView/Filament passed drag and mesh naming but never
 * returned a ray-pick with its collision system provably wired, and cost ~11 MB against this
 * route's ~3.9 MB. See
 * design note `2026-08-31-ft-003-spike-result.md` (not included).
 *
 * Native decides every colour ([BodyMeshPayload]) and the page only sets it. Twin of ios's
 * `BodyMeshView.swift`.
 */
@Composable
fun BodyMeshView(
    colours: Map<String, String>,
    deepGroupIds: List<String>,
    deepShown: Boolean,
    /**
     * Native owns selection: the sheet opens from the readiness list too, and the model has to
     * agree with it either way.
     */
    selectedId: String?,
    /**
     * The app's theme, which is also the map's now that the map has no ground of its own. It
     * picks the render's palette in body.html, and the caller passes the same flag to
     * [BodyMeshPayload.colours] so the heat ramp and the meshes under it agree.
     */
    dark: Boolean,
    onTap: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val state = remember { BridgeState() }
    state.onTap = onTap
    // There is no stage. The figure stands on the screen's own ground, in both themes.
    //
    // It used to stand on a dark plate, because the light render (pale bone, pale muscle, a
    // headlight at 2.0) washed out against a pale page until it read as a mannequin. The plate
    // fixed the washout and bought a worse problem: a near-black mass across a warm paper page is
    // a hole cut in the screen, and no edge treatment rescues it. A vignette in a rounded
    // rectangle is a black box with nicer corners; four fading margins double up and look like a
    // burnt photograph; an ellipse is a blob; a full-bleed band with only its top and bottom
    // faded is a black bar; and the same band as a soft ellipse is a black egg. Every one of
    // those was tried on a device. The shape was never the problem — the mass was.
    //
    // So the ground stays the page and the *figure* carries the contrast instead. That is what
    // body.html's light palette is now for: the same graphite muscle as the dark one, with bone
    // dropped to a warm tan so the skeleton still exists against paper. The original light
    // palette lifted everything pale at once, which is the mannequin the plate was invented to
    // hide — the ground was never the thing that was wrong.
    //
    // The two flags are not the same flag, and that is the whole subtlety left here. The
    // *render's palette* follows the app, because bone has to be visible against whichever page
    // it is standing on. The *heat ramp* stays fixed dark — `MESH_DARK` — because its cold end
    // is what an untrained muscle is painted, and the light ramp's cold end is nearly the paper:
    // point it at this figure and every group the user has not trained disappears, which is the
    // mannequin again by a different route.
    //
    Box(modifier) {
        AndroidView(
            // The air that used to hold the stage's fade. Kept, because the render's camera is
            // fixed in body.html and the figure fills about 89% of whatever canvas it is given —
            // removing the padding does not enlarge the figure, it only crops the box around it.
            modifier = Modifier
                .fillMaxSize()
                .padding(vertical = Space.xxl),
            factory = {
                @SuppressLint("SetJavaScriptEnabled")
                WebView(context).apply {
                    // Without explicit params the view has no layout size of its own, and the page
                    // is laid out against a 0x0 viewport no matter what Compose measures around it:
                    // the scene loads, WebGL initialises, every mesh is pickable, and the canvas is
                    // 0x0.
                    layoutParams =
                        android.view.ViewGroup.LayoutParams(
                            android.view.ViewGroup.LayoutParams.MATCH_PARENT,
                            android.view.ViewGroup.LayoutParams.MATCH_PARENT,
                        )
                    settings.javaScriptEnabled = true
                    // Transparent, so the stage drawn behind this view is the ground.
                    setBackgroundColor(android.graphics.Color.TRANSPARENT)
                    webViewClient = AssetClient(this)
                    addJavascriptInterface(Bridge(state, this), "BodyBridge")
                    state.webView = this
                    loadUrl("https://$ASSET_HOST/bodymesh/body.html")
                }
            },
            update = { webView ->
                // The page loads before Compose has measured this view, so it sizes its canvas to
                // nothing and draws nothing while compositing perfectly — see window.__resize in
                // body.html. Tell it the size now that there is one.
                webView.evaluateJavascript("window.__resize && window.__resize()", null)
                state.pending =
                    Payload(colours, deepGroupIds, deepShown, selectedId, dark = dark)
                state.flush()
            },
        )
    }
}

private const val ASSET_HOST = "appassets.androidplatform.net"

/**
 * The heat ramp the map is keyed to, fixed dark in both themes.
 *
 * Not about the ground any more — the map has the app's ground now — but about the *cold end*.
 * Almost every group on this screen is at or near zero heat most of the time, and those are
 * painted the bottom of the ramp; the light ramp's bottom is a hair off the paper, so a rest
 * week erases the musculature. The dark ramp's bottom is graphite, which is what an untrained
 * muscle should look like on either page.
 *
 * `BodyScreen` passes this to `BodyMeshPayload.colours` and to the legend that keys it, and the
 * app's own `dark` to [BodyMeshView] for the render palette. `ThemeWiringTest` pins all three,
 * because `dark` is in scope beside every one of them.
 */
internal const val MESH_DARK = true

private data class Payload(
    val colours: Map<String, String>,
    val deepGroupIds: List<String>,
    val deepShown: Boolean,
    val selectedId: String?,
    val dark: Boolean,
)

private class BridgeState {
    var webView: WebView? = null
    var onTap: (String) -> Unit = {}
    var pending: Payload? = null
    var ready = false

    /**
     * The page cannot be painted before it has loaded the model, so the latest state is held and
     * replayed once the shell reports `ready`. Without this the first heat values are dropped
     * silently and the map opens grey.
     */
    fun flush() {
        val view = webView ?: return
        val payload = pending ?: return
        if (!ready) return
        val deep = payload.deepGroupIds.joinToString(",") { "\"$it\"" }
        view.post {
            // Sized here rather than in `update`, which runs immediately after the view is created
            // and therefore before the page exists. By the time the shell reports `ready` the view
            // has been measured and the document is live, so this is the first moment the size can
            // actually be applied. Without it the scene loads, WebGL initialises and every mesh is
            // pickable, on a canvas of 0x0 — a blank screen with nothing wrong in the logs.
            val density = view.resources.displayMetrics.density
            val cssWidth = (view.width / density).toInt()
            val cssHeight = (view.height / density).toInt()
            view.evaluateJavascript(
                "window.__resize && window.__resize($cssWidth, $cssHeight)",
                null,
            )
            view.evaluateJavascript("window.setTheme && window.setTheme(${payload.dark})", null)
            view.evaluateJavascript("window.setDeepIds('[$deep]')", null)
            view.evaluateJavascript("window.showDeepLayer(${payload.deepShown})", null)
            view.evaluateJavascript(
                "window.applyHeat('${BodyMeshPayload.json(payload.colours)}')",
                null,
            )
            val selected = payload.selectedId?.let { "'$it'" } ?: "null"
            view.evaluateJavascript("window.setSelected($selected)", null)
        }
    }
}

/** The shell's one-way channel: a single JSON `{name, payload}` string. */
private class Bridge(private val state: BridgeState, private val view: WebView) {
    @JavascriptInterface
    fun post(message: String) {
        val event = JSONObject(message)
        when (event.optString("name")) {
            "ready" -> {
                state.ready = true
                state.flush()
            }

            "tapped" -> {
                val groupId = event.optString("payload")
                // The bridge callback arrives on a WebView worker thread; the tap opens a sheet.
                view.post { state.onTap(groupId) }
            }
        }
    }
}

/**
 * Serves `android_asset` over an https origin.
 *
 * Loading the page from `file://` does not work: three's loaders use `fetch()`, and Chromium
 * refuses `fetch` on the file scheme ("URL scheme \"file\" is not supported"), so the `.glb` never
 * loads. Serving the same assets under a synthetic https origin gives the page a normal web origin
 * where fetch, ES modules and import maps all behave, and avoids opening up
 * `allowUniversalAccessFromFileURLs`. ios solves the same problem the same way, with a custom
 * `bodymesh://` scheme handler.
 *
 * This is what `androidx.webkit`'s `WebViewAssetLoader` does, in 20 lines rather than a dependency.
 */
private class AssetClient(private val view: WebView) : WebViewClient() {
    override fun shouldInterceptRequest(
        view: WebView,
        request: WebResourceRequest,
    ): WebResourceResponse? {
        val url = request.url
        if (url.host != ASSET_HOST) return null
        val path = url.path?.trimStart('/') ?: return null
        return try {
            WebResourceResponse(mimeTypeOf(path), null, this.view.context.assets.open(path))
        } catch (_: IOException) {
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
