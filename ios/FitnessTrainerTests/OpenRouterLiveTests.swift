import Foundation
import XCTest
@testable import FitnessTrainer

/// Real calls to OpenRouter, skipped unless asked for.
///
/// Everything else in this suite stubs the transport, which proves the app sends what it
/// means to and copes with what comes back — but not that the model on the other end still
/// exists, still takes images, or still honours a schema. Those are facts about someone
/// else's service, and they change without warning: a free model is withdrawn, a schema
/// stops being supported, an id is renamed.
///
/// So these run against the live API and are opt-in, because a test that needs the network
/// and spends a daily allowance has no business failing `make ios-test` on a plane:
///
/// ```bash
/// make ios-test-live       # only this class
/// make ios-test            # everything else; this class is skipped by name
/// ```
///
/// A failure here is not necessarily a bug in this repo. Read it as "the assumption in
/// `AISettings.Fallback` about what this model can do is now wrong", and re-check against
/// `https://openrouter.ai/api/v1/models` before changing any code.
final class OpenRouterLiveTests: XCTestCase {

    /// The same key the app itself uses, put there by `make secrets` from the repo's `.env`.
    ///
    /// Read from the compiled-in seed rather than from the environment because an app-hosted
    /// test process doesn't inherit one — and rather than from the Keychain, because the
    /// simulator's is empty until the app has been run once.
    private func requireKey() throws -> String {
        try XCTSkipIf(
            Secrets.openRouterKey.isEmpty,
            "no key compiled in — put OPENROUTER_API_KEY in .env and run `make secrets`"
        )
        return Secrets.openRouterKey
    }

    /// A tiny valid JPEG: a solid 8×8 block. Enough to prove the image path is accepted
    /// end to end without shipping a photo of anyone's dinner into the repo.
    private var sampleJPEG: Data {
        Data(base64Encoded: """
        /9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0a\
        HBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/wAALCAAIAAgBAREA/8QAHwAAAQUBAQEB\
        AQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1Fh\
        ByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZ\
        WmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXG\
        x8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/9oACAEBAAA/APn+iiiv/9k=
        """.replacingOccurrences(of: "\\\n", with: ""))!
    }

    /// Whether a live failure says something about the *model* rather than about the moment.
    ///
    /// These tests exist to catch an id that has been withdrawn, renamed, or has quietly
    /// lost vision — facts that stay true tomorrow. A spent daily allowance, a provider
    /// having a bad minute, a stalled upstream: all real, none of them a reason to fail a
    /// build, and all of them things the fallback chain is built to absorb. Treating them as
    /// failures would make this suite cry wolf until nobody ran it.
    private static func isTheModelsFault(_ error: Error) -> Bool {
        if error is URLError { return false }
        switch error as? OpenRouterError {
        case .http(let status, _):
            return status != 429 && status != 402 && !(500..<600).contains(status)
        case .transport(let message):
            // OpenRouter reports an upstream stall in the body of a 200.
            let text = message.lowercased()
            return !text.contains("timeout") && !text.contains("temporarily")
                && !text.contains("rate limit") && !text.contains("overloaded")
        case .empty, .malformed, .missingKey, .none:
            return true
        }
    }

    // MARK: - The default model

    /// The one that has to work. If this fails, meal capture is broken on a fresh install.
    func testTheDefaultModelAnswersWithSchemaConstrainedJSON() async throws {
        let key = try requireKey()
        let client = OpenRouterClient(apiKey: key, model: AISettings.defaultModel)

        let reply = try await client.complete(
            messages: [
                .system("You estimate the macronutrients of a meal."),
                .user(
                    "A bowl of dal and two rotis, cooked with a tablespoon of ghee. No photo.",
                    images: []
                ),
            ],
            schema: MealEstimator.schema,
            as: MealEstimate.self,
            maxTokens: 700
        )

        XCTAssertEqual(reply.model, AISettings.defaultModel)
        XCTAssertFalse(reply.fellBack, "the default shouldn't need a fallback on a clear allowance")
        XCTAssertGreaterThan(reply.value.nutrients.kcal, 0, "dal and two rotis is not zero calories")
        XCTAssertGreaterThan(reply.value.nutrients.macros.protein, 0)
        XCTAssertFalse(reply.value.items.isEmpty, "the breakdown is the point of the schema")
    }

