import XCTest

final class RiskClassifierTests: XCTestCase {
    private func element(_ label: String, role: String = "Button", textInput: Bool = false) -> ScreenElement {
        ScreenElement(id: 1, role: role, label: label, value: nil, frame: .zero, isTextInput: textInput, isFocused: false)
    }

    private func risk(_ action: VoiceAction, after history: [VoiceAction] = []) -> RiskKind? {
        RiskClassifier.risk(
            of: action,
            history: history.map { VoiceStepRecord(action: $0, summary: "", succeeded: true) }
        )
    }

    func testSendButtonsInSeveralLanguages() {
        for label in ["Send", "Send Message", "Отправить", "Envoyer", "Enviar", "Senden", "Invia", "发送", "送信", "보내기"] {
            XCTAssertEqual(risk(.press(element(label))), .send, label)
        }
    }

    func testDeleteButtons() {
        for label in ["Delete", "Move to Trash", "Remove", "Удалить", "Supprimer", "Eliminar", "Löschen", "删除", "削除", "삭제"] {
            XCTAssertEqual(risk(.press(element(label))), .delete, label)
        }
    }

    func testDontSaveIsDiscard() {
        for label in ["Don't Save", "Don’t Save", "Discard", "Не сохранять", "Ne pas enregistrer", "No guardar", "Nicht sichern", "不保存", "保存しない"] {
            XCTAssertEqual(risk(.press(element(label))), .discard, label)
        }
    }

    func testOrdinaryPressesAreSafe() {
        for label in ["Save", "Sender", "Open", "Deleted Messages", "New Message", "Сохранить"] {
            XCTAssertNil(risk(.press(element(label))), label)
        }
        XCTAssertNil(risk(.press(element("Trash", role: "Row"))), "navigating to the Trash mailbox is fine")
    }

    func testReturnRightAfterTypingIsSending() {
        let message = element("Message", role: "TextArea", textInput: true)
        XCTAssertEqual(risk(.key(.returnKey), after: [.fill(message, text: "hi")]), .send)
        XCTAssertEqual(risk(.key(.returnKey), after: [.type(text: "hi")]), .send)
        XCTAssertNil(risk(.key(.returnKey)))
        XCTAssertNil(risk(.key(.returnKey), after: [.type(text: "hi"), .key(.down)]))
        XCTAssertNil(risk(.key(.tab), after: [.type(text: "hi")]))
    }

    func testReturnAfterFillingASearchFieldIsSafe() {
        let search = element("Search", role: "TextField", textInput: true)
        XCTAssertNil(risk(.key(.returnKey), after: [.fill(search, text: "Masha")]))
    }

    func testReturnAfterTypingIntoASearchFieldIsSafe() {
        let typed = { (field: ScreenElement) in
            [VoiceStepRecord(action: .type(text: "Masha"), summary: "", succeeded: true, field: field)]
        }
        XCTAssertNil(RiskClassifier.risk(of: .key(.returnKey), history: typed(element("Search", role: "TextField", textInput: true))))
        XCTAssertNil(RiskClassifier.risk(of: .key(.returnKey), history: typed(element("Поиск", role: "SearchField", textInput: true))))
        XCTAssertEqual(
            RiskClassifier.risk(of: .key(.returnKey), history: typed(element("Message", role: "TextArea", textInput: true))),
            .send
        )
    }

    func testQuitAndLaunchAreSafe() {
        XCTAssertNil(risk(.quit(appName: "TextEdit")))
        XCTAssertNil(risk(.activate(appName: "Telegram")))
    }
}
