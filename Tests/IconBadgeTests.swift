import XCTest

/// A running timer shows its remaining time on the Timer icon and playing
/// music a live indicator on the Music icon. Anything else shows nothing.
final class IconBadgeTests: XCTestCase {
    // MARK: - Timer

    func testRunningTimerShowsRemainingTime() {
        let badge = IconBadge.badge(for: .timer, timerRemaining: 754, isPlaying: false)
        XCTAssertEqual(badge, .timer(remaining: 754))
    }

    func testTimerThatIsNotRunningShowsNothing() {
        XCTAssertNil(IconBadge.badge(for: .timer, timerRemaining: nil, isPlaying: false))
    }

    // MARK: - Music

    func testPlayingMusicShowsLiveIndicator() {
        let badge = IconBadge.badge(for: .media, timerRemaining: nil, isPlaying: true)
        XCTAssertEqual(badge, .musicPlaying)
    }

    func testPausedMusicShowsNothing() {
        XCTAssertNil(IconBadge.badge(for: .media, timerRemaining: nil, isPlaying: false))
    }

    // MARK: - Other modules

    func testOtherModulesNeverShowLiveBadges() {
        for tab in [ModuleTab.notes, .email, .calendar] {
            XCTAssertNil(IconBadge.badge(for: tab, timerRemaining: 60, isPlaying: true))
        }
    }
}
