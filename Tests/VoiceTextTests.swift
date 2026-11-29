import XCTest

final class VoiceTextTests: XCTestCase {
    private let telegram = LaunchableApp(name: "Telegram", bundleID: nil, url: URL(fileURLWithPath: "/Applications/Telegram.app"))
    private let send = ScreenElement(id: 3, role: "Button", label: "Send", value: nil, frame: .zero, isTextInput: false, isFocused: false)

    private func record(_ summary: String, _ succeeded: Bool = true) -> VoiceStepRecord {
        VoiceStepRecord(action: .key(.tab), summary: summary, succeeded: succeeded)
    }

    func testProgressAndSummaryInEnglish() {
        XCTAssertEqual(VoiceText.performing(.launch(telegram), in: .en), "Opening Telegram")
        XCTAssertEqual(VoiceText.performed(.launch(telegram), in: .en), "Opened Telegram")
        XCTAssertEqual(VoiceText.performing(.press(send), in: .en), "Pressing “Send”")
        XCTAssertEqual(VoiceText.performed(.type(text: "I'll be there at five"), in: .en), "Typed “I'll be there at five”")
        XCTAssertEqual(VoiceText.performing(.key(.returnKey), in: .en), "Pressing ⏎")
        XCTAssertEqual(VoiceText.performed(.quit(appName: "Music"), in: .en), "Quit Music")
    }

    func testRussian() {
        XCTAssertEqual(VoiceText.performing(.launch(telegram), in: .ru), "Открываю Telegram")
        XCTAssertEqual(VoiceText.performed(.activate(appName: "Safari"), in: .ru), "Переключился на Safari")
        XCTAssertEqual(VoiceText.confirmPrompt(.send, in: .ru), "Отправить? ⏎ / Esc")
    }

    func testConfirmPrompt() {
        XCTAssertEqual(VoiceText.confirmPrompt(.send, in: .en), "Send? ⏎ / Esc")
        XCTAssertEqual(VoiceText.confirmPrompt(.discard, in: .en), "Close without saving? ⏎ / Esc")
    }

    func testLongTextIsShortened() {
        let long = String(repeating: "a", count: 100)
        XCTAssertLessThan(VoiceText.performing(.type(text: long), in: .en).count, 50)
    }

    func testOutcomeLines() {
        let steps = [record("Opened Telegram"), record("Pressed “Masha”"), record("Typed “hi”"), record("Pressed ⏎")]
        XCTAssertEqual(
            VoiceRunOutcome.stuck(steps: [record("Opened Telegram")], reason: "didn't find chat Masha").summaryLine(in: .en),
            "Opened Telegram · didn't find chat Masha"
        )
        XCTAssertEqual(VoiceRunOutcome.done(steps: steps).summaryLine(in: .en), "Pressed “Masha” · Typed “hi” · Pressed ⏎")
        XCTAssertEqual(VoiceRunOutcome.done(steps: []).summaryLine(in: .en), "Done")
        XCTAssertEqual(VoiceRunOutcome.cancelled(steps: steps).summaryLine(in: .en), "Typed “hi” · Pressed ⏎ · stopped")
        XCTAssertEqual(VoiceRunOutcome.failed(steps: [], message: "Jev error 502: x").summaryLine(in: .en), "Jev error 502: x")
        XCTAssertEqual(
            VoiceRunOutcome.stuck(steps: [record("Opened Telegram"), record("Pressing “Send” — didn't work", false)], reason: "r")
                .summaryLine(in: .en),
            "Opened Telegram · r",
            "failed steps are left out; the reason says what failed"
        )
        XCTAssertEqual(VoiceRunOutcome.stepLimit(steps: []).summaryLine(in: .de), "zu viele Schritte")
    }

    func testEveryLanguageHasEveryString() {
        for language in AppLanguage.allCases {
            XCTAssertTrue(VoiceText.performing(.launch(telegram), in: language).contains("Telegram"), language.rawValue)
            XCTAssertTrue(VoiceText.failed(.press(send), in: language).contains("Send"), language.rawValue)
            XCTAssertTrue(VoiceText.confirmPrompt(.delete, in: language).hasSuffix("⏎ / Esc"), language.rawValue)
            XCTAssertFalse(VoiceText.unsure(in: language).isEmpty, language.rawValue)
            XCTAssertFalse(VoiceText.noCommand(in: language).isEmpty, language.rawValue)
        }
    }
}
