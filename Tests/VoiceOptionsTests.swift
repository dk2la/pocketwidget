import XCTest

final class VoiceOptionsTests: XCTestCase {
    private let telegram = LaunchableApp(name: "Telegram", bundleID: nil, url: URL(fileURLWithPath: "/Applications/Telegram.app"))
    private let send = ScreenElement(id: 7, role: "Button", label: "Send", value: nil, frame: .zero, isTextInput: false, isFocused: false)
    private let search = ScreenElement(id: 2, role: "TextField", label: "Search", value: "Ma", frame: .zero, isTextInput: true, isFocused: true)

    private func snapshot(_ elements: [ScreenElement], app: String? = "Telegram") -> ScreenSnapshot {
        ScreenSnapshot(frontmostApp: app, frontmostBundleID: nil, windowTitle: "Chats", elements: elements, runningApps: [])
    }

    private func plan(
        _ snapshot: ScreenSnapshot,
        apps: [AppMatch] = [],
        fragments: [String] = ["Masha", "I'll be there at five"],
        history: [VoiceStepRecord] = []
    ) -> VoiceStepPlan {
        VoiceOptions.plan(command: "write to Masha: I'll be there at five", snapshot: snapshot, apps: apps, fragments: fragments, history: history)
    }

    private func keys(_ plan: VoiceStepPlan, _ question: String = VoiceOptions.stepQuestion) -> [String] {
        plan.questions[question]?.options.map(\.key) ?? []
    }

    private func description(_ plan: VoiceStepPlan, _ key: String) -> String? {
        plan.questions[VoiceOptions.stepQuestion]?.options.first { $0.key == key }?.description
    }

    func testStepOptionsCoverAppsElementsAndKeys() {
        let apps = [AppMatch(name: "Telegram", app: telegram, isRunning: false), AppMatch(name: "Music", app: nil, isRunning: true)]
        let plan = plan(snapshot([send, search], app: "Finder"), apps: apps)
        let stepKeys = keys(plan)
        for key in ["done", "launch_0", "activate_1", "quit_1", "press_7", "press_2", "fill_2", "type",
                    "key_return", "key_tab", "key_escape", "key_down", "key_up"] {
            XCTAssertTrue(stepKeys.contains(key), key)
        }
        XCTAssertFalse(stepKeys.contains("fill_7"), "buttons take no text")
        XCTAssertFalse(stepKeys.contains("launch_1"), "Music is running, not launchable")
        XCTAssertEqual(description(plan, "press_7"), "Press button “Send” in Finder")
        XCTAssertEqual(description(plan, "fill_2"), "Type into field “Search” (now: “Ma”)")
    }

    func testTextQuestionOnlyWhenTextCanBeEntered() {
        let withField = plan(snapshot([search]))
        XCTAssertEqual(keys(withField, VoiceOptions.textQuestion), ["t_0", "t_1"])
        let buttonsOnly = plan(snapshot([send]))
        XCTAssertNil(buttonsOnly.questions[VoiceOptions.textQuestion])
        XCTAssertFalse(keys(buttonsOnly).contains("type"), "nothing focused takes text")
    }

    func testOptionsStayWithinTheLimit() {
        let fields = (0..<300).map {
            ScreenElement(id: $0, role: "TextField", label: "Field \($0)", value: nil, frame: .zero, isTextInput: true, isFocused: false)
        }
        let plan = plan(snapshot(fields), fragments: (0..<400).map { "fragment \($0)" })
        XCTAssertLessThanOrEqual(keys(plan).count, 255)
        XCTAssertLessThanOrEqual(keys(plan, VoiceOptions.textQuestion).count, 255)
        XCTAssertTrue(keys(plan).contains("press_0"), "the most relevant elements are kept")
        XCTAssertTrue(keys(plan).allSatisfy { $0.count <= 64 && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" } })
    }

    func testResolvesAnswersToActions() {
        let apps = [AppMatch(name: "Telegram", app: telegram, isRunning: false)]
        let plan = plan(snapshot([send, search]), apps: apps)
        func pick(_ step: String, text: String? = nil, confidence: Double = 0.9) -> VoicePick {
            var answers = ["step": DecisionAnswer(choice: step, confidence: confidence)]
            if let text { answers["text"] = DecisionAnswer(choice: text, confidence: 0.6) }
            return plan.resolve(answers)
        }
        XCTAssertEqual(pick("launch_0"), .action(.launch(telegram), confidence: 0.9))
        XCTAssertEqual(pick("press_7"), .action(.press(send), confidence: 0.9))
        XCTAssertEqual(pick("key_return"), .action(.key(.returnKey), confidence: 0.9))
        XCTAssertEqual(pick("done"), .done(confidence: 0.9))
        XCTAssertEqual(pick("fill_2", text: "t_1"), .action(.fill(search, text: "I'll be there at five"), confidence: 0.6),
                       "fill takes the picked fragment and the lower confidence")
        XCTAssertEqual(pick("type", text: "t_0"), .action(.type(text: "Masha"), confidence: 0.6))
        XCTAssertEqual(pick("fill_2"), .unanswered, "no text answer")
        XCTAssertEqual(pick("press_999"), .unanswered)
        XCTAssertEqual(plan.resolve([:]), .unanswered)
    }

    func testStateCarriesCommandScreenAndHistory() throws {
        let history = [VoiceStepRecord(action: .launch(telegram), summary: "Opened Telegram", succeeded: true)]
        let plan = plan(snapshot([search]), history: history)
        let state = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(plan.state.utf8)) as? [String: Any])
        XCTAssertEqual(state["command"] as? String, "write to Masha: I'll be there at five")
        XCTAssertEqual(state["frontmost_app"] as? String, "Telegram")
        XCTAssertEqual(state["window_title"] as? String, "Chats")
        XCTAssertEqual(state["steps_done"] as? [String], ["Opened Telegram"])
        XCTAssertNotNil(state["task"] as? String)
    }
}
