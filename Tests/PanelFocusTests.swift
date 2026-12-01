import XCTest

/// While a module window is open, every key goes to Pocket: the panel takes
/// key focus when the window opens, takes it back after Pocket's own menus,
/// popovers and dialogs, and leaves it alone once the user went to another
/// app. Closing the window hands focus back.
final class PanelFocusTests: XCTestCase {
    func testOpeningAModuleWindowTakesFocusAtOnce() {
        var focus = PanelFocus()
        XCTAssertEqual(focus.moduleOpened(), .takeKey, "keys typed before any click must not reach the app behind")
    }

    func testClosingTheModuleWindowGivesFocusBack() {
        var focus = PanelFocus()
        _ = focus.moduleOpened()
        XCTAssertEqual(focus.moduleClosed(), .giveUpKey)
    }

    func testFocusComesBackWhenOwnPopoverCloses() {
        var focus = PanelFocus()
        _ = focus.moduleOpened()
        focus.panelBecameKey()
        // A popover of Pocket's is key: leave it be.
        XCTAssertEqual(focus.keyReleased(panelIsKey: false, ownWindowIsKey: true), .none)
        // It closed and nothing holds key now.
        XCTAssertEqual(focus.keyReleased(panelIsKey: false, ownWindowIsKey: false), .takeKey)
    }

    func testNoFocusGrabAfterTheUserWentToAnotherApp() {
        var focus = PanelFocus()
        _ = focus.moduleOpened()
        focus.panelBecameKey()
        focus.userWentElsewhere()
        XCTAssertEqual(focus.keyReleased(panelIsKey: false, ownWindowIsKey: false), .none)
    }

    func testClickingBackIntoThePanelResumesKeepingFocus() {
        var focus = PanelFocus()
        _ = focus.moduleOpened()
        focus.userWentElsewhere()
        focus.panelBecameKey()
        XCTAssertEqual(focus.keyReleased(panelIsKey: false, ownWindowIsKey: false), .takeKey)
    }

    func testReopeningForgetsAnEarlierLeave() {
        var focus = PanelFocus()
        _ = focus.moduleOpened()
        focus.userWentElsewhere()
        _ = focus.moduleClosed()
        XCTAssertEqual(focus.moduleOpened(), .takeKey)
        XCTAssertEqual(focus.keyReleased(panelIsKey: false, ownWindowIsKey: false), .takeKey)
    }

    func testNothingToReclaimWhileClosedOrAlreadyKey() {
        var focus = PanelFocus()
        XCTAssertEqual(focus.keyReleased(panelIsKey: false, ownWindowIsKey: false), .none, "the strip alone never takes focus")
        _ = focus.moduleOpened()
        XCTAssertEqual(focus.keyReleased(panelIsKey: true, ownWindowIsKey: false), .none)
    }

    func testClosingWhenAlreadyClosedDoesNothing() {
        var focus = PanelFocus()
        XCTAssertEqual(focus.moduleClosed(), .none)
    }

    /// Fully transparent pixels let clicks through to the app behind; the
    /// backing under the visible shape must be invisible yet non-zero in an
    /// 8-bit alpha channel.
    func testHitBackingIsInvisibleButCatchesClicks() {
        let alpha = PanelHitArea.backingOpacity
        XCTAssertGreaterThanOrEqual((alpha * 255).rounded(), 1)
        XCTAssertLessThanOrEqual(alpha, 0.02)
    }
}
