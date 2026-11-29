import Foundation

/// Why a Jev request failed. `message(in:)` words it for the capsule
/// (without the model's name); `errorDescription` is that in English, for logs.
enum JevError: Error, Equatable, LocalizedError {
    case badKey
    case noCredits
    case rateLimited
    case server(status: Int, message: String)
    case malformedResponse

    func message(in language: AppLanguage) -> String {
        switch self {
        case .badKey: L10nKey.voiceErrBadKey.text(in: language)
        case .noCredits: L10nKey.voiceErrNoCredits.text(in: language)
        case .rateLimited: L10nKey.voiceErrRateLimited.text(in: language)
        case let .server(status, message):
            L10nKey.voiceErrServer.text(in: language).replacingOccurrences(of: "%@", with: "\(status): \(message)")
        case .malformedResponse: L10nKey.voiceErrBadResponse.text(in: language)
        }
    }

    var errorDescription: String? { message(in: .en) }
}

/// Jev (`typesafe/jev-1.14`) through OpenRouter's Decisions endpoint. Only
/// `choice` questions. Payloads go through JSONSerialization like
/// `OpenAIClient`; building and parsing are static and pure for tests.
struct JevClient: DecisionMaking {
    static let defaultModel = "typesafe/jev-1.14"
    // swiftlint:disable:next force_unwrapping
    static let defaultEndpoint = URL(string: "https://openrouter.ai/api/alpha/decisions")!

    var apiKey: String
    var model: String
    var endpoint: URL
    var session: URLSession

    init(
        apiKey: String,
        model: String = JevClient.defaultModel,
        endpoint: URL = JevClient.defaultEndpoint,
        session: URLSession = .shared
    ) {
        self.apiKey = apiKey
        self.model = model
        self.endpoint = endpoint
        self.session = session
    }

    func decide(state: String, questions: [String: DecisionQuestion]) async throws -> [String: DecisionAnswer] {
        var request = URLRequest(url: endpoint, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(
            withJSONObject: Self.requestBody(model: model, state: state, questions: questions)
        )
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (200..<300).contains(status) else {
            throw Self.error(status: status, json: json, data: data)
        }
        return try Self.parseAnswers(json)
    }

    /// The request body. A `state` that is a JSON object goes as an object,
    /// anything else as a string.
    static func requestBody(
        model: String = JevClient.defaultModel,
        state: String,
        questions: [String: DecisionQuestion]
    ) -> [String: Any] {
        var wire: [String: Any] = [:]
        for (id, question) in questions {
            var criteria: [String: String] = [:]
            for option in question.options {
                criteria[option.key] = option.description
            }
            wire[id] = ["type": "choice", "instructions": question.instructions, "criteria": criteria]
        }
        let stateValue: Any
        if let object = (try? JSONSerialization.jsonObject(with: Data(state.utf8))) as? [String: Any] {
            stateValue = object
        } else {
            stateValue = state
        }
        return ["model": model, "state": stateValue, "questions": wire]
    }

    /// Choice answers by question id. Refusals and other answer types are
    /// left out, which callers treat as "not answered".
    static func parseAnswers(_ json: [String: Any]?) throws -> [String: DecisionAnswer] {
        guard let answers = json?["answers"] as? [String: Any] else {
            throw JevError.malformedResponse
        }
        var result: [String: DecisionAnswer] = [:]
        for (id, raw) in answers {
            guard let answer = raw as? [String: Any],
                  answer["type"] as? String == "choice",
                  let choice = answer["choice"] as? String
            else { continue }
            let probability = (answer["probabilities"] as? [String: Any])?[choice] as? Double
            let confidence = answer["confidence"] as? Double ?? probability ?? 0
            result[id] = DecisionAnswer(choice: choice, confidence: confidence)
        }
        return result
    }

    static func error(status: Int, json: [String: Any]?, data: Data) -> JevError {
        switch status {
        case 401: return .badKey
        case 402: return .noCredits
        case 429: return .rateLimited
        default:
            if let message = (json?["error"] as? [String: Any])?["message"] as? String {
                return .server(status: status, message: message)
            }
            let snippet = (String(bytes: data.prefix(200), encoding: .utf8) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return .server(status: status, message: snippet.isEmpty ? "no details" : snippet)
        }
    }
}
