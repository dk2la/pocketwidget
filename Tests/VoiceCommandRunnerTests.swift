import XCTest

// MARK: - Fakes for the four seams

@MainActor
private final class FakeScreen: ScreenReading {
    /// Served in order; the last one repeats.
    var snapshots: [ScreenSnapshot]
    var apps: [LaunchableApp]
    private(set) var reads = 0

    init(_ snapshots: [ScreenSnapshot], apps: [LaunchableApp] = []) {
        self.snapshots = snapshots
        self.apps = apps
    }

    func snapshot() async -> ScreenSnapshot {
        defer { reads += 1 }
        return snapshots[min(reads, snapshots.count - 1)]
    }

    func installedApps() -> [LaunchableApp] { apps }
}

@MainActor
private final class FakeHands: ActionPerforming {
    var results: [Bool] = []
    private(set) var performed: [VoiceAction] = []

    func perform(_ action: VoiceAction) async -> Bool {
        performed.append(action)
        return performed.count <= results.count ? results[performed.count - 1] : true
    }
}

@MainActor
private final class FakeConfirmer: StepConfirming {
    var answer: Bool
    private(set) var prompts: [String] = []

    init(answer: Bool) { self.answer = answer }

    func confirm(_ prompt: String, risk: RiskKind) async -> Bool {
        prompts.append(prompt)
        return answer
    }
}

/// Answers each request with the next scripted reply; the script sees the
/// questions so it can find option keys.
private actor ScriptedDecider: DecisionMaking {
    typealias Reply = @Sendable ([String: DecisionQuestion]) throws -> [String: DecisionAnswer]
    private var replies: [Reply]
    private(set) var states: [String] = []

    init(_ replies: [Reply]) { self.replies = replies }

    func decide(state: String, questions: [String: DecisionQuestion]) async throws -> [String: DecisionAnswer] {
        states.append(state)
        guard !replies.isEmpty else { return [:] }
        return try replies.removeFirst()(questions)
    }
}

private final class QuestionRecorder: @unchecked Sendable {
    var questions: [String: DecisionQuestion]?
}

private struct HangingDecider: DecisionMaking {
    func decide(state: String, questions: [String: DecisionQuestion]) async throws -> [String: DecisionAnswer] {
        try await Task.sleep(for: .seconds(30))
        return [:]
    }
}

private func step(_ key: String, _ confidence: Double = 0.9) -> ScriptedDecider.Reply {
    { _ in ["step": DecisionAnswer(choice: key, confidence: confidence)] }
}

/// Picks `key` and the text fragment equal to `text`.
private func step(_ key: String, typing text: String) -> ScriptedDecider.Reply {
    { questions in
        let fragment = questions["text"]?.options.first { $0.description == "“\(text)”" }?.key ?? "missing"
        return ["step": DecisionAnswer(choice: key, confidence: 0.9), "text": DecisionAnswer(choice: fragment, confidence: 0.8)]
    }
}

// MARK: - Tests

@MainActor
final class VoiceCommandRunnerTests: XCTestCase {
    private let telegram = LaunchableApp(name: "Telegram", bundleID: nil, url: URL(fileURLWithPath: "/Applications/Telegram.app"))
    private let masha = ScreenElement(id: 4, role: "Row", label: "Masha", value: nil, frame: .zero, isTextInput: false, isFocused: false)
    private let message = ScreenElement(id: 9, role: "TextArea", label: "Message", value: nil, frame: .zero, isTextInput: true, isFocused: true)
    private let delete = ScreenElement(id: 5, role: "Button", label: "Delete Chat", value: nil, frame: .zero, isTextInput: false, isFocused: false)

    private var events: [VoiceRunEvent] = []

    override func setUp() async throws {
        L10n.shared.language = .en
        events = []
    }

    private func telegramScreen(_ elements: [ScreenElement]) -> ScreenSnapshot {
        ScreenSnapshot(frontmostApp: "Telegram", frontmostBundleID: nil, windowTitle: "Telegram", elements: elements, runningApps: ["Telegram"])
    }

    private func runner(
        screen: FakeScreen,
        hands: FakeHands = FakeHands(),
        decider: DecisionMaking,
        confirmer: FakeConfirmer = FakeConfirmer(answer: true),
        maxSteps: Int = 40
    ) -> VoiceCommandRunner {
        VoiceCommandRunner(screen: screen, hands: hands, decider: decider, confirmer: confirmer, maxSteps: maxSteps, settle: {})
    }

    private func run(_ runner: VoiceCommandRunner, _ phrase: String) async -> VoiceRunOutcome {
        await runner.run(phrase: phrase) { [weak self] event in self?.events.append(event) }
    }

