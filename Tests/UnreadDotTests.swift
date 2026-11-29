import XCTest

/// The red dot on a strip icon: Email and Chats show it while they hold
/// something unread, every other module never does.
final class UnreadDotTests: XCTestCase {
    func testEmailShowsTheDotForUnreadMail() {
        XCTAssertTrue(UnreadDot.shows(for: .email, emailUnread: 3, chatsUnread: 0))
        XCTAssertFalse(UnreadDot.shows(for: .email, emailUnread: 0, chatsUnread: 5))
    }

    func testChatsShowTheDotForUnreadMessages() {
        XCTAssertTrue(UnreadDot.shows(for: .chats, emailUnread: 0, chatsUnread: 1))
        XCTAssertFalse(UnreadDot.shows(for: .chats, emailUnread: 9, chatsUnread: 0))
    }

    func testOtherModulesNeverShowTheDot() {
        for tab in ModuleTab.allCases where tab != .email && tab != .chats {
            XCTAssertFalse(UnreadDot.shows(for: tab, emailUnread: 4, chatsUnread: 4), "\(tab)")
        }
    }
}
