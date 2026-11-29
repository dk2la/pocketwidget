import XCTest

/// Push-to-talk: one start per press, one end per hold, whichever of the
/// Carbon release or the key poll notices the key going up first.
final class PushToTalkHoldTests: XCTestCase {
    func testPressStartsAndReleaseEnds() {
        var hold = PushToTalkHold()
        XCTAssertTrue(hold.press())
        XCTAssertTrue(hold.isHeld)
        XCTAssertTrue(hold.release())
        XCTAssertFalse(hold.isHeld)
    }

    func testRepeatedPressWhileHeldDoesNotRestart() {
        var hold = PushToTalkHold()
        XCTAssertTrue(hold.press())
        XCTAssertFalse(hold.press())
    }

    func testReleaseWithoutPressIsIgnored() {
        var hold = PushToTalkHold()
        XCTAssertFalse(hold.release())
    }

    func testPollEndsOnceKeyGoesUpAfterBeingSeenDown() {
        var hold = PushToTalkHold()
        _ = hold.press()
        XCTAssertFalse(hold.poll(comboDown: true))
        XCTAssertTrue(hold.poll(comboDown: false))
        // The late Carbon release finds the hold already over.
        XCTAssertFalse(hold.release())
    }

    /// A poll that never sees the key down cannot read the keyboard (no
    /// access): it must not end the hold — the Carbon release will.
    func testPollThatNeverSawTheKeyDownNeverEnds() {
        var hold = PushToTalkHold()
        _ = hold.press()
        XCTAssertFalse(hold.poll(comboDown: false))
        XCTAssertFalse(hold.poll(comboDown: false))
        XCTAssertTrue(hold.isHeld)
        XCTAssertTrue(hold.release())
    }

    func testPollAfterReleaseIsIgnored() {
        var hold = PushToTalkHold()
        _ = hold.press()
        _ = hold.poll(comboDown: true)
        _ = hold.release()
        XCTAssertFalse(hold.poll(comboDown: false))
    }

    func testNextPressAfterAnEndedHoldStartsAgain() {
        var hold = PushToTalkHold()
        _ = hold.press()
        _ = hold.poll(comboDown: true)
        _ = hold.poll(comboDown: false)
        XCTAssertTrue(hold.press())
        // The new hold has not seen the key down yet.
        XCTAssertFalse(hold.poll(comboDown: false))
    }
}
