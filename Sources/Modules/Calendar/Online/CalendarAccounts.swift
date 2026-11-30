import Foundation
import Observation
import OSLog

/// The connected online calendar accounts — what the picker, Settings and
/// onboarding show and act on. Signs in through the browser, checks the new
/// access by loading the calendar list once, and only then saves the
/// account (record in app defaults, refresh key in the Keychain) and hands
/// its source to the calendar service. Restores saved accounts at launch,
/// removes them with their keys, and refreshes them on a timer while the
/// widget is visible.
///
/// Several accounts are allowed, two at one provider included. Signing in
/// with an address already connected at that provider is taken as signing
/// in again to that account: its key is replaced, no second account
/// appears.
///
/// Demo mode shows no accounts and offers no sign-in; the real ones are
/// left exactly as they are.
@MainActor
@Observable
final class CalendarAccounts {
    /// The sign-in under way or the last one that failed.
    private(set) var signInState: CalendarSignInState = .idle
    private var stored: [CalendarAccount] = []

    @ObservationIgnored private let service: CalendarService
    @ObservationIgnored private let signIn: any CalendarAccountSignIn
    @ObservationIgnored private let keys: SignInAccessKeys
    @ObservationIgnored private let clients: OnlineCalendarClients
    @ObservationIgnored private let store: CalendarAccountStore
    @ObservationIgnored private let provider: (SignInProviderKind) -> MailSignInProvider
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private var sources: [String: OnlineCalendarSource] = [:]
    /// Tags the attempt that may still change `signInState`; a cancelled or
    /// superseded one finds another tag and leaves the state alone.
    @ObservationIgnored private var attemptTag: UUID?
    @ObservationIgnored private var timer: CalendarRefreshTimer?
    @ObservationIgnored private var calendarModuleVisible = false
    @ObservationIgnored private let log = Logger(subsystem: "com.dk2la.pocket", category: "calendar")

    nonisolated static let refreshInterval: Duration = .seconds(5 * 60)

    /// Restores the saved accounts as sources of `service`; nothing is
    /// fetched until the service loads.
    ///
    /// - Parameters:
    ///   - keys: access keys under the calendar Keychain service
    ///     (`CalendarSignInKeychain.accessKeys`).
    ///   - provider: the calendar sign-in of a provider; tests give it an
    ///     identifier.
    ///   - calendar: the zone all-day events are local days in.
    ///   - sleep: how the refresh timer waits.
    init(
        service: CalendarService,
        signIn: any CalendarAccountSignIn,
        keys: SignInAccessKeys,
        clients: OnlineCalendarClients,
        defaults: UserDefaults,
        provider: @escaping (SignInProviderKind) -> MailSignInProvider = { $0.provider(for: .calendar) },
        calendar: Calendar = .current,
        sleep: @escaping CalendarRefreshTimer.Sleep = { try await Task.sleep(for: $0) }
    ) {
        self.service = service
        self.signIn = signIn
        self.keys = keys
        self.clients = clients
        self.store = CalendarAccountStore(defaults: defaults)
        self.provider = provider
        self.calendar = calendar
        stored = store.load()
        timer = CalendarRefreshTimer(interval: Self.refreshInterval, sleep: sleep) { [weak self] in
            await self?.refreshOnline()
        }
        let restored = stored.compactMap(makeSource(for:))
        if !restored.isEmpty {
            service.addSources(restored)
        }
        log.info("calendar accounts restored=\(restored.count, privacy: .public)")
    }

    // MARK: - What the screens show

    /// Connected accounts in the order they were added; none in demo mode.
    var accounts: [CalendarAccount] { service.isDemo ? [] : stored }

    /// Providers with a "Sign in with …" button: this build has their
    /// identifier and Pocket has a calendar client for them. None in demo
    /// mode.
    var availableProviders: [SignInProviderKind] {
        guard !service.isDemo else { return [] }
        return SignInProviderKind.allCases.filter { provider($0).isSignInCapable && clients.supports($0) }
    }

    func account(id: String) -> CalendarAccount? {
        accounts.first { $0.id == id }
    }

    /// Ready, needs sign-in again, or unreachable; nil for an unknown id.
    func status(of accountID: String) -> CalendarSourceStatus? {
        sources[accountID]?.status
    }

    /// "Open in Google Calendar" for an online event, "Open in Calendar"
    /// for a system one — the label of `CalendarService.openInCalendarApp`.
    func openInTitle(for event: CalendarEvent) -> String {
        guard let account = account(id: event.sourceID) else { return L10n.t(.calOpenInCalendar) }
        return L10n.f(.calAccOpenIn, account.provider.calendarSiteName)
    }

    // MARK: - Sign-in

    /// Connects a new account at `kind` (or signs in again to the account
    /// with the address the provider reports). Returns when it is connected,
    /// failed or cancelled; `signInState` tells which.
    func signIn(with kind: SignInProviderKind) async {
        guard !service.isDemo else { return }
        await run(CalendarSignInAttempt(kind: kind, accountID: nil))
    }