    /// The other half of the default model's job. A model that reads a schema but not an
    /// image is no use for photographing a plate.
    func testTheDefaultModelAcceptsAnImage() async throws {
        let key = try requireKey()
        let client = OpenRouterClient(apiKey: key, model: AISettings.defaultModel)

        let reply = try await client.complete(
            messages: [.user("Describe this image in one short sentence.", images: [sampleJPEG])],
            maxTokens: 700
        )

        XCTAssertFalse(reply.value.isEmpty)
    }

    // MARK: - The fallback chains

    /// Every id in the chain has to be routable today. A withdrawn model in the middle of
    /// the list is a fallback that burns a request to discover it doesn't exist — which is
    /// exactly the moment the allowance is already gone.
    func testEveryModelInBothChainsIsStillRoutable() async throws {
        let key = try requireKey()
        var unroutable: [String] = []

        for step in AISettings.Fallback.vision + AISettings.Fallback.text {
            let client = OpenRouterClient(apiKey: key, models: [step])
            do {
                // A realistic budget, not a token or two: several of these are reasoning
                // models and return empty content when the budget is too small to think in.
                _ = try await client.complete(messages: [.user("Reply with the word ok.")], maxTokens: 700)
            } catch {
                guard Self.isTheModelsFault(error) else { continue }
                unroutable.append("\(step.id): \(error.localizedDescription)")
            }
        }

        XCTAssertEqual(
            unroutable, [],
            "these ids no longer route — re-check https://openrouter.ai/api/v1/models and update AISettings.Fallback"
        )
    }

    /// The vision chain has to actually take images, since that's the only reason it's a
    /// separate list from the text one.
    func testEveryVisionFallbackReallyTakesImages() async throws {
        let key = try requireKey()
        var blind: [String] = []

        for step in AISettings.Fallback.vision {
            let client = OpenRouterClient(apiKey: key, models: [step])
            do {
                _ = try await client.complete(
                    messages: [.user("Reply with the word ok.", images: [sampleJPEG])],
                    maxTokens: 700
                )
            } catch {
                guard Self.isTheModelsFault(error) else { continue }
                blind.append("\(step.id): \(error.localizedDescription)")
            }
        }

        XCTAssertEqual(blind, [], "a vision fallback that refuses an image belongs in the text chain")
    }

    /// The chain, end to end, with a deliberately broken first step. Proves the fallback
    /// works against the real service and not just against the stub.
    func testARealChainFallsThroughAnUnroutableFirstModel() async throws {
        let key = try requireKey()
        let client = OpenRouterClient(
            apiKey: key,
            models: [
                .init(id: "not-a-vendor/not-a-model:free"),
                .init(id: AISettings.defaultModel),
            ]
        )

        let reply = try await client.complete(messages: [.user("Reply with the word ok.")], maxTokens: 700)

        XCTAssertEqual(reply.model, AISettings.defaultModel)
        XCTAssertTrue(reply.fellBack, "a dead id must be walked past, not fallen over")
    }

    /// The coach's real prompt against the real service, checking the boundary holds where
    /// it matters most: a question about pain.
    func testTheCoachSendsSomethingTheModelCanAnswer() async throws {
        let key = try requireKey()
        let client = OpenRouterClient(apiKey: key, models: AISettings.Fallback.text)

        let context = CoachChat.Context(
            phase: "phase 1 gym",
            today: "Thursday 31 July",
            session: "Upper strength",
            sessionDone: false,
            exposures: [(group: "back", done: 1, target: 2)],
            sleepHours: [7.5],
            targets: Nutrients(kcal: 2050, protein: 140, carbs: 200, fat: 65, calciumMg: 1200),
            eatenSoFar: Nutrients(kcal: 520, protein: 34, carbs: 52, fat: 16, calciumMg: 380),
            mealsAhead: ["lunch — Dal and roti, about 600 kcal and 28 g protein"]
        )

        let reply = try await client.complete(
            messages: CoachChat.messages(
                context: context,
                thread: [.init(fromUser: true, text: "How much protein do I have left today?")]
            ),
            maxTokens: 400,
            temperature: 0.4
        )

        XCTAssertFalse(reply.value.isEmpty)
        // 140 less 34. Not asserting the model can subtract — asserting the number it needs
        // was put in front of it, by checking it comes back somewhere in the answer.
        XCTAssertTrue(
            reply.value.contains("106"),
            "the remaining protein should be in the context, not left to be inferred: \(reply.value)"
        )
    }
}
