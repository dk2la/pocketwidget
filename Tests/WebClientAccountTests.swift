import XCTest

/// An account is a browser session: its data store, its title in the
/// account dropdown, Mattermost's server.
final class WebClientAccountTests: XCTestCase {
    private func account(id: String, title: String = "WhatsApp", config: [String: String] = [:]) -> ChatAccount {
        ChatAccount(id: id, messenger: .whatsapp, title: title, config: config)
    }

    // MARK: Data store

    func testUUIDAccountIDIsItsDataStoreID() {
        let id = UUID()
        XCTAssertEqual(WebClientAccounts.dataStoreID(for: account(id: id.uuidString)), id)
    }

    func testConfiguredDataStoreWinsOverTheAccountID() {
        let stored = UUID()
        let result = WebClientAccounts.dataStoreID(
            for: account(id: UUID().uuidString, config: [WebClientAccounts.dataStoreKey: stored.uuidString])
        )
        XCTAssertEqual(result, stored)
    }

    func testBrokenConfigFallsBackToTheAccountID() {
        let id = UUID()
        let result = WebClientAccounts.dataStoreID(
            for: account(id: id.uuidString, config: [WebClientAccounts.dataStoreKey: "not-a-uuid"])
        )
        XCTAssertEqual(result, id)
    }

    func testOtherAccountIDsDeriveAStableUniqueID() {
        let first = WebClientAccounts.dataStoreID(for: account(id: "acme"))
        XCTAssertEqual(first, WebClientAccounts.dataStoreID(for: account(id: "acme")))
        XCTAssertNotEqual(first, WebClientAccounts.dataStoreID(for: account(id: "acme2")))
        XCTAssertNotEqual(first, WebClientAccounts.dataStoreID(for: account(id: "")))
    }

    func testDerivedIDIsAValidVersion5Style() {
        let text = WebClientAccounts.dataStoreID(for: account(id: "acme")).uuidString
        let parts = text.split(separator: "-").map(String.init)
        XCTAssertEqual(parts.map(\.count), [8, 4, 4, 4, 12])
        XCTAssertEqual(parts[2].first, "5")
        XCTAssertTrue(["8", "9", "A", "B"].contains(String(parts[3].first!)))
    }

    // MARK: New account

    func testFirstAccountIsPlainWhatsApp() {
        XCTAssertEqual(WebClientAccounts.title("WhatsApp", existing: []), "WhatsApp")
    }

    func testFurtherAccountsAreNumbered() {
        let one = [account(id: "a")]
        XCTAssertEqual(WebClientAccounts.title("WhatsApp", existing: one), "WhatsApp 2")
        let two = one + [account(id: "b", title: "WhatsApp 2")]
        XCTAssertEqual(WebClientAccounts.title("WhatsApp", existing: two), "WhatsApp 3")
    }

    func testNumberingFillsTheFirstGap() {
        let existing = [account(id: "a"), account(id: "c", title: "WhatsApp 3")]
        XCTAssertEqual(WebClientAccounts.title("WhatsApp", existing: existing), "WhatsApp 2")
        XCTAssertEqual(WebClientAccounts.title("WhatsApp", existing: [account(id: "c", title: "WhatsApp 2")]), "WhatsApp")
    }

    func testNewAccountCarriesItsDataStoreID() {
        let created = WebClientAccounts.newAccount(.whatsapp, existing: [])
        XCTAssertEqual(created.messenger, .whatsapp)
        XCTAssertEqual(created.title, "WhatsApp")
        XCTAssertNil(created.subtitle)
        XCTAssertFalse(created.backgroundNotifications)
        XCTAssertEqual(created.config[WebClientAccounts.dataStoreKey], created.id)
        XCTAssertEqual(WebClientAccounts.dataStoreID(for: created).uuidString, created.id)
    }

    func testTwoNewAccountsNeverShareASession() {
        let first = WebClientAccounts.newAccount(.whatsapp, existing: [])
        let second = WebClientAccounts.newAccount(.whatsapp, existing: [first])
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertNotEqual(WebClientAccounts.dataStoreID(for: first), WebClientAccounts.dataStoreID(for: second))
        XCTAssertEqual(second.title, "WhatsApp 2")
    }

    func testEveryMessengerGetsItsOwnTitle() {
        let telegram = WebClientAccounts.newAccount(.telegram, existing: [])
        XCTAssertEqual(telegram.messenger, .telegram)
        XCTAssertEqual(telegram.title, "Telegram")
        XCTAssertEqual(WebClientAccounts.newAccount(.slack, existing: [telegram]).title, "Slack")
    }

    func testSameIDOfAnotherMessengerDerivesAnotherStore() {
        let whatsapp = ChatAccount(id: "acme", messenger: .whatsapp, title: "x")
        let slack = ChatAccount(id: "acme", messenger: .slack, title: "x")
        XCTAssertNotEqual(WebClientAccounts.dataStoreID(for: whatsapp), WebClientAccounts.dataStoreID(for: slack))
    }

    // MARK: Mattermost

    func testMattermostAccountIsTitledAfterItsServerAndRemembersIt() throws {
        let server = try XCTUnwrap(MattermostServer(input: "Chat.Example.com/"))
        let first = WebClientAccounts.newMattermostAccount(server: server, existing: [])
        XCTAssertEqual(first.messenger, .mattermost)
        XCTAssertEqual(first.title, "chat.example.com")
        XCTAssertEqual(WebClientAccounts.server(of: first), server)
        XCTAssertEqual(first.config[WebClientAccounts.dataStoreKey], first.id)
        let second = WebClientAccounts.newMattermostAccount(server: server, existing: [first])
        XCTAssertEqual(second.title, "chat.example.com 2")
    }

    func testServerAddressIsCleanedUp() {
        XCTAssertEqual(MattermostServer(input: "chat.example.com")?.baseURL.absoluteString, "https://chat.example.com")
        XCTAssertEqual(MattermostServer(input: " https://chat.example.com/ ")?.baseURL.absoluteString, "https://chat.example.com")
        XCTAssertEqual(MattermostServer(input: "https://example.com/mm/api/v4/users")?.baseURL.absoluteString, "https://example.com/mm")
        XCTAssertEqual(MattermostServer(input: "http://localhost:8065")?.baseURL.absoluteString, "http://localhost:8065")
    }

    func testNonsenseIsNotAServer() {
        XCTAssertNil(MattermostServer(input: ""))
        XCTAssertNil(MattermostServer(input: "two words"))
        XCTAssertNil(MattermostServer(input: "ftp://chat.example.com"))
    }
}
