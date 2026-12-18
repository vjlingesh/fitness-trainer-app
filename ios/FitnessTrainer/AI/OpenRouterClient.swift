import Foundation

/// Anything that can carry one HTTP request. `URLSession` in the app, a stub in the tests.
///
/// The seam exists so the client obeys the same rule as `AdaptiveEngine` and `DayPlanner`:
/// plain values in, plain values out, nothing of its own. It's also where an on-device
/// model would slot in later without the callers knowing.
protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionTransport: HTTPTransport {
    var session: URLSession = .bounded

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OpenRouterError.transport("Not an HTTP response")
        }
        return (data, http)
    }
}

extension URLSession {
    /// A session that gives up rather than hanging.
    ///
    /// `URLRequest.timeoutInterval` alone doesn't bound this: it measures the gap between
    /// packets, and a provider that trickles keepalives while thinking never trips it. A
    /// free model stalled upstream held a request for over two minutes in testing, which on
    /// a phone is indistinguishable from the app being broken — and it happened at exactly
    /// the moment the fallback chain was supposed to be moving on to a model that works.
    /// `timeoutIntervalForResource` caps the whole thing.
    static let bounded: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 45     // silence between packets
        configuration.timeoutIntervalForResource = 75    // total, including the thinking
        configuration.waitsForConnectivity = false       // offline should fail now, not later
        return URLSession(configuration: configuration)
    }()
}

enum OpenRouterError: LocalizedError, Equatable {
    case missingKey
    case transport(String)
    /// The service answered, and said no. The body is included because OpenRouter's
    /// refusals are specific — an unroutable model id, a rate limit, an expired key — and
    /// a bare status code would send you to the website to find out which.
    case http(status: Int, body: String)
    case empty
    case malformed(String)

    var errorDescription: String? {
        switch self {
        case .missingKey:
            return "No OpenRouter key. Add one in More → AI."
        case .transport(let detail):
            return detail
        case .http(let status, let body):
            if status == 429 {
                // swiftlint:disable:next line_length - user-facing copy; breaking the sentence to fit a column limit makes it harder to edit
                return "Rate limited. Free models allow a limited number of requests a day — try again later, or set a paid model in More → AI."
            }
            return "OpenRouter returned \(status). \(body.prefix(200))"
        case .empty:
            return "The model returned nothing."
        case .malformed(let detail):
            return "Couldn't read the model's answer. \(detail)"
        }
    }
}

/// One call to OpenRouter's chat-completions endpoint.
///
/// Structs in, structs out. No SwiftData, no `Date()`, no view state — which is what lets
/// the whole thing be tested against a canned response.
struct OpenRouterClient {
    var apiKey: String
    /// The models to try, best first.
    ///
    /// A free model's daily allowance is small enough that running out mid-question is
    /// routine rather than exceptional, so one id was never enough. Each step also says
    /// whether it can be given a JSON schema — the free pool is split on that, and sending
    /// a schema to a model that doesn't support it fails the request outright.
    var models: [Step]
    var transport: HTTPTransport = URLSessionTransport()
    var endpoint = URL(string: "https://openrouter.ai/api/v1/chat/completions")!

    struct Step: Equatable {
        var id: String
        /// False for models without `structured_outputs`. Their JSON still arrives, fenced
        /// or wrapped in prose, and `decode` handles it.
        var supportsSchema: Bool = true
        /// True for anything that costs money, so the answer can say it was used.
        var paid: Bool = false
    }

    init(apiKey: String, models: [Step], transport: HTTPTransport = URLSessionTransport()) {
        self.apiKey = apiKey
        self.models = models
        self.transport = transport
    }

    init(apiKey: String, model: String, transport: HTTPTransport = URLSessionTransport()) {
        self.init(apiKey: apiKey, models: [Step(id: model)], transport: transport)
    }

    /// An answer, and which model actually produced it.
    ///
    /// The model travels with the reply rather than being logged and forgotten: a fallback
    /// that quietly spends money, or quietly answers with a weaker model, is worse than one
    /// that says so.
    struct Reply<Value> {
        var value: Value
        var model: String
        var fellBack: Bool
        var paid: Bool
    }

    // MARK: - What goes up

    struct Message: Equatable {
        var role: Role
        var text: String
        /// JPEG data, sent inline as a data URI. Kept as bytes rather than a `UIImage` so
        /// this file stays free of UIKit and testable off a device.
        var images: [Data] = []

        enum Role: String, Equatable { case system, user, assistant }

        static func system(_ text: String) -> Message { Message(role: .system, text: text) }
        static func user(_ text: String, images: [Data] = []) -> Message {
            Message(role: .user, text: text, images: images)
        }
        static func assistant(_ text: String) -> Message { Message(role: .assistant, text: text) }
    }

    /// A response shape the model is asked to honour. Free models vary in how well they
    /// obey it, which is why `decode` still copes with prose wrapped around the JSON.
    struct ResponseSchema {
        var name: String
        var schema: JSONValue
    }

