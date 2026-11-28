import AppKit
import XCTest

/// Esc closes an update window that has a single button but no Esc key
/// equivalent ("You're up to date", an update error, "Checking…").
@MainActor
final class EscapeClosesTests: XCTestCase {
    private func window(buttons: [NSButton], panel: Bool = false) -> NSWindow {
        let frame = NSRect(x: 0, y: 0, width: 300, height: 120)
        let window = panel
            ? NSPanel(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: true)
            : NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let box = NSView(frame: frame)
        buttons.forEach(box.addSubview)
        window.contentView?.addSubview(box)
        return window
    }

    private func button(_ title: String, key: String = "") -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        button.keyEquivalent = key
        return button
    }

    private func notOurs(_: NSWindow) -> Bool { false }

    func testTheOnlyButtonIsTheOneToClick() {
        let ok = button("OK", key: "\r")
        XCTAssertIdentical(EscapeCloses.button(in: window(buttons: [ok]), isOwnPanel: notOurs), ok)
    }

    func testWindowThatAnswersEscItselfIsLeftAlone() {
        let later = button("Remind Me Later", key: "\u{1b}")
        XCTAssertNil(EscapeCloses.button(in: window(buttons: [later]), isOwnPanel: notOurs))
    }

    func testAChoiceIsLeftAlone() {
        let buttons = [button("Install"), button("Skip")]
        XCTAssertNil(EscapeCloses.button(in: window(buttons: buttons), isOwnPanel: notOurs))
    }

    func testHiddenAndDisabledButtonsDoNotCount() {
        let ok = button("OK")
        let help = button("Help")
        help.isHidden = true
        let off = button("Off")
        off.isEnabled = false
        XCTAssertIdentical(EscapeCloses.button(in: window(buttons: [ok, help, off]), isOwnPanel: notOurs), ok)
    }

    func testPocketsOwnPanelIsLeftAlone() {
        let panel = window(buttons: [button("Close")], panel: true)
        XCTAssertNil(EscapeCloses.button(in: panel, isOwnPanel: { $0 is NSPanel }))
    }

    func testNoWindowNoButton() {
        XCTAssertNil(EscapeCloses.button(in: nil, isOwnPanel: notOurs))
    }
}
