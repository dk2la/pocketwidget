import XCTest

/// Before listening, voice control checks it can finish the job. One reason
/// at a time; all but a busy microphone are fixed in Settings.
final class VoiceReadinessTests: XCTestCase {
    private let ready = VoiceReadiness(
        hasKey: true, speechGranted: true, accessibilityGranted: true, dictationBusy: false
    )

    func testReadyWhenEverythingIsInPlace() {
        XCTAssertNil(ready.blocker)
    }

    func testEachMissingPieceBlocks() {
        var noKey = ready
        noKey.hasKey = false
        XCTAssertEqual(noKey.blocker, .noKey)
        var noSpeech = ready
        noSpeech.speechGranted = false
        XCTAssertEqual(noSpeech.blocker, .speechAccess)
        var noAX = ready
        noAX.accessibilityGranted = false
        XCTAssertEqual(noAX.blocker, .accessibility)
        var busy = ready
        busy.dictationBusy = true
        XCTAssertEqual(busy.blocker, .dictationBusy)
    }

    /// A dictation in progress is the most immediate: it says why right now,
    /// whatever else is missing.
    func testBusyDictationComesFirst() {
        let nothing = VoiceReadiness(hasKey: false, speechGranted: false, accessibilityGranted: false, dictationBusy: true)
        XCTAssertEqual(nothing.blocker, .dictationBusy)
    }

    func testKeyComesBeforeAccess() {
        let nothing = VoiceReadiness(hasKey: false, speechGranted: false, accessibilityGranted: false, dictationBusy: false)
        XCTAssertEqual(nothing.blocker, .noKey)
    }

    func testOnlyABusyMicrophoneIsNotASettingsFix() {
        XCTAssertFalse(VoiceBlocker.dictationBusy.opensSettings)
        XCTAssertTrue(VoiceBlocker.noKey.opensSettings)
        XCTAssertTrue(VoiceBlocker.speechAccess.opensSettings)
        XCTAssertTrue(VoiceBlocker.accessibility.opensSettings)
    }
}
