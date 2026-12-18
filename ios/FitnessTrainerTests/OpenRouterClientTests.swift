import Foundation
import XCTest
@testable import FitnessTrainer

/// The client, against a canned response.
///
/// This is what the transport seam is for: no network, no key, no simulator permissions —
/// the same rule that makes `AdaptiveEngine` and `DayPlanner` testable applied to the one
/// part of the app that talks to the outside.
final class OpenRouterClientTests: XCTestCase {

    // MARK: - Stub

    private struct Stub: HTTPTransport {
        var status = 200
        var body: String
        /// Answers keyed by model id, for the fallback tests: a model absent from this map
        /// falls through to `status`/`body`.
        var perModel: [String: (status: Int, body: String)] = [:]
        /// Where the requests land, so a test can assert on what was actually sent and in
        /// what order.
        let seen = Recorder()

        final class Recorder: @unchecked Sendable {
            var requests: [URLRequest] = []
            var request: URLRequest? { requests.last }
            var json: [String: Any] { body(of: requests.count - 1) }

            func body(of index: Int) -> [String: Any] {
                guard requests.indices.contains(index),
                      let data = requests[index].httpBody,
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                else { return [:] }
                return object
            }

            /// The model each request named, in order.
            var models: [String] {
                (0..<requests.count).compactMap { body(of: $0)["model"] as? String }
            }
        }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            seen.requests.append(request)
            let model = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()))
                .flatMap { ($0 as? [String: Any])?["model"] as? String } ?? ""
            let answer = perModel[model] ?? (status, body)
            let response = HTTPURLResponse(
                url: request.url!, statusCode: answer.status, httpVersion: nil, headerFields: nil
            )!
            return (Data(answer.body.utf8), response)
        }
    }

    private func completion(_ content: String) -> String {
        // swiftlint:disable:next force_try - in a test a throw here should fail loudly, not be handled
        let escaped = String(data: try! JSONEncoder().encode(content), encoding: .utf8)!
        return #"{"choices":[{"message":{"content":\#(escaped)}}]}"#
    }

    private func client(_ stub: Stub) -> OpenRouterClient {
        OpenRouterClient(apiKey: "sk-test", model: "test/model", transport: stub)
    }

    // MARK: - What goes up

    func testTheRequestCarriesTheModelKeyAndPrompt() async throws {
        let stub = Stub(body: completion("hello"))
        let reply = try await client(stub).complete(messages: [.user("how much protein?")])

        XCTAssertEqual(reply.value, "hello")
        XCTAssertFalse(reply.fellBack, "the first model answered")
        XCTAssertEqual(reply.model, "test/model")
        XCTAssertEqual(stub.seen.request?.value(forHTTPHeaderField: "Authorization"), "Bearer sk-test")
        XCTAssertEqual(stub.seen.json["model"] as? String, "test/model")

        let messages = stub.seen.json["messages"] as? [[String: Any]]
        XCTAssertEqual(messages?.first?["role"] as? String, "user")
        XCTAssertEqual(messages?.first?["content"] as? String, "how much protein?")
    }

    /// A text-only message uses the string form, which every model accepts. The array form
    /// only appears once there's an image, so a plain chat turn can't be broken by a model
    /// that dislikes multipart content.
    func testAnImageBecomesADataURIPartAndTextStaysAString() async throws {
        let stub = Stub(body: completion("ok"))
        _ = try await client(stub).complete(messages: [.user("what is this", images: [Data([0xFF, 0xD8])])])

        let content = (stub.seen.json["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]]
        XCTAssertEqual(content?.count, 2)
        XCTAssertEqual(content?.first?["type"] as? String, "text")
        XCTAssertEqual(content?.last?["type"] as? String, "image_url")

        let url = (content?.last?["image_url"] as? [String: Any])?["url"] as? String
        XCTAssertEqual(url, "data:image/jpeg;base64,\(Data([0xFF, 0xD8]).base64EncodedString())")
    }

    func testASchemaIsSentAsAStrictJSONSchema() async throws {
        let stub = Stub(body: completion("{}"))
        _ = try await client(stub).complete(messages: [.user("x")], schema: MealEstimator.schema)

        let format = stub.seen.json["response_format"] as? [String: Any]
        XCTAssertEqual(format?["type"] as? String, "json_schema")

        let schema = format?["json_schema"] as? [String: Any]
        XCTAssertEqual(schema?["name"] as? String, "meal_estimate")
        XCTAssertEqual(schema?["strict"] as? Bool, true)

        let properties = ((schema?["schema"] as? [String: Any])?["properties"]) as? [String: Any]
        XCTAssertNotNil(properties?["kcal"], "the totals have to be in the schema")
        XCTAssertNotNil(properties?["items"], "the breakdown is the point — it can't be optional")
    }

    // MARK: - What comes back

    func testAMissingKeyIsCaughtBeforeAnythingIsSent() async {
        let stub = Stub(body: completion("never"))
        var client = client(stub)
        client.apiKey = ""

        await XCTAssertThrowsError(try await client.complete(messages: [.user("x")])) { error in
            XCTAssertEqual(error as? OpenRouterError, .missingKey)
        }
        XCTAssertNil(stub.seen.request, "no key means no request, not a rejected one")
    }

    func testAnHTTPFailureKeepsTheBody() async {
        let stub = Stub(status: 429, body: #"{"error":{"message":"rate limited"}}"#)

        await XCTAssertThrowsError(try await client(stub).complete(messages: [.user("x")])) { error in
            guard case .http(let status, let body)? = error as? OpenRouterError else {
                return XCTFail("expected an http error, got \(error)")
            }
            XCTAssertEqual(status, 429)
            XCTAssertTrue(body.contains("rate limited"))
            // A free model runs out of requests daily. The message has to say what to do.
            XCTAssertTrue(
                (error as? OpenRouterError)?.errorDescription?.contains("Free models") == true,
                "a 429 should explain the free tier rather than quote a status code"
            )
        }
    }

    /// OpenRouter reports an upstream provider failure inside a 200 body. Treating that as
    /// success would surface an empty estimate as a real one.
    func testAnErrorInsideA200IsStillAFailure() async {
        let stub = Stub(body: #"{"error":{"message":"provider is down"}}"#)

        await XCTAssertThrowsError(try await client(stub).complete(messages: [.user("x")])) { error in
            XCTAssertEqual(error as? OpenRouterError, .transport("provider is down"))
        }
    }

    // MARK: - Falling back

    private func chained(_ stub: Stub, _ ids: [String], paidLast: Bool = false) -> OpenRouterClient {
        var steps = ids.map { OpenRouterClient.Step(id: $0) }
        if paidLast { steps[steps.count - 1].paid = true }
        return OpenRouterClient(apiKey: "sk-test", models: steps, transport: stub)
    }

    /// The whole reason the chain exists: a free allowance runs out partway through a day,
    /// and the answer should be the next model rather than an error.
    func testARateLimitedModelHandsOverToTheNextOne() async throws {
        let stub = Stub(
            body: completion("second model"),
            perModel: ["free/first": (429, #"{"error":{"message":"rate limited"}}"#)]
        )
        let reply = try await chained(stub, ["free/first", "free/second"]).complete(messages: [.user("x")])

        XCTAssertEqual(reply.value, "second model")
        XCTAssertEqual(reply.model, "free/second")
        XCTAssertTrue(reply.fellBack, "the caller has to be able to say which model answered")
        XCTAssertEqual(stub.seen.models, ["free/first", "free/second"], "in order, once each")
    }

    func testTheFirstModelThatWorksEndsTheChain() async throws {
        let stub = Stub(body: completion("first"))
        let reply = try await chained(stub, ["free/first", "free/second", "paid/last"])
            .complete(messages: [.user("x")])

        XCTAssertFalse(reply.fellBack)
        XCTAssertEqual(stub.seen.models, ["free/first"], "no model is asked speculatively")
    }

    /// Spending money is the last resort and it has to be reported, because a fallback that
    /// quietly bills is worse than one that fails.
    func testThePaidStepIsReachedLastAndFlagged() async throws {
        let stub = Stub(
            body: completion("paid answer"),
            perModel: [
                "free/first": (429, "{}"),
                "free/second": (402, "{}"),
            ]
        )
        let reply = try await chained(stub, ["free/first", "free/second", "paid/last"], paidLast: true)
            .complete(messages: [.user("x")])

        XCTAssertEqual(reply.model, "paid/last")
        XCTAssertTrue(reply.paid, "the caller must be able to say this one cost something")
        XCTAssertEqual(stub.seen.models, ["free/first", "free/second", "paid/last"])
    }

    /// A rejected key is not a reason to try five more models with the same key.
    func testABadKeyStopsTheChainImmediately() async {
        let stub = Stub(status: 401, body: #"{"error":{"message":"invalid key"}}"#)

        await XCTAssertThrowsError(
            try await chained(stub, ["free/first", "free/second"]).complete(messages: [.user("x")])
        ) { error in
            guard case .http(let status, _)? = error as? OpenRouterError else {
                return XCTFail("expected an http error, got \(error)")
            }
            XCTAssertEqual(status, 401)
        }
        XCTAssertEqual(stub.seen.models, ["free/first"], "401 is about the key, not the model")
    }

    func testRetryabilityIsDecidedByWhatTheFailureSaysAboutTheModel() {
        // About this model, so the next one may work.
        XCTAssertTrue(OpenRouterClient.isRetryable(OpenRouterError.http(status: 429, body: "")))
        XCTAssertTrue(OpenRouterClient.isRetryable(OpenRouterError.http(status: 402, body: "")))
        XCTAssertTrue(OpenRouterClient.isRetryable(OpenRouterError.http(status: 404, body: "")))
        XCTAssertTrue(OpenRouterClient.isRetryable(OpenRouterError.http(status: 503, body: "")))
        XCTAssertTrue(OpenRouterClient.isRetryable(OpenRouterError.empty))
        XCTAssertTrue(OpenRouterClient.isRetryable(OpenRouterError.malformed("nonsense")))

        // About the request or the key, so no model will do better.
        XCTAssertFalse(OpenRouterClient.isRetryable(OpenRouterError.http(status: 401, body: "")))
        XCTAssertFalse(OpenRouterClient.isRetryable(OpenRouterError.http(status: 400, body: "")))
        XCTAssertFalse(OpenRouterClient.isRetryable(OpenRouterError.missingKey))
    }

    /// A withdrawn or renamed id comes back 400, not 404 — found by the live tests, and the
    /// difference between a fallback chain that works and one that stops at a stale entry.
    func testAWithdrawnModelIsRetryableEvenThoughItIsA400() {
        let bad = #"{"error":{"message":"not-a-vendor/not-a-model:free is not a valid model ID","code":400}}"#
        XCTAssertTrue(OpenRouterClient.isRetryable(OpenRouterError.http(status: 400, body: bad)))
        XCTAssertTrue(OpenRouterClient.isRetryable(
            OpenRouterError.http(status: 400, body: #"{"error":{"message":"No endpoints found"}}"#)
        ))

        // Any other 400 is this code's fault, and five more models won't like it better.
        XCTAssertFalse(OpenRouterClient.isRetryable(
            OpenRouterError.http(status: 400, body: #"{"error":{"message":"messages: field required"}}"#)
        ))
    }

    /// Three of the free text fallbacks are reasoning models: given a small budget they
    /// spend it all thinking and return empty content. Verified live. A caller asking for
    /// fifty tokens would get silence and no explanation, so the floor is enforced here.
    func testATooSmallTokenBudgetIsRaisedToTheFloor() async throws {
        let stub = Stub(body: completion("ok"))
        _ = try await client(stub).complete(messages: [.user("x")], maxTokens: 20)

        XCTAssertEqual(stub.seen.json["max_tokens"] as? Int, OpenRouterClient.minimumTokens)
    }

    func testAGenerousBudgetIsLeftAlone() async throws {
        let stub = Stub(body: completion("ok"))
        _ = try await client(stub).complete(messages: [.user("x")], maxTokens: 4000)

        XCTAssertEqual(stub.seen.json["max_tokens"] as? Int, 4000)
    }

    /// When every model refuses, the error the user sees should be the first one — the
    /// preferred model's reason, not whatever the last resort happened to say.
    func testWhenEverythingFailsTheFirstFailureIsReported() async {
        let stub = Stub(
            status: 500, body: "{}",
            perModel: ["free/first": (429, #"{"error":{"message":"rate limited"}}"#)]
        )
        await XCTAssertThrowsError(
            try await chained(stub, ["free/first", "free/second"]).complete(messages: [.user("x")])
        ) { error in
            XCTAssertTrue(
                error.localizedDescription.contains("Free models"),
                "expected the 429 explanation, got \(error.localizedDescription)"
            )
        }
    }

    /// The free pool is split on whether a model accepts a JSON schema. Sending one to a
    /// model that doesn't support it fails the request, which would waste the fallback.
    func testAStepThatCannotTakeASchemaIsNotSentOne() async throws {
        let stub = Stub(
            body: completion(#"{"kcal":480}"#),
            perModel: ["strict/first": (429, "{}")]
        )
        let client = OpenRouterClient(
            apiKey: "sk-test",
            models: [
                .init(id: "strict/first", supportsSchema: true),
                .init(id: "loose/second", supportsSchema: false),
            ],
            transport: stub
        )
        _ = try await client.complete(messages: [.user("x")], schema: MealEstimator.schema)

        XCTAssertNotNil(stub.seen.body(of: 0)["response_format"], "the first step takes a schema")
        XCTAssertNil(stub.seen.body(of: 1)["response_format"], "the second one can't, so it isn't sent one")
    }

    // MARK: - Decoding what the model actually said

    private struct Sample: Codable, Equatable {
        let kcal: Int
    }

    func testBareJSONDecodes() throws {
        XCTAssertEqual(try OpenRouterClient.decode(Sample.self, from: #"{"kcal":480}"#), Sample(kcal: 480))
    }

    /// Free models fence their JSON far more often than they don't. Failing the whole
    /// estimate on three backticks would make the feature unusable on the default model.
    func testFencedJSONDecodes() throws {
        let text = """
        ```json
        {"kcal": 480}
        ```
        """
        XCTAssertEqual(try OpenRouterClient.decode(Sample.self, from: text), Sample(kcal: 480))
    }

    func testJSONWrappedInProseDecodes() throws {
        let text = "Happy to help! Here's the estimate:\n{\"kcal\": 480}\nLet me know if that helps."
        XCTAssertEqual(try OpenRouterClient.decode(Sample.self, from: text), Sample(kcal: 480))
    }

    func testAReplyWithNoJSONInItFails() {
        XCTAssertThrowsError(try OpenRouterClient.decode(Sample.self, from: "I can't tell from this photo."))
    }

    func testAnEmptyReplyIsAFailureRatherThanAnEmptyEstimate() async {
        let stub = Stub(body: completion("   "))
        await XCTAssertThrowsError(try await client(stub).complete(messages: [.user("x")])) { error in
            XCTAssertEqual(error as? OpenRouterError, .empty)
        }
    }
}

/// `XCTAssertThrowsError` predates async, and the shipped overload doesn't await.
func XCTAssertThrowsError<T>(
    _ expression: @autoclosure () async throws -> T,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ handler: (Error) -> Void = { _ in }
) async {
    do {
        _ = try await expression()
        XCTFail("expected an error", file: file, line: line)
    } catch {
        handler(error)
    }
}