    // MARK: - Sending

    /// The assistant's reply, as text, from the first model in the chain that answers.
    ///
    /// Walks the chain on a *retryable* failure only — the allowance is spent, the account
    /// is out of credit, the model has no provider today, the provider is down. A rejected
    /// key or a request this code built wrong fails immediately, because trying six models
    /// with the same bad key just takes six times as long to say the same thing.
    func complete(
        messages: [Message],
        schema: ResponseSchema? = nil,
        maxTokens: Int = 1200,
        temperature: Double = 0.2
    ) async throws -> Reply<String> {
        guard !apiKey.isEmpty else { throw OpenRouterError.missingKey }
        guard !models.isEmpty else { throw OpenRouterError.transport("No model configured.") }

        var firstFailure: Error?
        for (index, step) in models.enumerated() {
            do {
                let text = try await ask(step, messages, schema, maxTokens, temperature)
                return Reply(value: text, model: step.id, fellBack: index > 0, paid: step.paid)
            } catch {
                firstFailure = firstFailure ?? error
                // A failure that says nothing about this particular model — a rejected key,
                // a malformed request — is reported as-is and stops the walk.
                guard Self.isRetryable(error) else { throw error }
            }
        }
        // Everything refused. Report the preferred model's reason rather than the last
        // resort's: "the free allowance is spent" is the useful sentence, and "some model
        // you have never heard of returned a 500" is not.
        throw firstFailure ?? OpenRouterError.empty
    }

    /// The reply, decoded into `T`.
    func complete<T: Decodable>(
        messages: [Message],
        schema: ResponseSchema? = nil,
        as type: T.Type,
        maxTokens: Int = 1200,
        temperature: Double = 0.2
    ) async throws -> Reply<T> {
        let reply = try await complete(
            messages: messages, schema: schema, maxTokens: maxTokens, temperature: temperature
        )
        return Reply(
            value: try Self.decode(type, from: reply.value),
            model: reply.model,
            fellBack: reply.fellBack,
            paid: reply.paid
        )
    }

    /// Worth asking the next model about.
    ///
    /// A 402 is an empty account and a 404 is a model with no provider routing it today;
    /// both are about *this* model rather than about the request, so the next one may well
    /// work. A 401 is the key, and no other model will like it better.
    static func isRetryable(_ error: Error) -> Bool {
        // A timed-out or dropped connection is usually one provider having a bad minute, and
        // the next model in the chain is often served by someone else entirely. Without this
        // the walk stops on a network blip — which is the same as having no fallback on the
        // day it's needed. Cancellation is the user leaving, and is nobody's turn to retry.
        if let url = error as? URLError { return url.code != .cancelled }

        switch error as? OpenRouterError {
        case .http(let status, let body):
            // A withdrawn or renamed id comes back as a 400, not the 404 you'd expect —
            // verified against the live API. Without this a single stale id in the chain
            // stops the walk dead, which is the one moment the fallback exists for.
            if status == 400 { return Self.namesABadModel(body) }
            return status == 429 || status == 402 || status == 404 || (500..<600).contains(status)
        case .transport:
            // Includes an upstream provider failure reported inside a 200 body.
            return true
        case .empty, .malformed:
            // A model that answered with nothing, or with something unreadable, has failed
            // at the only thing being asked of it. The next one gets a turn.
            return true
        case .missingKey, .none:
            return false
        }
    }

    /// Whether a 400 is about the model rather than about the request.
    ///
    /// Every other 400 is this code's fault and retrying it just fails five more times.
    private static func namesABadModel(_ body: String) -> Bool {
        let text = body.lowercased()
        return text.contains("not a valid model")
            || text.contains("no endpoints found")
            || text.contains("no allowed providers")
    }

    /// Below this, a reasoning model spends the whole budget thinking and returns empty
    /// content — verified live against three of the free fallbacks, all of which answer
    /// normally at a realistic budget and return nothing at twenty tokens. Silently raising
    /// a too-small ceiling is better than a caller getting an unexplained empty answer.
    static let minimumTokens = 400

