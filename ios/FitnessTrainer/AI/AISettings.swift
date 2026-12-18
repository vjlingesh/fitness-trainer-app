import Foundation
import SwiftUI

/// The key and the model id — the two things the AI features need that aren't in the plan.
///
/// The key lives in the Keychain and the model id in `UserDefaults`, because one is a
/// secret and the other is a preference. Neither is in SwiftData, so neither can reach the
/// log export.
@MainActor
final class AISettings: ObservableObject {

    /// A free model that takes images *and* honours a JSON schema — the two things the
    /// meal estimator can't work without. It is also a small model, so its portion
    /// estimates are a first draft rather than an answer, which is why every number it
    /// produces stays editable. Swap this for a paid id here when a number looks wrong;
    /// nothing else in the app cares which model answered.
    static let defaultModel = "google/gemma-4-26b-a4b-it:free"

    /// Where to go when the preferred model won't answer.
    ///
    /// A free model's daily allowance runs out, and it runs out mid-question. Verified
    /// against `https://openrouter.ai/api/v1/models`: filter on zero pricing for both prompt
    /// and completion, then on `image` in `input_modalities` and `structured_outputs` in
    /// `supported_parameters` before changing any of this.
    ///
    /// Two chains, because the two features need different things. Reading a plate needs
    /// vision, and only a handful of free models have it. A chat turn needs neither vision
    /// nor a schema, so it can fall back through the much larger free text pool — which is
    /// why the coach should almost never reach the paid step.
    enum Fallback {
        /// Vision-capable. `openrouter/free` is a router across the free pool, so it's the
        /// last free thing worth trying — it may find capacity when a named model can't.
        static let vision: [OpenRouterClient.Step] = [
            .init(id: "google/gemma-4-31b-it:free", supportsSchema: false),
            .init(id: "openrouter/free"),
            .init(id: "nvidia/nemotron-nano-12b-v2-vl:free", supportsSchema: false),
        ]

        /// Text only, ordered roughly by how good the answer is likely to be.
        static let text: [OpenRouterClient.Step] = [
            .init(id: "nvidia/nemotron-3-super-120b-a12b:free", supportsSchema: false),
            .init(id: "openai/gpt-oss-20b:free", supportsSchema: false),
            .init(id: "openrouter/free"),
            .init(id: "inclusionai/ling-3.0-flash:free", supportsSchema: false),
        ]

        /// The last resort, and the only step that costs anything.
        static let paid = OpenRouterClient.Step(id: "anthropic/claude-sonnet-5", paid: true)
    }

    @Published private(set) var hasKey: Bool

    @Published var model: String {
        didSet { UserDefaults.standard.set(model, forKey: Self.modelKey) }
    }

    /// Whether an exhausted free allowance may spend money rather than fail.
    ///
    /// On by default, because the alternative is a coach that stops working for the rest of
    /// the day. Every answer says which model produced it, so a day that quietly fell
    /// through to the paid step is visible rather than only showing up on a bill.
    @Published var allowPaidFallback: Bool {
        didSet { UserDefaults.standard.set(allowPaidFallback, forKey: Self.paidKey) }
    }

    init() {
        // The build-time seed from `.env` is copied in once and then ignored: after this,
        // the Keychain is the store of record, so clearing the key in More isn't undone by
        // the next build.
        if Keychain.read(Self.account) == nil, !Secrets.openRouterKey.isEmpty {
            Keychain.write(Secrets.openRouterKey, to: Self.account)
        }
        hasKey = Keychain.read(Self.account) != nil
        model = UserDefaults.standard.string(forKey: Self.modelKey) ?? Self.defaultModel
        allowPaidFallback = UserDefaults.standard.object(forKey: Self.paidKey) as? Bool ?? true
    }

    /// The chain to try, best first: the chosen model, then the free pool that can do the
    /// job, then — if allowed — one that costs money.
    ///
    /// The chosen model is filtered out of the fallbacks so it isn't asked twice when it has
    /// just refused.
    func chain(vision: Bool) -> [OpenRouterClient.Step] {
        let free = vision ? Fallback.vision : Fallback.text
        var steps = [OpenRouterClient.Step(id: model)]
        steps += free.filter { $0.id != model }
        if allowPaidFallback { steps.append(Fallback.paid) }
        return steps
    }

    /// The key itself, read on demand rather than held in a published property — a
    /// `@Published` secret ends up in view state, and view state ends up in snapshots.
    var apiKey: String? { Keychain.read(Self.account) }

    func setKey(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.write(trimmed, to: Self.account)
        hasKey = Keychain.read(Self.account) != nil
    }

    func clearKey() {
        Keychain.delete(Self.account)
        hasKey = false
    }

    /// Enough of the key to recognise which one is installed, and not enough to use it.
    var maskedKey: String? {
        guard let key = apiKey else { return nil }
        let tail = key.suffix(4)
        return "\(key.prefix(7))…\(tail)"
    }

    /// A client ready to send, or nil when there's no key. Callers treat nil as "the AI
    /// half is missing" and fall back to manual entry rather than showing an error.
    func client(vision: Bool) -> OpenRouterClient? {
        guard let apiKey else { return nil }
        return OpenRouterClient(apiKey: apiKey, models: chain(vision: vision))
    }

    private static let account = "openrouter.api-key"
    private static let modelKey = "ai.model"
    private static let paidKey = "ai.allowPaidFallback"
}
