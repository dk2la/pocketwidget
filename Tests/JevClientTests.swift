import XCTest

final class JevClientTests: XCTestCase {
    private func json(_ text: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }

    private let question = DecisionQuestion(
        instructions: "Which team should own this ticket?",
        options: [(key: "account", description: "Login issues."), (key: "payments", description: "Billing issues.")]
    )

    func testRequestBodyCarriesModelQuestionsAndCriteria() throws {
        let body = JevClient.requestBody(state: "plain text state", questions: ["team": question])
        XCTAssertEqual(body["model"] as? String, "typesafe/jev-1.14")
        XCTAssertEqual(body["state"] as? String, "plain text state")
        let team = try XCTUnwrap((body["questions"] as? [String: Any])?["team"] as? [String: Any])
        XCTAssertEqual(team["type"] as? String, "choice")
        XCTAssertEqual(team["instructions"] as? String, "Which team should own this ticket?")
        XCTAssertEqual(team["criteria"] as? [String: String], ["account": "Login issues.", "payments": "Billing issues."])
        // The body must serialize as JSON.
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: body))
    }

    func testJSONObjectStateIsSentAsAnObject() {
        let body = JevClient.requestBody(state: #"{"command": "open Telegram"}"#, questions: [:])
        XCTAssertEqual((body["state"] as? [String: Any])?["command"] as? String, "open Telegram")
    }

    func testParsesChoiceAnswerFromDocsFixture() throws {
        let answers = try JevClient.parseAnswers(json("""
        {"answers": {"team": {"choice": "payments", "confidence": 0.75,
          "probabilities": {"account": 0, "frontend": 0.16, "payments": 0.84}, "type": "choice"}},
         "id": "gen-dec-1", "model": "typesafe/jev-1.13-20260917"}
        """))
        XCTAssertEqual(answers["team"], DecisionAnswer(choice: "payments", confidence: 0.75))
    }

    func testRefusalAndOtherTypesAreNotAnswers() throws {
        let answers = try JevClient.parseAnswers(json("""
        {"answers": {
          "a": {"type": "refusal"},
          "b": {"type": "noul", "noul": 0.96},
          "c": {"type": "choice", "choice": "x", "confidence": 1.0}
        }}
        """))
        XCTAssertEqual(Array(answers.keys), ["c"])
    }

    func testMissingConfidenceFallsBackToTheChoiceProbability() throws {
        let answers = try JevClient.parseAnswers(json("""
        {"answers": {"q": {"type": "choice", "choice": "x", "probabilities": {"x": 0.6, "y": 0.4}}}}
        """))
        XCTAssertEqual(answers["q"]?.confidence, 0.6)
    }

    func testMalformedResponseThrows() {
        XCTAssertThrowsError(try JevClient.parseAnswers(json(#"{"nope": 1}"#)))
        XCTAssertThrowsError(try JevClient.parseAnswers(nil))
    }

    func testErrorsHaveReadableMessages() {
        let unauthorized = JevClient.error(status: 401, json: json(#"{"error": {"code": 401, "message": "Missing Authentication header"}}"#), data: Data())
        XCTAssertEqual(unauthorized, .badKey)
        XCTAssertEqual(JevClient.error(status: 402, json: nil, data: Data()), .noCredits)
        XCTAssertEqual(JevClient.error(status: 429, json: nil, data: Data()), .rateLimited)
        let server = JevClient.error(status: 502, json: json(#"{"error": {"code": 502, "message": "Provider returned error"}}"#), data: Data())
        XCTAssertEqual(server, .server(status: 502, message: "Provider returned error"))
        XCTAssertEqual(server.message(in: .en), "OpenRouter error 502: Provider returned error")
        XCTAssertTrue(JevError.badKey.message(in: .en).contains("OpenRouter key"))
        XCTAssertTrue(JevError.noCredits.message(in: .en).contains("credits"))
    }

    func testErrorMessagesAreLocalizedAndDoNotNameTheModel() {
        let errors: [JevError] = [.badKey, .noCredits, .rateLimited, .server(status: 500, message: "x"), .malformedResponse]
        for language in AppLanguage.allCases {
            for error in errors {
                let message = error.message(in: language)
                XCTAssertFalse(message.isEmpty, "\(error) \(language)")
                XCTAssertFalse(message.contains("Jev"), "\(error) \(language)")
            }
        }
        XCTAssertEqual(JevError.rateLimited.message(in: .ru), "Слишком много запросов. Повторите через минуту.")
        XCTAssertTrue(JevError.server(status: 503, message: "busy").message(in: .de).contains("503: busy"))
    }
}
