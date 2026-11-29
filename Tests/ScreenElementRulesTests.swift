import CoreGraphics
import XCTest

/// The pure half of voice control's screen reader and performer.
final class ScreenElementRulesTests: XCTestCase {
    // MARK: - Labels

    private func label(
        role: String = "Button",
        input: Bool = false,
        title: String? = nil,
        description: String? = nil,
        value: String? = nil,
        placeholder: String? = nil,
        help: String? = nil,
        text: String? = nil
    ) -> String? {
        ScreenElementRules.label(
            role: role,
            isTextInput: input,
            sources: .init(title: title, description: description, value: value, placeholder: placeholder, help: help, firstText: text)
        )
    }

    func testLabelPrefersTitleThenDescription() {
        XCTAssertEqual(label(title: "Send", description: "Send message"), "Send")
        XCTAssertEqual(label(title: "  ", description: "Send message"), "Send message")
    }

    func testLabelFallsThroughToFirstText() {
        XCTAssertEqual(label(role: "Row", text: "Masha"), "Masha")
        XCTAssertEqual(label(help: "Opens settings", text: "Masha"), "Opens settings")
    }

    func testValueNamesControlsButNotFields() {
        XCTAssertEqual(label(role: "PopUpButton", value: "Helvetica"), "Helvetica")
        XCTAssertEqual(label(role: "TextField", input: true, value: "draft", placeholder: "Message"), "Message")
    }

    func testUnlabelledFieldIsTextFieldAndOtherIsDropped() {
        XCTAssertEqual(label(role: "TextField", input: true), "text field")
        XCTAssertEqual(label(role: "SearchField", input: true), "search field")
        XCTAssertNil(label(role: "Button"))
    }

    func testCleanCollapsesWhitespaceAndCaps() {
        XCTAssertEqual(ScreenElementRules.clean(" New\n  chat ", limit: 50), "New chat")
        XCTAssertEqual(ScreenElementRules.clean("abcdef", limit: 3), "abc…")
        XCTAssertNil(ScreenElementRules.clean("\n \t", limit: 3))
    }

    func testRoleDropsPrefix() {
        XCTAssertEqual(ScreenElementRules.role(fromAX: "AXMenuBarItem"), "MenuBarItem")
        XCTAssertEqual(ScreenElementRules.role(fromAX: "Custom"), "Custom")
    }

    // MARK: - Visibility

    private let screens = [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: 1440, y: -200, width: 1920, height: 1080)]

    func testVisibleOnEitherScreen() {
        XCTAssertTrue(ScreenElementRules.isVisible(frame: CGRect(x: 10, y: 10, width: 20, height: 20), screens: screens, clip: nil))
        XCTAssertTrue(ScreenElementRules.isVisible(frame: CGRect(x: 2000, y: -100, width: 20, height: 20), screens: screens, clip: nil))
    }

    func testZeroSizeAndOffscreenAreHidden() {
        XCTAssertFalse(ScreenElementRules.isVisible(frame: CGRect(x: 10, y: 10, width: 0, height: 20), screens: screens, clip: nil))
        XCTAssertFalse(ScreenElementRules.isVisible(frame: CGRect(x: -500, y: 10, width: 20, height: 20), screens: screens, clip: nil))
    }

    func testOutsideClipIsHidden() {
        let clip = CGRect(x: 100, y: 100, width: 300, height: 300)
        XCTAssertFalse(ScreenElementRules.isVisible(frame: CGRect(x: 100, y: 500, width: 50, height: 20), screens: screens, clip: clip))
        XCTAssertTrue(ScreenElementRules.isVisible(frame: CGRect(x: 100, y: 390, width: 50, height: 20), screens: screens, clip: clip))
    }

    func testCocoaFrameFlipsToTopLeft() {
        // A second screen above the primary one: Cocoa y 900…1980, AX y -1080…0.
        let ax = ScreenElementRules.axFrame(cocoa: CGRect(x: 0, y: 900, width: 1920, height: 1080), primaryHeight: 900)
        XCTAssertEqual(ax, CGRect(x: 0, y: -1080, width: 1920, height: 1080))
    }

    // MARK: - Order

    private func element(_ id: Int, x: CGFloat, y: CGFloat, input: Bool = false, focused: Bool = false) -> ScreenElement {
        ScreenElement(
            id: id, role: input ? "TextField" : "Button", label: "\(id)", value: nil,
            frame: CGRect(x: x, y: y, width: 10, height: 10), isTextInput: input, isFocused: focused
        )
    }

    func testFocusedThenInputsThenReadingOrder() {
        let elements = [
            element(0, x: 300, y: 100),
            element(1, x: 10, y: 102), // same line as 0, further left
            element(2, x: 10, y: 50),
            element(3, x: 500, y: 500, input: true),
            element(4, x: 900, y: 900, focused: true),
        ]
        XCTAssertEqual(ScreenElementRules.ordered(elements).map(\.id), [4, 3, 2, 1, 0])
    }

    func testOrderIsCapped() {
        let elements = (0..<10).map { element($0, x: 0, y: CGFloat($0) * 20) }
        XCTAssertEqual(ScreenElementRules.ordered(elements, cap: 3).map(\.id), [0, 1, 2])
    }

    // MARK: - Chromium

    func testChromiumRecognizedByFrameworkOrBundle() {
        XCTAssertTrue(ScreenElementRules.isChromiumLike(bundleID: "com.tinyspeck.slackmacgap", frameworkNames: ["Electron Framework.framework"]))
        XCTAssertTrue(ScreenElementRules.isChromiumLike(bundleID: "x", frameworkNames: ["Google Chrome Framework.framework"]))
        XCTAssertTrue(ScreenElementRules.isChromiumLike(bundleID: "com.brave.Browser", frameworkNames: []))
        XCTAssertFalse(ScreenElementRules.isChromiumLike(bundleID: "com.apple.finder", frameworkNames: ["Sparkle.framework"]))
    }

    // MARK: - Input

    func testTypingChunksKeepSurrogatePairsWhole() {
        let text = String(repeating: "a", count: 19) + "😀" + "b"
        let chunks = ScreenElementRules.typingChunks(text, size: 20)
        XCTAssertEqual(chunks.map(\.count), [19, 3])
        XCTAssertEqual(String(utf16CodeUnits: chunks.flatMap { $0 }, count: chunks.flatMap { $0 }.count), text)
    }

    func testTypingChunksSplitLongText() {
        XCTAssertEqual(ScreenElementRules.typingChunks(String(repeating: "я", count: 45)).map(\.count), [20, 20, 5])
        XCTAssertTrue(ScreenElementRules.typingChunks("").isEmpty)
    }

    func testGlideEndsOnTargetAndEases() {
        let path = ScreenElementRules.glidePath(from: .zero, to: CGPoint(x: 100, y: 50), steps: 15)
        XCTAssertEqual(path.count, 15)
        XCTAssertEqual(path.last, CGPoint(x: 100, y: 50))
        // Ease-in: the first step is shorter than the middle one.
        XCTAssertLessThan(path[0].x, path[8].x - path[7].x)
    }

    func testKeyCodes() {
        XCTAssertEqual(VoiceKey.allCases.map(ScreenElementRules.keyCode(for:)), [36, 48, 53, 125, 126, 37, 3, 17])
    }
}
