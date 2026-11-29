import XCTest

/// The Chats module's behaviour on scripted pages: adding and removing
/// accounts, the header pickers, which page stays loaded, notifications
/// and the unread badge.
@MainActor
final class ChatsServiceTests: XCTestCase {
    private var defaults: UserDefaults!
    private var connections: [String: FakeChatConnection] = [:]
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "ChatsServiceTests-\(UUID().uuidString)")
        connections = [:]
    }

    private func makeService(clock: (() -> Date)? = nil) -> ChatsService {
        ChatsService(defaults: defaults, now: clock ?? { [now] in now }) { [unowned self] account in
            if let existing = self.connections[account.id] { return existing }
            let connection = FakeChatConnection(account: account)
            self.connections[account.id] = connection
            return connection
        }
    }

    private func account(_ id: String, _ messenger: Messenger = .whatsapp, title: String? = nil) -> ChatAccount {
        ChatAccount(id: id, messenger: messenger, title: title ?? messenger.title)
    }

    private func added(_ accounts: ChatAccount..., to service: ChatsService) async {
        for account in accounts { service.add(account) }
        await service.settle()
    }

    // MARK: Adding accounts

    func testEmptyModuleShowsTheMessengerPicker() {
        let service = makeService()
        XCTAssertEqual(service.screen, .picker)
        XCTAssertFalse(service.canGoBack)
        XCTAssertNil(service.minimumPanelWidth)
    }

    func testPickingAMessengerAddsItsAccountAndOpensItsPage() async {
        let service = makeService()
        service.select(messenger: .telegram)
        await service.settle()
        XCTAssertEqual(service.accounts.map(\.messenger), [.telegram])
        XCTAssertEqual(service.accounts.first?.title, "Telegram")
        XCTAssertEqual(service.screen, .web)
        XCTAssertEqual(service.minimumPanelWidth, 700)
        let id = service.accounts[0].id
        XCTAssertEqual(connections[id]?.connectCount, 1)
        XCTAssertEqual(service.connectionState(of: id), .online)
    }

    func testMattermostAsksForItsServerFirst() {
        let service = makeService()
        service.select(messenger: .mattermost)
        XCTAssertEqual(service.screen, .signIn(.mattermost))
        XCTAssertTrue(service.accounts.isEmpty)
        service.back()
        XCTAssertEqual(service.screen, .picker)
    }

    func testAbortedAddReturnsToThePageItStartedFrom() async {
        let service = makeService()
        await added(account("wa"), to: service)
        service.beginAddAccount()
        XCTAssertEqual(service.screen, .picker)
        XCTAssertTrue(service.canGoBack)
        service.select(messenger: .mattermost)
        XCTAssertEqual(service.screen, .signIn(.mattermost))
        service.back()
        XCTAssertEqual(service.screen, .web)
        XCTAssertEqual(service.selectedAccountID, "wa")
    }

    func testAddingAnotherAccountOfAMessengerNumbersIt() async {
        let service = makeService()
        service.select(messenger: .slack)
        service.beginAddAccount(.slack)
        await service.settle()
        XCTAssertEqual(service.accounts.map(\.title), ["Slack", "Slack 2"])
        XCTAssertEqual(service.selectedAccount?.title, "Slack 2")
    }

    func testAccountsSurviveARelaunchWithoutLoadingTheirPages() async {
        let first = makeService()
        await added(account("tg", .telegram), account("wa"), to: first)
        first.select(accountID: "tg")
        connections = [:]

        let relaunched = makeService()
        XCTAssertEqual(relaunched.accounts.map(\.id), ["tg", "wa"])
        XCTAssertEqual(relaunched.selectedAccountID, "tg")
        XCTAssertEqual(relaunched.screen, .web)
        await relaunched.start()
        XCTAssertTrue(connections.isEmpty, "nothing loads until it comes on screen")
        relaunched.isPanelVisible = true
        await relaunched.settle()
        XCTAssertEqual(connections["tg"]?.connectCount, 1)
        XCTAssertNil(connections["wa"])
    }

    func testStartLoadsPagesKeptForBackgroundNotifications() async {
        var kept = account("wa")
        kept.backgroundNotifications = true
        defaults.set(try? JSONEncoder().encode([account("tg", .telegram), kept]), forKey: "chats.accounts")
        let service = makeService()
        await service.start()
        XCTAssertEqual(connections["wa"]?.connectCount, 1)
        XCTAssertNil(connections["tg"])
    }

    func testHeaderPickersListMessengersAndTheSelectedOnesAccounts() async {
        let service = makeService()
        await added(account("s1", .slack, title: "Acme"), account("s2", .slack, title: "Beta"), account("tg", .telegram), to: service)
        XCTAssertEqual(service.signedInMessengers, [.telegram, .slack])
        XCTAssertEqual(service.accountsOfSelectedMessenger.map(\.id), ["tg"])
        service.select(messenger: .slack)
        XCTAssertEqual(service.selectedAccountID, "s1")
        XCTAssertEqual(service.accountsOfSelectedMessenger.map(\.title), ["Acme", "Beta"])
    }

    // MARK: Removing accounts

    func testRemovingAnAccountErasesItsSessionAndShowsTheNext() async {
        let service = makeService()
        await added(account("tg", .telegram), account("wa"), to: service)
        service.isPanelVisible = true
        await service.removeAccount(id: "wa")
        await service.settle()
        XCTAssertEqual(connections["wa"]?.signedOut, true)
        XCTAssertEqual(service.accounts.map(\.id), ["tg"])
        XCTAssertEqual(service.selectedAccountID, "tg")
        XCTAssertEqual(service.screen, .web)
        XCTAssertTrue(service.isLoaded("tg"))
    }

    func testRemovingTheLastAccountShowsThePicker() async {
        let service = makeService()
        await added(account("wa"), to: service)
        await service.removeAccount(id: "wa")
        XCTAssertEqual(service.screen, .picker)
        XCTAssertNil(service.selectedAccount)
    }

    func testRemovingAnAccountNeverOpenedErasesItsSession() async {
        defaults.set(try? JSONEncoder().encode([account("wa")]), forKey: "chats.accounts")
        let service = makeService()
        XCTAssertNil(connections["wa"])
        await service.removeAccount(id: "wa")
        XCTAssertEqual(connections["wa"]?.signedOut, true)
        XCTAssertTrue(service.accounts.isEmpty)
    }

    // MARK: Memory

    func testClosedPanelUnloadsThePageAfterTwoMinutesUnlessKeptInBackground() async {
        var clock = now
        let service = makeService { clock }
        await added(account("wa"), to: service)
        service.isPanelVisible = true
        service.isPanelVisible = false
        clock = now.addingTimeInterval(90)
        service.reviewWebClients()
        XCTAssertFalse(connections["wa"]!.disconnected)
        clock = now.addingTimeInterval(3 * 60)
        service.reviewWebClients()
        XCTAssertTrue(connections["wa"]!.disconnected)
        XCTAssertFalse(service.isLoaded("wa"))

        service.setBackgroundNotifications(true, accountID: "wa")
        await service.settle()
        XCTAssertEqual(connections["wa"]?.connectCount, 2)
    }

    func testSwitchingAccountsUnloadsTheHiddenPageAtOnce() async {
        let service = makeService()
        await added(account("tg", .telegram), account("sl", .slack), to: service)
        service.isPanelVisible = true
        XCTAssertTrue(service.isLoaded("sl"))
        service.select(accountID: "tg")
        await service.settle()
        XCTAssertFalse(service.isLoaded("sl"))
        XCTAssertTrue(service.isLoaded("tg"))
        XCTAssertEqual(connections["sl"]?.disconnectCount, 1)
    }

    func testAPageReplacedBeforeItLoadedIsNeverCreated() async {
        let service = makeService()
        service.add(account("tg", .telegram))
        service.add(account("sl", .slack))
        await service.settle()
        XCTAssertNil(connections["tg"])
        XCTAssertEqual(connections["sl"]?.connectCount, 1)
    }

    func testAddingAnAccountUnloadsThePageItReplaces() async {
        let service = makeService()
        service.isPanelVisible = true
        await added(account("tg", .telegram), to: service)
        await added(account("sl", .slack), to: service)
        XCTAssertTrue(connections["tg"]!.disconnected)
        XCTAssertTrue(service.isLoaded("sl"))
    }

    func testTurningBackgroundOffUnloadsAHiddenPage() async {
        let service = makeService()
        await added(account("tg", .telegram), account("wa"), to: service)
        service.setBackgroundNotifications(true, accountID: "tg")
        await service.settle()
        service.select(accountID: "wa")
        XCTAssertTrue(service.isLoaded("tg"))
        service.setBackgroundNotifications(false, accountID: "tg")
        XCTAssertFalse(service.isLoaded("tg"))
    }

    func testIncomingNotificationDoesNotKeepAClosedPageAlive() async {
        var clock = now
        let service = makeService { clock }
        await added(account("wa"), to: service)
        service.isPanelVisible = true
        service.isPanelVisible = false
        clock = now.addingTimeInterval(110)
        connections["wa"]!.push(.webNotification(title: "Anna", body: "hi"))
        clock = now.addingTimeInterval(3 * 60)
        service.reviewWebClients()
        XCTAssertTrue(connections["wa"]!.disconnected)
    }

    // MARK: Notifications and unread

    func testNotificationOfAHiddenPageReachesThePill() async {
        let service = makeService()
        var received: [ChatNotification] = []
        service.onNotify = { received.append($0) }
        await added(account("tg", .telegram), to: service)
        connections["tg"]!.push(.webNotification(title: "Anna", body: "Lunch?\nAt one"))
        connections["tg"]!.push(.webNotification(title: "", body: "New message"))
        XCTAssertEqual(received, [
            ChatNotification(target: ChatTarget(accountID: "tg"), messenger: .telegram, senderName: "Anna", preview: "Lunch? At one"),
            ChatNotification(target: ChatTarget(accountID: "tg"), messenger: .telegram, senderName: "Telegram", preview: "New message"),
        ])
    }

    func testNotificationOfThePageOnScreenStaysSilent() async {
        let service = makeService()
        var received: [ChatNotification] = []
        service.onNotify = { received.append($0) }
        await added(account("tg", .telegram), to: service)
        service.isPanelVisible = true
        connections["tg"]!.push(.webNotification(title: "Anna", body: "hi"))
        XCTAssertTrue(received.isEmpty)
    }

    func testOpeningANotificationSwitchesToItsAccount() async {
        let service = makeService()
        await added(account("tg", .telegram), account("wa"), to: service)
        service.open(ChatTarget(accountID: "tg"))
        XCTAssertEqual(service.selectedAccountID, "tg")
        XCTAssertEqual(service.screen, .web)
    }

    func testUnreadTotalSumsEveryPage() async {
        let service = makeService()
        await added(account("tg", .telegram), to: service)
        connections["tg"]!.push(.unreadTotalChanged(3))
        await added(account("wa"), to: service)
        connections["wa"]!.push(.unreadTotalChanged(2))
        XCTAssertEqual(service.totalUnread, 5)
        await service.removeAccount(id: "tg")
        XCTAssertEqual(service.totalUnread, 2)
    }
}