    func testMultiStepCommandRunsToDone() async {
        let screen = FakeScreen([.empty, telegramScreen([masha, message])], apps: [telegram])
        let hands = FakeHands()
        let confirmer = FakeConfirmer(answer: true)
        let decider = ScriptedDecider([
            step("launch_0"),
            step("press_4"),
            step("fill_9", typing: "I'll be there at five"),
            step("key_return"),
            step("done"),
        ])
        let outcome = await run(
            runner(screen: screen, hands: hands, decider: decider, confirmer: confirmer),
            "Pocket, open Telegram, open the chat with Masha, write her: I'll be there at five"
        )

        XCTAssertEqual(hands.performed, [
            .launch(telegram), .press(masha), .fill(message, text: "I'll be there at five"), .key(.returnKey),
        ])
        guard case .done(let steps) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(steps.map(\.summary), ["Opened Telegram", "Pressed “Masha”", "Typed “I'll be there at five”", "Pressed ⏎"])
        XCTAssertEqual(confirmer.prompts, ["Send? ⏎ / Esc"], "Return after typing a message asks first")
        XCTAssertEqual(events.first, .thinking)
        XCTAssertTrue(events.contains(.performing("Opening Telegram")))
        XCTAssertTrue(events.contains(.confirming("Send? ⏎ / Esc", .send)))

        let states = await decider.states
        XCTAssertTrue(states[1].contains("Opened Telegram"), "later steps see what was done")
        XCTAssertFalse(states[0].contains("Pocket,"), "the wake word is dropped")
    }

    func testThePartBeingWorkedOnCarriesIntoTheNextRequest() async {
        let pickSecondPart: ScriptedDecider.Reply = { questions in
            XCTAssertEqual(questions["part"]?.options.map(\.description), ["“open Telegram”", "“find Masha”"])
            return ["step": DecisionAnswer(choice: "launch_0", confidence: 0.9), "part": DecisionAnswer(choice: "p_1", confidence: 0.8)]
        }
        let decider = ScriptedDecider([pickSecondPart, step("done")])
        _ = await run(runner(screen: FakeScreen([.empty], apps: [telegram]), decider: decider), "open Telegram and find Masha")

        let states = await decider.states
        XCTAssertTrue(states[0].contains("\"working_on\":\"open Telegram\""), states[0])
        XCTAssertTrue(states[1].contains("\"working_on\":\"find Masha\""), states[1])
        XCTAssertTrue(states[1].contains("Opened Telegram"))
    }

    func testStepsReachTheModelInEnglishWithTheFieldTypedInto() async {
        L10n.shared.language = .ru
        let search = ScreenElement(id: 2, role: "SearchField", label: "Search", value: nil, frame: .zero, isTextInput: true, isFocused: true)
        let decider = ScriptedDecider([step("type", typing: "Masha"), step("done")])
        _ = await run(runner(screen: FakeScreen([telegramScreen([search])]), decider: decider), "find Masha")

        let states = await decider.states
        XCTAssertTrue(states[1].contains("Typed “Masha” into field “Search”"), states[1])
    }

    func testReturnAfterTypingIntoTheFocusedSearchFieldDoesNotAsk() async {
        let search = ScreenElement(id: 2, role: "SearchField", label: "Search", value: nil, frame: .zero, isTextInput: true, isFocused: true)
        let hands = FakeHands()
        let confirmer = FakeConfirmer(answer: false)
        let outcome = await run(
            runner(
                screen: FakeScreen([telegramScreen([search])]),
                hands: hands,
                decider: ScriptedDecider([step("type", typing: "Masha"), step("key_return"), step("done")]),
                confirmer: confirmer
            ),
            "find Masha"
        )
        XCTAssertEqual(hands.performed, [.type(text: "Masha"), .key(.returnKey)])
        XCTAssertEqual(confirmer.prompts, [])
        guard case .done = outcome else { return XCTFail("\(outcome)") }
    }

    func testDecliningAConfirmationCancels() async {
        let hands = FakeHands()
        let confirmer = FakeConfirmer(answer: false)
        let outcome = await run(
            runner(screen: FakeScreen([telegramScreen([delete])]), hands: hands, decider: ScriptedDecider([step("press_5")]), confirmer: confirmer),
            "delete the chat"
        )
        XCTAssertEqual(outcome, .cancelled(steps: []))
        XCTAssertEqual(hands.performed, [], "nothing risky runs without ⏎")
        XCTAssertEqual(confirmer.prompts, ["Delete? ⏎ / Esc"])
    }

    func testAcceptingAConfirmationPerforms() async {
        let hands = FakeHands()
        let outcome = await run(
            runner(screen: FakeScreen([telegramScreen([delete])]), hands: hands, decider: ScriptedDecider([step("press_5"), step("done")])),
            "delete the chat"
        )
        XCTAssertEqual(hands.performed, [.press(delete)])
        guard case .done = outcome else { return XCTFail("\(outcome)") }
    }

    func testLowConfidenceStopsWithoutActing() async {
        let hands = FakeHands()
        let outcome = await run(
            runner(screen: FakeScreen([telegramScreen([masha])]), hands: hands, decider: ScriptedDecider([step("press_4", 0.2)])),
            "open the chat with Masha"
        )
        XCTAssertEqual(outcome, .stuck(steps: [], reason: "not sure what to do next"))
        XCTAssertEqual(hands.performed, [])
    }

    private let twoParts = "open Telegram, open the chat with Masha"

