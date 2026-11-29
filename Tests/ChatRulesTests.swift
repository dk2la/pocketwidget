import XCTest

/// Small rules of the Chats module: when a page may unload, and what a
/// notification says on the pill.
final class ChatRulesTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: Notification text

    func testPreviewIsOneShortLine() {
        XCTAssertEqual(ChatNotificationText.preview("  Ship it\nnow "), "Ship it now")
        let long = String(repeating: "a", count: 200)
        let preview = ChatNotificationText.preview(long)
        XCTAssertEqual(preview.count, ChatNotificationText.previewLength + 1)
        XCTAssertTrue(preview.hasSuffix("…"))
    }

    // MARK: Web client lifecycle

    private func lifecycle(
        onScreen: Bool = false, selected: Bool = false, shownMinutesAgo: Double?, background: Bool = false
    ) -> WebClientLifecycle {
        WebClientLifecycle(
            isOnScreen: onScreen,
            isSelected: selected,
            lastShown: shownMinutesAgo.map { date.addingTimeInterval(-$0 * 60) },
            backgroundNotifications: background
        )
    }

    func testOpenWebClientStaysLoaded() {
        XCTAssertTrue(lifecycle(onScreen: true, selected: true, shownMinutesAgo: 60).keepsLoaded(now: date))
    }

    func testClosedPanelKeepsThePageForTwoMinutes() {
        XCTAssertTrue(lifecycle(selected: true, shownMinutesAgo: 1.5).keepsLoaded(now: date))
        XCTAssertFalse(lifecycle(selected: true, shownMinutesAgo: 2.5).keepsLoaded(now: date))
    }

    func testAnotherAccountOnScreenUnloadsThePageAtOnce() {
        XCTAssertFalse(lifecycle(selected: false, shownMinutesAgo: 0).keepsLoaded(now: date))
    }

    func testBackgroundNotificationsKeepItLoaded() {
        XCTAssertTrue(lifecycle(shownMinutesAgo: 24 * 60, background: true).keepsLoaded(now: date))
    }

    func testNeverOpenedWebClientIsNotLoaded() {
        XCTAssertFalse(lifecycle(selected: true, shownMinutesAgo: nil).keepsLoaded(now: date))
    }
}
