import XCTest

/// Connecting, restoring and removing online calendar accounts, over a
/// scripted browser sign-in, an in-memory Keychain and fake provider APIs.
@MainActor
final class CalendarAccountsTests: XCTestCase {
    private final class InMemorySecretStore: SecretStore {
        var items: [String: String] = [:]
        func setPassword(_ value: String, account: String) throws { items[account] = value }
        func password(account: String) throws -> String? { items[account] }
        func deletePassword(account: String) throws { items[account] = nil }
    }

    /// Plays the browser and the provider's sign-in page.
    private final class FakeSignIn: CalendarAccountSignIn {
        /// Answers of the next sign-ins, in order.
        var answers: [Result<MailSignInResult, MailSignInError>] = []
        /// Holds the next sign-in until `cancel()` or `finish()`.
        var holds = false
        private(set) var providers: [MailSignInProvider] = []
        private(set) var hints: [String?] = []
        private(set) var cancels = 0
        private var waiting: CheckedContinuation<MailSignInResult, Error>?

        var isWaiting: Bool { waiting != nil }

        func signIn(provider: MailSignInProvider, loginHint: String?) async throws -> MailSignInResult {
            providers.append(provider)
            hints.append(loginHint)
            if holds {
                return try await withCheckedThrowingContinuation { waiting = $0 }
            }
            return try answers.removeFirst().get()
        }

        func finish() {
            waiting?.resume(with: answers.removeFirst().mapError { $0 as Error })
            waiting = nil
        }

        func cancel() {
            cancels += 1
            waiting?.resume(throwing: MailSignInError.cancelled)
            waiting = nil
        }
    }

    private var defaults: UserDefaults!
    private var keychain: InMemorySecretStore!
    private var signIn: FakeSignIn!
    private var clients: [SignInProviderKind: FakeOnlineCalendarClient] = [:]
    /// Access keys the clients were made with, by provider, in order.
    private var clientKeys: [(SignInProviderKind, CalendarAccessKey)] = []
    private var system: FakeCalendarSource!
    private var service: CalendarService!

