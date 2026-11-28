import XCTest

/// While an update window (update found, "up to date", an error, progress)
/// is up, the widget yields to it, and comes back once the session ends.
@MainActor
final class UpdateWindowYieldTests: XCTestCase {
    func testShowingAWindowMakesThePanelYieldUntilTheSessionFinishes() {
        let hold = PanelHold()
        let yield = UpdateWindowYield(hold: hold, activate: {})
        yield.windowWillShow()
        XCTAssertTrue(hold.isYielding)
        yield.sessionDidFinish()
        XCTAssertFalse(hold.isYielding)
    }

    func testRepeatedShowsInOneSessionNeedOneFinish() {
        let hold = PanelHold()
        let yield = UpdateWindowYield(hold: hold, activate: {})
        yield.windowWillShow()
        yield.windowWillShow()
        yield.windowWillShow()
        yield.sessionDidFinish()
        XCTAssertFalse(hold.isYielding, "\"checking\", then \"up to date\" is one session")
    }

    func testFinishWithoutAShowIsHarmless() {
        let hold = PanelHold()
        let picker = hold.beginYield()
        let yield = UpdateWindowYield(hold: hold, activate: {})
        yield.sessionDidFinish()
        XCTAssertTrue(hold.isYielding, "a background check that found nothing must not end someone else's yield")
        hold.end(picker)
        yield.sessionDidFinish()
        XCTAssertFalse(hold.isYielding)
    }

    func testShowingAWindowActivatesPocketSoTheAlertTakesEsc() {
        var activations = 0
        let yield = UpdateWindowYield(hold: PanelHold(), activate: { activations += 1 })
        yield.windowWillShow()
        XCTAssertEqual(activations, 1)
        yield.sessionDidFinish()
        XCTAssertEqual(activations, 1, "finishing does not activate")
    }

    func testTimeoutReleasesASessionThatNeverFinishes() async throws {
        let hold = PanelHold()
        let yield = UpdateWindowYield(hold: hold, timeout: .milliseconds(50), activate: {})
        yield.windowWillShow()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(hold.isYielding, "Pocket must never stay below other windows forever")
    }

    func testShowAfterTheTimeoutYieldsAgain() async throws {
        let hold = PanelHold()
        let yield = UpdateWindowYield(hold: hold, timeout: .milliseconds(50), activate: {})
        yield.windowWillShow()
        try await Task.sleep(for: .milliseconds(200))
        yield.windowWillShow()
        XCTAssertTrue(hold.isYielding, "the next update window still shows above the widget")
        yield.sessionDidFinish()
        XCTAssertFalse(hold.isYielding)
    }
}