    /// Picks the `remaining` option described as `part`.
    private func remaining(_ part: String, _ confidence: Double = 0.8) -> ScriptedDecider.Reply {
        { questions in
            let key = questions["remaining"]?.options.first { $0.description == "“\(part)”" }?.key ?? "missing"
            return ["remaining": DecisionAnswer(choice: key, confidence: confidence)]
        }
    }

    func testStuckSaysWhichPartIsLeft() async {
        let decider = ScriptedDecider([step("launch_0"), step("press_4", 0.2), remaining("open the chat with Masha")])
        let outcome = await run(
            runner(screen: FakeScreen([.empty, telegramScreen([masha])], apps: [telegram]), decider: decider),
            twoParts
        )
        guard case let .stuck(steps, reason) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(reason, "stuck at “open the chat with Masha”")
        XCTAssertEqual(outcome.summaryLine(in: .en), "Opened Telegram · stuck at “open the chat with Masha”")
        XCTAssertEqual(steps.count, 1)
        let states = await decider.states
        XCTAssertEqual(states.count, 3, "one extra request for the reason")
        XCTAssertTrue(states[2].contains("Opened Telegram"))
    }

    func testRemainingQuestionOffersThePartsAndTheWholeCommand() async {
        let asked = QuestionRecorder()
        let decider = ScriptedDecider([{ _ in [:] }, { questions in asked.questions = questions; return [:] }])
        _ = await run(runner(screen: FakeScreen([.empty]), decider: decider), twoParts)
        XCTAssertEqual(
            asked.questions?["remaining"]?.options.map(\.description),
            ["“open Telegram”", "“open the chat with Masha”", "“\(twoParts)”"]
        )
    }

    func testUnsureAboutWhatIsLeftFallsBackToTheGenericReason() async {
        let decider = ScriptedDecider([{ _ in [:] }, remaining("open Telegram", 0.2)])
        let outcome = await run(runner(screen: FakeScreen([.empty]), decider: decider), twoParts)
        XCTAssertEqual(outcome, .stuck(steps: [], reason: "not sure what to do next"))
    }

    func testFailedRemainingRequestFallsBackToTheStepsReason() async {
        let hands = FakeHands()
        hands.results = [false]
        let decider = ScriptedDecider([step("press_4"), { _ in throw JevError.rateLimited }])
        let outcome = await run(runner(screen: FakeScreen([telegramScreen([masha])]), hands: hands, decider: decider), twoParts)
        let failed = "Pressing “Masha” — didn't work"
        XCTAssertEqual(outcome, .stuck(steps: [VoiceStepRecord(action: .press(masha), summary: failed, succeeded: false)], reason: failed))
    }

    func testRefusalIsStuck() async {
        let outcome = await run(runner(screen: FakeScreen([.empty]), decider: ScriptedDecider([{ _ in [:] }])), "do something")
        XCTAssertEqual(outcome, .stuck(steps: [], reason: "not sure what to do next"))
    }

    func testFailedStepIsStuckWithItsReason() async {
        let hands = FakeHands()
        hands.results = [false]
        let outcome = await run(
            runner(screen: FakeScreen([telegramScreen([masha])]), hands: hands, decider: ScriptedDecider([step("press_4")])),
            "open the chat with Masha"
        )
        guard case let .stuck(steps, reason) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(reason, "Pressing “Masha” — didn't work")
        XCTAssertEqual(steps.map(\.succeeded), [false])
    }

    func testStepLimit() async {
        let hands = FakeHands()
        let decider = ScriptedDecider(Array(repeating: step("key_down"), count: 10))
        let outcome = await run(runner(screen: FakeScreen([.empty]), hands: hands, decider: decider, maxSteps: 3), "scroll down forever")
        guard case .stepLimit(let steps) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(steps.count, 3)
        XCTAssertEqual(hands.performed.count, 3)
    }

    func testDecisionErrorFails() async {
        let decider = ScriptedDecider([{ _ in throw JevError.noCredits }])
        let outcome = await run(runner(screen: FakeScreen([.empty]), decider: decider), "open Telegram")
        XCTAssertEqual(outcome, .failed(steps: [], message: JevError.noCredits.message(in: .en)))
    }

    func testCancellingTheTaskStops() async {
        let hands = FakeHands()
        let runner = runner(screen: FakeScreen([.empty]), hands: hands, decider: HangingDecider())
        let task = Task { await runner.run(phrase: "open Telegram") { _ in } }
        try? await Task.sleep(for: .milliseconds(50))
        task.cancel()
        let outcome = await task.value
        XCTAssertEqual(outcome, .cancelled(steps: []))
        XCTAssertEqual(hands.performed, [])
    }

    func testEmptyPhraseIsStuckRightAway() async {
        let decider = ScriptedDecider([])
        let outcome = await run(runner(screen: FakeScreen([.empty]), decider: decider), "Pocket.")
        XCTAssertEqual(outcome, .stuck(steps: [], reason: "Didn't catch that"))
        let asked = await decider.states
        XCTAssertEqual(asked, [])
    }
}