    private let now = Date(timeIntervalSince1970: 1_773_144_000)

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "CalendarAccountsTests-\(UUID().uuidString)")
        keychain = InMemorySecretStore()
        signIn = FakeSignIn()
        clients = [
            .google: FakeOnlineCalendarClient(calendars: [.fake("primary", title: "Anna", primary: true)]),
            .microsoft: FakeOnlineCalendarClient(calendars: [.fake("AAMk", title: "Calendar", primary: true)]),
        ]
        clientKeys = []
        system = FakeCalendarSource(id: CalendarSourceID.eventKit, status: .needsPermission)
        service = makeService()
    }

    private func makeService() -> CalendarService {
        CalendarService(sources: [system], permission: system, defaults: defaults, now: { [now] in now })
    }

    /// - Parameter directSignIn: the build flag; on here, so the tests
    ///   exercise sign-in as it works once the flag ships on.
    private func makeAccounts(
        directSignIn: Bool = true,
        sleep: @escaping CalendarRefreshTimer.Sleep = { _ in try await Task.sleep(for: .seconds(3600)) }
    ) -> CalendarAccounts {
        let keys = SignInAccessKeys(
            refreshKeys: SecretVault(store: keychain),
            now: { [now] in now },
            renew: { _, _ in throw MailSignInError.accessRevoked }
        )
        return CalendarAccounts(
            service: service,
            signIn: signIn,
            keys: keys,
            clients: OnlineCalendarClients { [unowned self] kind, _, key in
                guard let client = clients[kind] else { return nil }
                clientKeys.append((kind, key))
                return client
            },
            defaults: defaults,
            provider: { $0.provider(for: .calendar).withClientID("test-\($0.rawValue)") },
            directSignIn: directSignIn,
            sleep: sleep
        )
    }

    private func result(_ email: String, key: String = "access-1", refresh: String = "refresh-1") -> MailSignInResult {
        MailSignInResult(
            email: email,
            refreshToken: refresh,
            accessToken: MailAccessToken(value: key, expiresAt: now + 3600)
        )
    }

    private func calendarIDs() -> Set<String> { Set(service.calendars.map(\.id)) }

    // MARK: Sign-in

    func testOnlyProvidersWithAnIdentifierAndAClientAreOffered() {
        let accounts = makeAccounts()
        // Yandex has an identifier here but no calendar client yet (#240).
        XCTAssertEqual(accounts.availableProviders, [.google, .microsoft])
    }

    func testSigningInSavesTheAccountItsKeyAndItsCalendars() async throws {
        signIn.answers = [.success(result("anna@gmail.com"))]
        let accounts = makeAccounts()

        await accounts.signIn(with: .google)
        await service.settle()

        let account = try XCTUnwrap(accounts.accounts.first)
        XCTAssertEqual(account.provider, .google)
        XCTAssertEqual(account.address, "anna@gmail.com")
        XCTAssertEqual(accounts.signInState, .idle)
        XCTAssertEqual(signIn.providers.first?.purpose, .calendar)
        XCTAssertEqual(keychain.items, [account.id: "refresh-1"])
        XCTAssertEqual(calendarIDs(), [CalendarSourceID.qualified("primary", in: account.id)])
        XCTAssertEqual(service.access, .granted)
        XCTAssertEqual(accounts.status(of: account.id), .ready)
        XCTAssertEqual(CalendarAccountStore(defaults: defaults).load(), [account])
    }

    func testTheCalendarListIsCheckedWithTheNewKeyBeforeAnythingIsSaved() async throws {
        signIn.answers = [.success(result("anna@gmail.com", key: "fresh"))]
        clients[.google]?.failure = .rejected("Calendar API is off")
        let accounts = makeAccounts()

        await accounts.signIn(with: .google)

        XCTAssertEqual(clients[.google]?.requests(.calendars).count, 1)
        let checkedWith = try await XCTUnwrap(clientKeys.first).1.current()
        XCTAssertEqual(checkedWith, "fresh")
        XCTAssertEqual(accounts.signInState, .failed(.init(kind: .google, accountID: nil), .calendarsNotLoaded))
        XCTAssertTrue(accounts.accounts.isEmpty)
        XCTAssertTrue(keychain.items.isEmpty)
        XCTAssertNil(defaults.data(forKey: CalendarAccountStore.defaultsKey))
        XCTAssertEqual(service.sources.count, 1)
    }

    func testTwoAccountsSideBySide() async {
        signIn.answers = [.success(result("anna@gmail.com")), .success(result("anna@work.com", refresh: "refresh-2"))]
        let accounts = makeAccounts()

        await accounts.signIn(with: .google)
        await accounts.signIn(with: .microsoft)
        await service.settle()

        XCTAssertEqual(accounts.accounts.map(\.address), ["anna@gmail.com", "anna@work.com"])
        XCTAssertEqual(Set(keychain.items.values), ["refresh-1", "refresh-2"])
        XCTAssertEqual(Set(service.calendars.map(\.sourceTitle)), ["anna@gmail.com", "anna@work.com"])
    }

    func testTheSameAccountConnectedAgainIsNotDuplicated() async {
        signIn.answers = [
            .success(result("anna@gmail.com")),
            .success(result("Anna@Gmail.com", refresh: "refresh-2")),
        ]
        let accounts = makeAccounts()

        await accounts.signIn(with: .google)
        await accounts.signIn(with: .google)

        XCTAssertEqual(accounts.accounts.count, 1)
        XCTAssertEqual(Array(keychain.items.values), ["refresh-2"])
    }

    func testWaitingForTheBrowserCanBeCancelled() async {
        signIn.holds = true
        let accounts = makeAccounts()

        let attempt = Task { await accounts.signIn(with: .google) }
        while !signIn.isWaiting { await Task.yield() }
        XCTAssertEqual(accounts.signInState, .waiting(.init(kind: .google, accountID: nil)))

        accounts.cancelSignIn()
        await attempt.value

        XCTAssertEqual(accounts.signInState, .idle)
        XCTAssertEqual(signIn.cancels, 1)
        XCTAssertTrue(accounts.accounts.isEmpty)
    }

    func testSignInFailuresGetTheirReasonAndCanBeRetried() async {
        let cases: [(MailSignInError, CalendarSignInFailure)] = [
            (.denied, .denied),
            (.timedOut, .timedOut),
            (.unreachable, .unreachable),
            (.browserUnavailable, .browserUnavailable),
            (.portUnavailable, .portUnavailable),
            (.provider("invalid_client"), .refused),
        ]
        let accounts = makeAccounts()
        for (error, failure) in cases {
            signIn.answers = [.failure(error)]
            await accounts.signIn(with: .google)
            XCTAssertEqual(accounts.signInState, .failed(.init(kind: .google, accountID: nil), failure), "\(error)")
            XCTAssertFalse(failure.message.isEmpty)
        }

        signIn.answers = [.success(result("anna@gmail.com"))]
        await accounts.retrySignIn()

        XCTAssertEqual(accounts.signInState, .idle)
        XCTAssertEqual(accounts.accounts.count, 1)
    }

    func testAnUnreachableCalendarListIsReportedAsUnreachable() async {
        signIn.answers = [.success(result("anna@gmail.com"))]
        clients[.google]?.failure = .unreachable
        let accounts = makeAccounts()

        await accounts.signIn(with: .google)

        XCTAssertEqual(accounts.signInState, .failed(.init(kind: .google, accountID: nil), .unreachable))
        XCTAssertTrue(accounts.accounts.isEmpty)
    }

    // MARK: Sign in again

    private func signedOutAccount() async throws -> (CalendarAccounts, CalendarAccount) {
        signIn.answers = [.success(result("anna@gmail.com"))]
        let accounts = makeAccounts()
        await accounts.signIn(with: .google)
        await service.settle()
        let account = try XCTUnwrap(accounts.accounts.first)
        clients[.google]?.failure = .accessRevoked
        await service.refresh()
        await service.settle()
        XCTAssertEqual(accounts.status(of: account.id), .needsSignInAgain)
        clients[.google]?.failure = nil
        return (accounts, account)
    }

    func testSigningInAgainWithAnotherAddressIsRefused() async throws {
        let (accounts, account) = try await signedOutAccount()
        signIn.answers = [.success(result("bob@gmail.com", refresh: "refresh-bob"))]

        await accounts.signInAgain(account.id)

        XCTAssertEqual(signIn.hints.last, "anna@gmail.com")
        XCTAssertEqual(
            accounts.signInState,
            .failed(.init(kind: .google, accountID: account.id), .wrongAccount(expected: "anna@gmail.com"))
        )
        XCTAssertEqual(keychain.items, [account.id: "refresh-1"])
        XCTAssertEqual(accounts.accounts, [account])
        XCTAssertEqual(accounts.status(of: account.id), .needsSignInAgain)
    }

    func testSigningInAgainWithTheSameAddressRestoresTheAccount() async throws {
        let (accounts, account) = try await signedOutAccount()
        signIn.answers = [.success(result("anna@gmail.com", refresh: "refresh-2"))]

        await accounts.signInAgain(account.id)
        await service.settle()

        XCTAssertEqual(accounts.signInState, .idle)
        XCTAssertEqual(keychain.items, [account.id: "refresh-2"])
        XCTAssertEqual(accounts.accounts, [account])
        XCTAssertEqual(accounts.status(of: account.id), .ready)
    }

    // MARK: Remove and restore

    func testRemovingDropsTheRecordKeyCalendarsAndVisibility() async throws {
        signIn.answers = [.success(result("anna@gmail.com"))]
        let accounts = makeAccounts()
        await accounts.signIn(with: .google)
        await service.settle()
        let account = try XCTUnwrap(accounts.accounts.first)
        clients[.google]?.remoteCalendars.append(.fake("team"))
        // Hide one calendar so the choice holds the account's ids.
        service.toggleCalendar(CalendarSourceID.qualified("primary", in: account.id))
        await service.settle()

        accounts.remove(account.id)
        await service.settle()

        XCTAssertTrue(accounts.accounts.isEmpty)
        XCTAssertTrue(keychain.items.isEmpty)
        XCTAssertTrue(service.calendars.isEmpty)
        XCTAssertFalse(service.enabledCalendarIDs.contains { $0.hasPrefix(account.id) })
        XCTAssertEqual(CalendarAccountStore(defaults: defaults).load(), [])
        XCTAssertNil(accounts.status(of: account.id))
    }

    func testSavedAccountsComeBackAtLaunch() async throws {
        let saved = CalendarAccount(id: "acc1", provider: .microsoft, address: "anna@work.com")
        CalendarAccountStore(defaults: defaults).save([saved])
        keychain.items["acc1"] = "refresh-1"

        let accounts = makeAccounts()
        await service.settle()

        XCTAssertEqual(accounts.accounts, [saved])
        XCTAssertEqual(service.sources.map(\.id), [CalendarSourceID.eventKit, "acc1"])
        XCTAssertEqual(calendarIDs(), [CalendarSourceID.qualified("AAMk", in: "acc1")])
    }

    // MARK: Direct sign-in switched off

    func testWithDirectSignInOffSavedAccountsAreNotRestored() async {
        let saved = CalendarAccount(id: "acc1", provider: .microsoft, address: "anna@work.com")
        CalendarAccountStore(defaults: defaults).save([saved])
        keychain.items["acc1"] = "refresh-1"

        let accounts = makeAccounts(directSignIn: false)
        await service.settle()

        XCTAssertEqual(service.sources.map(\.id), [CalendarSourceID.eventKit])
        XCTAssertTrue(service.calendars.isEmpty)
        XCTAssertTrue(accounts.accounts.isEmpty)
        // The record and its key stay for when the flag comes back on.
        XCTAssertEqual(CalendarAccountStore(defaults: defaults).load(), [saved])
        XCTAssertEqual(keychain.items, ["acc1": "refresh-1"])
    }

    func testWithDirectSignInOffNoSignInIsOfferedEvenWithIdentifiers() async {
        // Mail and Calendar share client identifiers: one being set must
        // not bring the calendar sign-in back.
        let accounts = makeAccounts(directSignIn: false)

        XCTAssertTrue(accounts.availableProviders.isEmpty)
        await accounts.signIn(with: .google)
        XCTAssertTrue(signIn.providers.isEmpty)
        XCTAssertEqual(accounts.signInState, .idle)
    }

    // MARK: Demo mode

    func testDemoModeNeitherShowsNorTouchesRealAccounts() async throws {
        signIn.answers = [.success(result("anna@gmail.com"))]
        let accounts = makeAccounts()
        await accounts.signIn(with: .google)
        let account = try XCTUnwrap(accounts.accounts.first)
        service.enterDemo(calendars: [.fake("demo.work", source: CalendarSourceID.demo)], events: [])

        XCTAssertTrue(accounts.accounts.isEmpty)
        XCTAssertTrue(accounts.availableProviders.isEmpty)
        accounts.remove(account.id)
        await accounts.signIn(with: .microsoft)

        service.exitDemo()
        XCTAssertEqual(accounts.accounts, [account])
        XCTAssertEqual(keychain.items.count, 1)
        XCTAssertEqual(signIn.providers.count, 1)
    }

    // MARK: Texts

    func testEveryTextIsTranslatedIntoEveryLanguage() {
        for key in CalAccKey.allCases {
            XCTAssertEqual(key.row.count, AppLanguage.allCases.count, "\(key)")
            XCTAssertFalse(key.row.contains(""), "\(key)")
            let placeholders = key.row.map { $0.components(separatedBy: "%@").count }
            XCTAssertEqual(Set(placeholders).count, 1, "\(key) placeholders differ")
        }
        for key in AddCalKey.allCases {
            XCTAssertEqual(key.row.count, AppLanguage.allCases.count, "\(key)")
            XCTAssertFalse(key.row.contains(""), "\(key)")
            let placeholders = key.row.map { $0.components(separatedBy: "%@").count }
            XCTAssertEqual(Set(placeholders).count, 1, "\(key) placeholders differ")
        }
        for key in CalSrcKey.allCases {
            XCTAssertEqual(key.row.count, AppLanguage.allCases.count, "\(key)")
            XCTAssertFalse(key.row.contains(""), "\(key)")
            XCTAssertFalse(key.row.contains { $0.contains("%@") }, "\(key)")
        }
        for key in WeekGridKey.allCases {
            XCTAssertEqual(key.row.count, AppLanguage.allCases.count, "\(key)")
            XCTAssertFalse(key.row.contains(""), "\(key)")
            XCTAssertFalse(key.row.contains { $0.contains("%@") }, "\(key)")
        }
    }

    func testEverySettingsTextIsTranslatedIntoEveryLanguage() {
        for key in CalSetKey.allCases {
            XCTAssertEqual(key.row.count, AppLanguage.allCases.count, "\(key)")
            XCTAssertFalse(key.row.contains(""), "\(key)")
            XCTAssertFalse(key.row.contains { $0.contains("%@") }, "\(key)")
        }
    }

    func testOpenInNamesTheProvidersSiteForOnlineEvents() async throws {
        signIn.answers = [.success(result("anna@gmail.com"))]
        let accounts = makeAccounts()
        await accounts.signIn(with: .google)
        let account = try XCTUnwrap(accounts.accounts.first)
        let online = CalendarEvent.fake(title: "Standup", start: now, end: now + 3600, calendar: "c", source: account.id)
        let system = CalendarEvent.fake(title: "Dentist", start: now, end: now + 3600, calendar: "home", source: CalendarSourceID.eventKit)

        XCTAssertEqual(accounts.openInTitle(for: online), "Open in Google Calendar")
        XCTAssertEqual(accounts.openInTitle(for: system), L10n.t(.calOpenInCalendar))
    }

    // MARK: Refresh

    func testOpeningTheModuleRefreshesOnlineAccounts() async throws {
        signIn.answers = [.success(result("anna@gmail.com"))]
        let accounts = makeAccounts()
        await accounts.signIn(with: .google)
        await service.settle()
        clients[.google]?.resetRequests()

        accounts.setCalendarModuleVisible(true)
        await service.settle()
        XCTAssertEqual(clients[.google]?.requests(.events).count, 1)

        // Staying on screen is not opening it again.
        accounts.setCalendarModuleVisible(true)
        await service.settle()
        XCTAssertEqual(clients[.google]?.requests(.events).count, 1)
    }

    func testWhileTheWidgetIsVisibleOnlineAccountsAreRefreshedOnATimer() async throws {
        signIn.answers = [.success(result("anna@gmail.com"))]
        let waits = LockedCounter()
        let accounts = makeAccounts { interval in
            XCTAssertEqual(interval, CalendarAccounts.refreshInterval)
            waits.increment()
            try await Task.sleep(for: .milliseconds(5))
        }
        await accounts.signIn(with: .google)
        await service.settle()
        let google = try XCTUnwrap(clients[.google])
        google.resetRequests()

        accounts.setWidgetVisible(true)
        while google.requests(.events).count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        accounts.setWidgetVisible(false)
        try await Task.sleep(for: .milliseconds(30))
        let afterStop = google.requests(.events).count
        try await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(google.requests(.events).count, afterStop)
        XCTAssertGreaterThanOrEqual(waits.value, 2)
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