    /// Signs in again to an account whose access ended. The provider's page
    /// is pre-filled with the account's address, and another address is
    /// refused without storing anything.
    func signInAgain(_ accountID: String) async {
        guard !service.isDemo, let account = stored.first(where: { $0.id == accountID }) else { return }
        await run(CalendarSignInAttempt(kind: account.provider, accountID: accountID))
    }

    /// Repeats the attempt that failed.
    func retrySignIn() async {
        guard case .failed(let attempt, _) = signInState else { return }
        await run(attempt)
    }

    /// Stops waiting for the browser; nothing is saved.
    func cancelSignIn() {
        guard signInState.isWaiting else { return }
        attemptTag = nil
        signInState = .idle
        signIn.cancel()
        log.info("calendar sign-in cancelled")
    }

    /// Hides the failure message.
    func dismissFailure() {
        if case .failed = signInState { signInState = .idle }
    }

    private func run(_ attempt: CalendarSignInAttempt) async {
        let tag = UUID()
        attemptTag = tag
        signInState = .waiting(attempt)
        let failure = await connect(attempt, tag: tag)
        guard attemptTag == tag else { return }
        attemptTag = nil
        signInState = failure.map { .failed(attempt, $0) } ?? .idle
    }

    /// nil when connected — or cancelled, when there is nothing to say.
    private func connect(_ attempt: CalendarSignInAttempt, tag: UUID) async -> CalendarSignInFailure? {
        let name = attempt.kind.name
        let target = attempt.accountID.flatMap { id in stored.first { $0.id == id } }
        let result: MailSignInResult
        do {
            result = try await signIn.signIn(provider: provider(attempt.kind), loginHint: target?.address)
        } catch {
            log.info("\(name, privacy: .public) calendar sign-in ended: \(error.localizedDescription, privacy: .public)")
            return CalendarSignInFailure(signIn: error)
        }
        guard attemptTag == tag else { return nil }
        if let target, !target.isSame(provider: attempt.kind, address: result.email) {
            log.info("\(name, privacy: .public) calendar sign-in again: another account, refused")
            return .wrongAccount(expected: target.address)
        }
        // Only an account whose calendars load is saved.
        guard let check = clients.make(attempt.kind, result.email, .fresh(result.accessToken.value)) else { return .refused }
        do {
            _ = try await check.calendars()
        } catch {
            log.info("\(name, privacy: .public) calendar sign-in: calendar list did not load")
            return (error as? OnlineCalendarError) == .unreachable ? .unreachable : .calendarsNotLoaded
        }
        guard attemptTag == tag else { return nil }
        let existing = target ?? stored.first { $0.isSame(provider: attempt.kind, address: result.email) }
        let account = existing ?? CalendarAccount(id: UUID().uuidString, provider: attempt.kind, address: result.email)
        do {
            try keys.store(result, for: account.id)
        } catch {
            log.error("\(name, privacy: .public) calendar sign-in: Keychain write failed")
            return .notSaved
        }
        save(account, isNew: existing == nil)
        log.info("""
        \(name, privacy: .public) calendar account connected \
        again=\(existing != nil, privacy: .public) accounts=\(self.stored.count, privacy: .public)
        """)
        return nil
    }

    private func save(_ account: CalendarAccount, isNew: Bool) {
        if isNew {
            stored.append(account)
            store.save(stored)
        }
        if let source = sources[account.id] {
            source.signedInAgain()
        } else if let source = makeSource(for: account) {
            service.addSource(source, showingItsCalendars: true)
        }
    }

    private func makeSource(for account: CalendarAccount) -> OnlineCalendarSource? {
        let key = CalendarAccessKey.saved(accountID: account.id, provider: provider(account.provider), keys: keys)
        guard let client = clients.make(account.provider, account.address, key) else { return nil }
        let source = OnlineCalendarSource(account: account, client: client, calendar: calendar)
        sources[account.id] = source
        return source
    }

    // MARK: - Remove

    /// Forgets the account: its Keychain entry, its record, and its
    /// calendars, events and visibility entries in the service.
    func remove(_ accountID: String) {
        guard !service.isDemo, let index = stored.firstIndex(where: { $0.id == accountID }) else { return }
        if signInState.attempt?.accountID == accountID {
            if signInState.isWaiting { cancelSignIn() } else { signInState = .idle }
        }
        let account = stored.remove(at: index)
        store.save(stored)
        keys.forget(accountID)
        sources[accountID] = nil
        service.removeSource(id: accountID)
        log.info("\(account.provider.name, privacy: .public) calendar account removed accounts=\(self.stored.count, privacy: .public)")
    }

    // MARK: - Refresh

    /// The widget is on screen (or no longer): online accounts are fetched
    /// again every few minutes meanwhile.
    func setWidgetVisible(_ visible: Bool) {
        if visible { timer?.start() } else { timer?.stop() }
    }

    /// Whether the Calendar module is on screen. Coming on screen fetches
    /// online accounts at once, so what changed elsewhere shows now.
    func setCalendarModuleVisible(_ visible: Bool) {
        defer { calendarModuleVisible = visible }
        guard visible, !calendarModuleVisible, !service.isDemo, !sources.isEmpty else { return }
        service.reload()
    }

    private func refreshOnline() async {
        guard !service.isDemo, !sources.isEmpty else { return }
        await service.refresh()
    }
}
