import XCTest

/// The page title is the unread signal: WhatsApp Web prefixes it with the
/// count, "(3) WhatsApp".
final class WebClientTitleTests: XCTestCase {
    func testPlainTitleMeansNothingUnread() {
        XCTAssertEqual(WebClientTitle.unreadCount(in: "WhatsApp"), 0)
    }

    func testLeadingCountIsRead() {
        XCTAssertEqual(WebClientTitle.unreadCount(in: "(3) WhatsApp"), 3)
        XCTAssertEqual(WebClientTitle.unreadCount(in: "(120) WhatsApp"), 120)
    }

    func testMissingOrEmptyTitleIsZero() {
        XCTAssertEqual(WebClientTitle.unreadCount(in: nil), 0)
        XCTAssertEqual(WebClientTitle.unreadCount(in: ""), 0)
        XCTAssertEqual(WebClientTitle.unreadCount(in: "   "), 0)
    }

    func testSurroundingWhitespaceIsIgnored() {
        XCTAssertEqual(WebClientTitle.unreadCount(in: "  (7) WhatsApp "), 7)
        XCTAssertEqual(WebClientTitle.unreadCount(in: "(7)WhatsApp"), 7)
    }

    func testCappedCountKeepsItsNumber() {
        XCTAssertEqual(WebClientTitle.unreadCount(in: "(99+) WhatsApp"), 99)
    }

    func testThousandsSeparatorsAreDropped() {
        XCTAssertEqual(WebClientTitle.unreadCount(in: "(1,234) WhatsApp"), 1234)
    }

    func testCountAnywhereButTheStartIsNotUnread() {
        XCTAssertEqual(WebClientTitle.unreadCount(in: "WhatsApp (3)"), 0)
        XCTAssertEqual(WebClientTitle.unreadCount(in: "Chat (3) WhatsApp"), 0)
    }

    func testNonNumericBracketsAreNotACount() {
        XCTAssertEqual(WebClientTitle.unreadCount(in: "(abc) WhatsApp"), 0)
        XCTAssertEqual(WebClientTitle.unreadCount(in: "() WhatsApp"), 0)
        XCTAssertEqual(WebClientTitle.unreadCount(in: "(-4) WhatsApp"), 0)
    }

    func testAbsurdlyLargeCountDoesNotCrash() {
        XCTAssertEqual(WebClientTitle.unreadCount(in: "(99999999999999999999999) WhatsApp"), 0)
    }

    // MARK: Per messenger

    func testMattermostCountsMentionsAndIgnoresTheUnreadStar() {
        XCTAssertEqual(WebClientTitle.unreadCount(in: "(3) * Town Square - Acme Mattermost", messenger: .mattermost), 3)
        XCTAssertEqual(WebClientTitle.unreadCount(in: "* Town Square - Acme Mattermost", messenger: .mattermost), 0)
    }

    func testSlackCountsNewItems() {
        XCTAssertEqual(WebClientTitle.unreadCount(in: "general (Channel) - Acme - 3 new items - Slack", messenger: .slack), 3)
        XCTAssertEqual(WebClientTitle.unreadCount(in: "Anna (DM) - Acme - 1 new item - Slack", messenger: .slack), 1)
        XCTAssertEqual(WebClientTitle.unreadCount(in: "general (Channel) - Acme - Slack", messenger: .slack), 0)
        XCTAssertEqual(WebClientTitle.unreadCount(in: "(3) Slack", messenger: .slack), 0)
    }

    func testWhatsAppUsesTheLeadingCount() {
        XCTAssertEqual(WebClientTitle.unreadCount(in: "(4) WhatsApp", messenger: .whatsapp), 4)
    }

    func testTelegramTitleIsNoCount() {
        XCTAssertNil(WebClientTitle.unreadCount(in: "3 notifications", messenger: .telegram))
        XCTAssertNil(WebClientTitle.unreadCount(in: "Telegram", messenger: .telegram))
    }
}