    /// One model, one request.
    private func ask(
        _ step: Step,
        _ messages: [Message],
        _ schema: ResponseSchema?,
        _ maxTokens: Int,
        _ temperature: Double
    ) async throws -> String {
        let request = request(step, messages, step.supportsSchema ? schema : nil, maxTokens, temperature)
        let (data, http) = try await transport.send(request)
        guard (200..<300).contains(http.statusCode) else {
            throw OpenRouterError.http(
                status: http.statusCode,
                body: String(data: data, encoding: .utf8) ?? ""
            )
        }

        let decoded: Completion
        do {
            decoded = try JSONDecoder().decode(Completion.self, from: data)
        } catch {
            throw OpenRouterError.malformed("\(error.localizedDescription)")
        }
        // OpenRouter reports upstream provider failures inside a 200 body, so a nil error
        // field is part of the success check rather than an edge case.
        if let message = decoded.error?.message { throw OpenRouterError.transport(message) }
        let text = decoded.choices?.first?.message.content ?? ""
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw OpenRouterError.empty
        }
        return text
    }

    /// Pull a `T` out of whatever the model actually said.
    ///
    /// A model that honours the schema returns bare JSON and the first attempt works. The
    /// free ones often don't: they fence it in triple backticks, or open with a sentence
    /// about how happy they are to help. Rather than fail the whole estimate on
    /// punctuation, take the outermost braces and try again.
    static func decode<T: Decodable>(_ type: T.Type, from text: String) throws -> T {
        let decoder = JSONDecoder()
        let candidates = [text, fenced(text), braced(text)].compactMap { $0 }
        var lastError: Error?
        for candidate in candidates {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            do {
                return try decoder.decode(type, from: Data(trimmed.utf8))
            } catch {
                lastError = error
            }
        }
        throw OpenRouterError.malformed(lastError?.localizedDescription ?? "no JSON in the reply")
    }

    /// The body of a ```json fence, if there is one.
    private static func fenced(_ text: String) -> String? {
        guard let open = text.range(of: "```") else { return nil }
        let afterTicks = text[open.upperBound...]
        // The fence's language tag, when present, runs to the end of that line.
        let body = afterTicks.first == "\n"
            ? afterTicks.dropFirst()
            : afterTicks.drop(while: { !$0.isNewline }).dropFirst()
        guard let close = body.range(of: "```") else { return String(body) }
        return String(body[..<close.lowerBound])
    }

    /// Everything from the first brace to the last.
    private static func braced(_ text: String) -> String? {
        guard let first = text.firstIndex(of: "{"), let last = text.lastIndex(of: "}"), first < last
        else { return nil }
        return String(text[first...last])
    }

    // MARK: - Wire format

    private func request(
        _ step: Step, _ messages: [Message], _ schema: ResponseSchema?,
        _ maxTokens: Int, _ temperature: Double
    ) -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // OpenRouter uses these two for its own attribution page. Harmless, and they keep
        // the requests identifiable in the dashboard when a bill looks wrong.
        request.setValue("https://github.com/fitness-trainer", forHTTPHeaderField: "HTTP-Referer")
        request.setValue("Fitness Trainer", forHTTPHeaderField: "X-Title")
        request.timeoutInterval = 90       // a vision call on a free model is not quick

        var body: [String: JSONValue] = [
            "model": .string(step.id),
            "max_tokens": .number(Double(max(maxTokens, Self.minimumTokens))),
            "temperature": .number(temperature),
            "messages": .array(messages.map(Self.encode)),
        ]
        if let schema {
            body["response_format"] = .object([
                "type": .string("json_schema"),
                "json_schema": .object([
                    "name": .string(schema.name),
                    "strict": .bool(true),
                    "schema": schema.schema,
                ]),
            ])
        }
        request.httpBody = try? JSONEncoder().encode(JSONValue.object(body))
        return request
    }

    private static func encode(_ message: Message) -> JSONValue {
        // A text-only message can use the string form, which every model accepts. The
        // array form is only needed once there's an image to carry.
        guard !message.images.isEmpty else {
            return .object(["role": .string(message.role.rawValue), "content": .string(message.text)])
        }
        var parts: [JSONValue] = [.object(["type": .string("text"), "text": .string(message.text)])]
        parts += message.images.map { image in
            .object([
                "type": .string("image_url"),
                "image_url": .object([
                    "url": .string("data:image/jpeg;base64,\(image.base64EncodedString())")
                ]),
            ])
        }
        return .object(["role": .string(message.role.rawValue), "content": .array(parts)])
    }

    private struct Completion: Decodable {
        let choices: [Choice]?
        let error: Failure?

        struct Choice: Decodable { let message: Content }
        struct Content: Decodable { let content: String? }
        struct Failure: Decodable { let message: String? }
    }
}

/// Just enough JSON to write a request body and a schema by hand.
///
/// A schema is an arbitrarily shaped object, which `Codable` has no way to express as a
/// Swift type — so it's expressed as a value instead.
indirect enum JSONValue: Encodable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    // MARK: - Schema shorthands

    static func type(_ name: String, description: String? = nil) -> JSONValue {
        var fields: [String: JSONValue] = ["type": .string(name)]
        if let description { fields["description"] = .string(description) }
        return .object(fields)
    }

    /// An object schema. Every property is required and additional ones are refused,
    /// because `strict: true` demands both and a half-filled estimate is worse than none.
    static func object(properties: [String: JSONValue], required: [String]? = nil) -> JSONValue {
        .object([
            "type": .string("object"),
            "properties": .object(properties),
            "required": .array((required ?? properties.keys.sorted()).map(JSONValue.string)),
            "additionalProperties": .bool(false),
        ])
    }

    static func array(of element: JSONValue, description: String? = nil) -> JSONValue {
        var fields: [String: JSONValue] = ["type": .string("array"), "items": element]
        if let description { fields["description"] = .string(description) }
        return .object(fields)
    }
}
