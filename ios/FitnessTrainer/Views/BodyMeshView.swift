import SwiftUI
import WebKit

/// The 3D body map: `body.glb` rendered by a bundled three.js shell in a `WKWebView`.
///
/// Route C, chosen by the phase-0 spike — SceneView/Filament passed drag and mesh naming but never
/// returned a ray-pick with its collision system provably wired, and cost ~11 MB against this
/// route's ~3.9 MB. See `design note 2026-08-31-ft-003-spike-result.md`.
///
/// Native decides every colour (`BodyMeshPayload`) and the page only sets it.
struct BodyMeshView: UIViewRepresentable {
    let colours: [String: String]
    let deepGroupIds: [String]
    let deepShown: Bool
    /// Native owns selection: the sheet opens from the readiness list too, and the model has to
    /// agree with it either way.
    let selectedId: String?
    let onTap: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onTap: onTap) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, name: "body")
        config.setURLSchemeHandler(BundleSchemeHandler(), forURLScheme: Self.scheme)

        let webView = WKWebView(frame: .zero, configuration: config)
        // The design system owns the ground, not the page: the shell renders with a transparent
        // canvas so the screen's background shows through.
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        // Without this, Safari's Web Inspector has nothing to attach to and a real failure
        // inside body.html — a missed asset, a three.js import error — is invisible: this view
        // is stated as unverified on real hardware, and a blank screen with a clean Xcode
        // console is exactly what a page-level error looks like from outside the page.
        if #available(iOS 16.4, *) {
            webView.isInspectable = true
        }
        context.coordinator.webView = webView

        webView.load(URLRequest(url: URL(string: "\(Self.scheme)://bodymesh/body.html")!))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.pending = State(
            colours: colours, deepGroupIds: deepGroupIds, deepShown: deepShown,
            selectedId: selectedId
        )
        context.coordinator.flush()
    }

    /// A custom scheme rather than `file://`.
    ///
    /// three's loaders fetch the `.glb`, and a `file://` origin is denied `fetch` — the Android
    /// half of this feature hit exactly that ("URL scheme \"file\" is not supported") and solves
    /// it the same way, by serving the bundle over a synthetic origin. Doing it identically on
    /// both platforms keeps the shell itself unaware of which host it is in.
    static let scheme = "bodymesh"

    struct State {
        let colours: [String: String]
        let deepGroupIds: [String]
        let deepShown: Bool
        let selectedId: String?
    }

    // MARK: - Serving the bundle

    final class BundleSchemeHandler: NSObject, WKURLSchemeHandler {
        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
            guard let url = task.request.url else {
                task.didFailWithError(URLError(.badURL))
                return
            }

            // Resolved by filename, not by path, because Xcode flattens a resource group into the
            // bundle root: `Resources/bodymesh/three/build/three.module.min.js` is bundled as
            // `three.module.min.js`. The page still asks for the nested path — its import map and
            // three's own `../utils/…` import build those URLs — so the path is discarded here and
            // the last component looked up. Every bundled name is distinct, and a collision would
            // surface immediately as the wrong file rather than silently.
            let name = url.lastPathComponent
            let stem = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension

            guard let file = Bundle.main.url(forResource: stem, withExtension: ext),
                  let data = try? Data(contentsOf: file)
            else {
                task.didFailWithError(URLError(.fileDoesNotExist))
                return
            }

            let response = URLResponse(
                url: url,
                mimeType: Self.mimeType(for: ext),
                expectedContentLength: data.count,
                textEncodingName: nil
            )
            task.didReceive(response)
            task.didReceive(data)
            task.didFinish()
        }

        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

        private static func mimeType(for pathExtension: String) -> String {
            switch pathExtension {
            case "html": "text/html"
            case "js": "text/javascript"
            case "glb": "model/gltf-binary"
            default: "application/octet-stream"
            }
        }
    }

    // MARK: - Bridge

    final class Coordinator: NSObject, WKScriptMessageHandler {
        weak var webView: WKWebView?
        var pending: State?
        private var ready = false
        private let onTap: (String) -> Void

        init(onTap: @escaping (String) -> Void) { self.onTap = onTap }

        /// The page cannot be painted before it has loaded the model, so the latest state is held
        /// and replayed once the shell reports `ready`. Without this the first heat values are
        /// dropped silently and the map opens grey.
        func flush() {
            guard ready, let state = pending, let webView else { return }
            let deep = state.deepGroupIds.map { "\"\($0)\"" }.joined(separator: ",")
            webView.evaluateJavaScript("window.setDeepIds('[\(deep)]')")
            webView.evaluateJavaScript("window.showDeepLayer(\(state.deepShown))")
            webView.evaluateJavaScript("window.applyHeat('\(BodyMeshPayload.json(state.colours))')")
            let selected = state.selectedId.map { "'\($0)'" } ?? "null"
            webView.evaluateJavaScript("window.setSelected(\(selected))")
        }

        func userContentController(
            _ controller: WKUserContentController, didReceive message: WKScriptMessage
        ) {
            guard let raw = message.body as? String,
                  let data = raw.data(using: .utf8),
                  let event = try? JSONDecoder().decode(BridgeEvent.self, from: data)
            else { return }

            switch event.name {
            case "ready":
                ready = true
                flush()
            case "tapped":
                if case let .string(groupId) = event.payload { onTap(groupId) }
            default:
                break
            }
        }
    }

    /// `{"name": ..., "payload": ...}` — the shape the shell posts, in both apps.
    struct BridgeEvent: Decodable {
        let name: String
        let payload: Payload

        enum Payload: Decodable {
            case string(String)
            case list([String])

            init(from decoder: Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let value = try? container.decode(String.self) {
                    self = .string(value)
                } else {
                    self = .list((try? container.decode([String].self)) ?? [])
                }
            }
        }
    }
}
