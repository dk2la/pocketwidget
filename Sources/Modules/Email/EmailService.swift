import AppKit
import Foundation
import Observation
import OSLog

/// "Email" module service: single IMAP account on two long-lived sessions.
/// New mail arrives by IMAP IDLE when the server offers it; the 90s poll
/// is the fallback (and the only refresh source while not idling). Errors
/// keep the last good message list on screen.
///
/// The inbox is split into Gmail-like sections (`Mailbox`). Each section
/// keeps its own list; a message carries the IMAP folder it was listed
/// from, and everything that touches a message on the server — body,
/// flags, move — selects that folder first, because a UID only means
/// something inside one folder. The unread badge, IDLE and search stay
/// INBOX affairs whatever section is showing.
@MainActor
@Observable
final class EmailService {
    private(set) var config: EmailAccountConfig?
    /// The account is saved but its password is not in the Keychain (another
    /// build saved it, or the item was removed). Mail cannot work until it
    /// is entered again.
    private(set) var isPasswordMissing = false
    /// Nothing to show until the user adds mail: no account, or one whose
    /// password is gone. Never in demo mode: its scripted account has no
    /// password to miss, whatever state the real one was parked in.
    var needsSetup: Bool { !isDemo && (config == nil || isPasswordMissing) }
    /// A signed-in account whose access is gone: the provider refused to
    /// renew it (revoked, expired, password changed) or its key left the
    /// Keychain. Unlike a missing password this keeps the inbox on screen
    /// with the letters already loaded; "Sign in again" restores it. A
    /// network error never leads here. Never in demo mode.
    var needsSignInAgain: Bool { !isDemo && config != nil && isSignedOut }
    private var isSignedOut = false
    /// "Add mail" in the module. Lives here so a half-done setup survives
    /// the panel closing while the user fetches an app password.
    let setup: MailSetupFlow
    private(set) var connection: MailConnectionState = .offline
    private(set) var unreadCount = 0
    /// The section on screen; remembered across launches.
    private(set) var selectedMailbox: Mailbox
    /// Sections the server can serve, in display order. Primary and Starred
    /// always; the rest once the first refresh has listed the folders.
    var availableMailboxes: [Mailbox] {
        let folders = specialFolders ?? IMAPClient.SpecialFolders()
        return Mailbox.allCases.filter { Self.folder(for: $0, in: folders) != nil }
    }
    /// One list per section, headers only. Written when a list really
    /// changed: every write redraws the inbox.
    private var messagesByMailbox: [Mailbox: [EmailMessage]] = [:]
    /// The fetched bodies of the listed messages.
    @ObservationIgnored private var bodies: [MessageKey: PackedBody] = [:]
    /// When each section's list was last fetched; missing = never.
    @ObservationIgnored private var refreshedAt: [Mailbox: Date] = [:]
    /// The selected section's list.
    var messages: [EmailMessage] { messagesByMailbox[selectedMailbox] ?? [] }

    /// Every cached header across the sections, newest first, each message
    /// once — what the assistant searches without touching the server.
    var cachedMessages: [EmailMessage] {
        var seen = Set<MessageKey>()
        return messagesByMailbox.values.joined()
            .filter { seen.insert($0.key).inserted }
            .sorted { $0.date > $1.date }
    }

    /// Folder roles as the server reported them; nil until the first
    /// refresh asked.
    private var specialFolders: IMAPClient.SpecialFolders?
    private(set) var openMessage: EmailMessage?
    private(set) var isLoadingBody = false

    /// Compose state — a Gmail-like To/Subject/Body form used for both
    /// replies (prefilled, threaded) and new mail. It lives here, not in
    /// the view, so collapsing the panel mid-sentence keeps the draft.
    private(set) var isComposeOpen = false
    var composeTo = ""
    /// Comma-separated, like the To field.
    var composeCc = ""
    var composeSubject = ""
    var draft = ""
    /// How the form was seeded; nil for new mail.
    private(set) var composeMode: ReplyMode?
    /// What a reply or forward draft was seeded from; nil for new mail.
    private struct ReplySource {
        /// Re-opening this message keeps the draft, opening another one
        /// clears it.
        let key: MessageKey
        var inReplyTo: String?
        var references: [String] = []
        /// The forwarded block currently at the end of the draft, if any.
        var quote: String?
    }
    @ObservationIgnored private var replySource: ReplySource?
    private(set) var isSending = false
    private(set) var didSend = false
    private(set) var sendError: String?

    /// Server-side search. State lives here so the panel header (which owns
    /// the search toggle) and the module view share it.
    private(set) var isSearchOpen = false
    var searchQuery = ""
    private(set) var searchResults: [EmailMessage]?
    private(set) var isSearching = false

    /// Demo mode: scripted lists, no server. Every action that would touch
    /// IMAP/SMTP does its optimistic local part and stops there.
    private var isDemo: Bool { restoreAccount != nil }
    /// Brings the real account back; set while the demo runs.
    private var restoreAccount: (() -> Void)?

    @ObservationIgnored private let log = Logger(subsystem: "com.dk2la.pocket", category: "email")
    @ObservationIgnored private let defaults = UserDefaults.app
    @ObservationIgnored private let keychain: MailKeychain
    /// Sign-in at the provider, for setup and for renewing access.
    @ObservationIgnored private let signIn = MailSignIn()
    /// Valid access keys of the signed-in account, renewed on demand.
    @ObservationIgnored private let accessKeys: MailAccessKeys
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var prefetchTask: Task<Void, Never>?
    /// Two long-lived IMAP connections: one for the 90s poll, one for what
    /// the user just clicked. Reconnecting per action made opening a message
    /// take seconds; sharing a single connection would queue the click
    /// behind a poll that is streaming 30 message headers.
    private enum SessionRole { case poll, user }
    @ObservationIgnored private var sessions: [SessionRole: MailSession] = [:]
    /// The IDLE loop on the poll session; nil while polling.
    @ObservationIgnored private var idleTask: Task<Void, Never>?
    /// Bumped whenever the loop is (re)started so a finished loop only
    /// clears its own handle, never a successor's.
    @ObservationIgnored private var idleGeneration = 0
    /// The server has said it does not offer IDLE; the poll does it all.
    @ObservationIgnored private var isIdleUnsupported = false
    /// The lists as last written to the header cache.
    @ObservationIgnored private var savedLists: [Mailbox: [EmailMessage]] = [:]
    /// An idle event landed while a refresh was in flight — run one more.
    @ObservationIgnored private var refreshAgain = false
    private static let messageLimit = 30
    /// A section's list older than this is fetched again on switching to it.
    private static let staleAfter: TimeInterval = 120
    private static let pollInterval: Duration = .seconds(90)
    private static let idleRetryDelay: Duration = .seconds(5)
    /// Commands come in bursts (a refresh, then its body prefetches); a
    /// short pause before re-entering IDLE keeps that burst on one IDLE/DONE
    /// cycle instead of one per command.
    private static let idleReenterDelay: Duration = .seconds(1)

    init() {
        let signIn = signIn
        let keychain = MailKeychain()
        self.keychain = keychain
        accessKeys = MailAccessKeys(keychain: keychain) { provider, refreshToken in
            try await signIn.refresh(provider: provider, refreshToken: refreshToken)
        }
        let port = MailSetupSignIn(
            isAvailable: { $0.signInProvider?.isSignInCapable ?? false },
            start: { provider, hint in
                guard let signInProvider = provider.signInProvider else { throw MailSignInError.notSignInCapable }
                return try await signIn.signIn(
                    provider: signInProvider,
                    loginHint: hint,
                    returnMessage: L10n.t(.mailSignInReturnPage)
                )
            },
            cancel: { Task { await signIn.cancel() } }
        )
        setup = MailSetupFlow(pasteboard: SystemMailSetupPasteboard(), signIn: port) { config, credential in
            await EmailService.testConnection(config, credential: credential)
        }
        config = defaults.data(forKey: EmailAccountConfig.defaultsKey)
            .flatMap { try? JSONDecoder().decode(EmailAccountConfig.self, from: $0) }
        selectedMailbox = defaults.string(forKey: Mailbox.defaultsKey).flatMap(Mailbox.init) ?? .primary
        if config != nil {
            loadCachedLists()
        }
        setup.onConnected = { [weak self] config, password in
            self?.save(config, auth: .password) { try $0.keychain.setPassword(password, for: config.email) } ?? false
        }
        setup.onSignedIn = { [weak self] config, result in
            // The refresh key goes to the Keychain, the first access key
            // stays in memory.
            self?.save(config, auth: .signIn) { try $0.accessKeys.store(result, for: config.email) } ?? false
        }
        startPolling()
        log.info("configured=\(self.config != nil, privacy: .public)")
    }

    // MARK: - Account

    /// Makes `newConfig` the account. False when its secret could not be
    /// stored; nothing changes then.
    private func save(
        _ newConfig: EmailAccountConfig, auth: EmailAuthKind, storeSecret: (EmailService) throws -> Void
    ) -> Bool {
        guard !isDemo else { return false }
        do {
            try storeSecret(self)
        } catch {
            log.error("keychain write failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
        var newConfig = newConfig
        newConfig.auth = auth
        // Signing in again to the same mailbox: the letters on screen stay.
        let keepsLetters = newConfig.keepsLetters(replacing: config)
        // However the account was added, setup in the module is over.
        setup.cancel()
        dropSessions()
        isIdleUnsupported = false
        config = newConfig
        isPasswordMissing = false
        isSignedOut = false
        if let data = try? JSONEncoder().encode(newConfig) {
            defaults.set(data, forKey: EmailAccountConfig.defaultsKey)
        }
        if !keepsLetters {
            resetLists()
        }
        log.info("account saved host=\(newConfig.imapHost, privacy: .public) auth=\(newConfig.auth.rawValue, privacy: .public)")
        startPolling()
        refresh()
        return true
    }

    /// "Add mail" in the module. An account that only lost its password
    /// comes back filled in, so the password is all there is to enter.
    func beginSetup() {
        setup.begin(from: config)
    }

    /// "Sign in again": straight to the provider's page for the connected
    /// address. The setup flow runs it, so the wait, Cancel and the reasons
    /// are the same as in setup; the inbox stays on screen meanwhile.
    func signInAgain() {
        guard needsSignInAgain, let config else { return }
        Task { await setup.signInAgain(as: config) }
    }

    /// This build can sign in at the connected account's provider. Without
    /// it "Sign in again" is a line saying so, not a button.
    var canSignInAgain: Bool {
        guard let config else { return false }
        return setup.offersSignIn(EmailProvider(rawValue: config.presetID) ?? .custom)
    }

    func removeAccount() {
        guard !isDemo else { return }
        if let config {
            // Password and sign-in key alike.
            accessKeys.forget(config.email)
        }
        setup.cancel()
        dropSessions()
        config = nil
        isPasswordMissing = false
        isSignedOut = false
        defaults.removeObject(forKey: EmailAccountConfig.defaultsKey)
        resetLists()
        openMessage = nil
        connection = .offline
        pollTask?.cancel()
        log.info("account removed")
    }

    /// Forgets everything fetched for the previous account, folder roles
    /// included — another server names its folders differently.
    private func resetLists() {
        messagesByMailbox = [:]
        savedLists = [:]
        bodies = [:]
        try? FileManager.default.removeItem(at: Self.cacheURL)
        refreshedAt = [:]
        specialFolders = nil
        unreadCount = 0
    }

    /// Standalone connectivity probe for the setup form.
    nonisolated static func testConnection(
        _ config: EmailAccountConfig,
        credential: MailCredential
    ) async -> Result<Void, Error> {
        let client = IMAPClient(host: config.imapHost, port: config.imapPort)
        var result = Result<Void, Error>.success(())
        do {
            try await client.connect()
            try await client.login(user: config.email, credential: credential)
            _ = try await client.selectInbox()
        } catch {
            result = .failure(error)
        }
        await client.logout()
        return result
    }

    // MARK: - Refresh

    private func startPolling() {
        pollTask?.cancel()
        guard config != nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                // While IDLE is running the server pushes changes; the
                // timer only fills in when it is not.
                if self?.idleTask == nil {
                    self?.refresh()
                }
                try? await Task.sleep(for: Self.pollInterval, tolerance: Self.pollInterval / 10)
            }
        }
    }

    // MARK: - IDLE

    /// Starts the IDLE loop on the poll session unless it is already running
    /// or the server is known not to offer IDLE. Each `MailSession.idle`
    /// returns when a command (refresh, markRead, prefetch) took the
    /// connection; the loop simply re-enters, queued behind that command.
    private func startIdling() {
        guard idleTask == nil, !isIdleUnsupported, let session = session(.poll) else { return }
        idleGeneration += 1
        let generation = idleGeneration
        // Built here, not inside the loop task: a weak `self` captured
        // through another closure is a var and cannot cross into the
        // @Sendable event callback.
        let onEvent: @Sendable (IMAPClient.IdleEvent) -> Void = { [weak self] event in
            Task { @MainActor in
                self?.handleIdleEvent(event)
            }
        }
        idleTask = Task { [weak self] in
            defer {
                if let self, self.idleGeneration == generation {
                    self.idleTask = nil
                }
            }
            while !Task.isCancelled {
                do {
                    try await session.idle(onEvent: onEvent)
                    guard !Task.isCancelled else { return }
                    // A body prefetch is a burst of commands on this very
                    // session; re-entering IDLE between them would DONE/IDLE
                    // once per message. Let the burst finish first.
                    while let prefetch = self?.prefetchTask, !Task.isCancelled {
                        await prefetch.value
                    }
                    try? await Task.sleep(for: Self.idleReenterDelay)
                } catch MailSessionError.idleUnsupported {
                    self?.isIdleUnsupported = true
                    self?.log.info("idle unsupported, polling every \(Self.pollInterval.milliseconds / 1000, privacy: .public)s")
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.log.error("idle failed: \(error.localizedDescription, privacy: .public)")
                    try? await Task.sleep(for: Self.idleRetryDelay)
                    guard !Task.isCancelled else { return }
                    // refresh's run reconnects; the loop re-enters after it.
                    self?.refresh()
                }
            }
        }
    }

    private func handleIdleEvent(_ event: IMAPClient.IdleEvent) {
        log.info("idle event \(event.description, privacy: .public)")
        // INBOX changed: its sections are due a fetch on the next visit
        // even if the refresh below only covers the one on screen.
        refreshedAt[.primary] = nil
        refreshedAt[.starred] = nil
        refreshSoon()
    }

    /// Refreshes now, or once more after the refresh already in flight.
    private func refreshSoon() {
        if refreshTask != nil {
            refreshAgain = true
        } else {
            refresh()
        }
    }

    /// The account's secret is in the Keychain: its password, or for a
    /// signed-in account its refresh key.
    private var hasSecret: Bool {
        guard let config else { return false }
        switch config.auth {
        case .password: return keychain.password(for: config.email) != nil
        case .signIn: return keychain.signInKey(for: config.email) != nil
        }
    }

    /// What a fresh connection logs in with: the password, or a valid
    /// access key (renewed first when it is about to run out). With the key
    /// the server just refused as `rejected`, a renewed one.
    private func currentCredential(rejected: MailCredential? = nil) async throws -> MailCredential {
        guard let config else { throw MailError.authFailed("No account") }
        switch config.auth {
        case .password:
            guard let password = keychain.password(for: config.email) else {
                throw MailError.authFailed("No password in Keychain")
            }
            return .password(password)
        case .signIn:
            guard let provider = EmailProvider(rawValue: config.presetID)?.signInProvider else {
                throw MailSignInError.accessRevoked
            }
            let token: MailAccessToken
            if case .accessToken(let refused)? = rejected {
                token = try await accessKeys.renewedAccessToken(for: config.email, provider: provider, rejected: refused)
            } else {
                token = try await accessKeys.accessToken(for: config.email, provider: provider)
            }
            return .accessToken(token.value)
        }
    }

    /// Whether `error` says access is gone for good; if so the account is
    /// now signed out. Everything else (the network above all) is the usual
    /// connection failure and is tried again.
    @discardableResult
    private func noteSignedOut(by error: Error) -> Bool {
        guard case MailSignInError.accessRevoked = error, config?.auth == .signIn else { return false }
        enterSignedOut()
        return true
    }

    /// The account's secret is not in the Keychain: a signed-in account is
    /// signed out, a password account needs its password again.
    private func noteSecretMissing() {
        if config?.auth == .signIn {
            enterSignedOut()
        } else {
            isPasswordMissing = true
            connection = .failed("No password in Keychain")
        }
    }

    private func enterSignedOut() {
        if !isSignedOut {
            log.info("signed out: access refused by the provider")
        }
        isSignedOut = true
        dropSessions()
        connection = .failed(L10n.t(.mailSignedOut))
    }

    /// `.poll` is the background connection; `.user` is for taps: opening a
    /// message, searching, archiving.
    private func session(_ role: SessionRole) -> MailSession? {
        if let open = sessions[role] { return open }
        guard !isDemo, !isSignedOut, let config, hasSecret else { return nil }
        let session = MailSession(
            host: config.imapHost,
            port: config.imapPort,
            user: config.email,
            credentialSource: { [weak self] rejected in
                guard let self else { throw MailError.connectionClosed }
                return try await self.currentCredential(rejected: rejected)
            }
        )
        sessions[role] = session
        return session
    }

    private func dropSessions() {
        prefetchTask?.cancel()
        prefetchTask = nil
        idleTask?.cancel()
        idleTask = nil
        idleGeneration += 1
        let open = sessions.values
        sessions = [:]
        Task {
            for session in open {
                await session.close()
            }
        }
    }

    func refresh() {
        guard !isDemo, refreshTask == nil, config != nil else { return }
        // Asking again would only be refused again: wait for "Sign in again".
        guard !isSignedOut else { return }
        guard hasSecret else {
            noteSecretMissing()
            return
        }
        isPasswordMissing = false
        guard let session = session(.poll) else { return }
        if messages.isEmpty { connection = .connecting }
        let limit = Self.messageLimit
        let mailbox = selectedMailbox
        let knownFolders = specialFolders
        refreshTask = Task { [weak self] in
            defer {
                self?.refreshTask = nil
                if self?.refreshAgain == true {
                    self?.refreshAgain = false
                    self?.refresh()
                }
            }
            do {
                let result = try await session.run { client in
                    let isGmail = await client.isGmail
                    // Folder roles are asked once per account; every
                    // connection to the same server answers the same.
                    var folders: IMAPClient.SpecialFolders
                    if let knownFolders {
                        folders = knownFolders
                    } else {
                        folders = try await client.listSpecialUse()
                        // A Gmail label with no equivalent elsewhere.
                        if !isGmail { folders.important = nil }
                    }
                    // INBOX first, whatever section is showing: the unread
                    // badge is about the inbox. SELECT again: EXISTS moves
                    // as mail arrives on a connection kept open across polls.
                    let exists = try await client.selectInbox()
                    let unread = try await client.searchUnseenCount()
                    let fetched = try await Self.fetchList(
                        mailbox, on: client, folders: folders, isGmail: isGmail, inboxExists: exists, limit: limit
                    )
                    return (folders: folders, inboxExists: exists, unread: unread, messages: fetched)
                }
                guard let self, !Task.isCancelled else { return }
                self.specialFolders = result.folders
                // A remembered section this account cannot serve.
                if !self.availableMailboxes.contains(self.selectedMailbox) {
                    self.select(.primary)
                }
                self.unreadCount = result.unread
                self.store(list: result.messages, for: mailbox)
                self.refreshedAt[mailbox] = Date()
                self.connection = .online
                // swiftlint:disable:next line_length
                self.log.info("refreshed \(mailbox.rawValue, privacy: .public) exists=\(result.inboxExists, privacy: .public) unread=\(result.unread, privacy: .public) n=\(result.messages.count, privacy: .public)")
                self.prefetchBodies()
                self.startIdling()
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.log.error("refresh failed: \(error.localizedDescription, privacy: .public)")
                guard !self.noteSignedOut(by: error) else { return }
                self.connection = .failed(MailSignInError.message(for: error))
            }
        }
    }

    /// The messages of one section. A folder-backed section (Sent, Spam,
    /// Gmail's Important) is selected and its newest messages fetched; a
    /// slice of INBOX (Primary, Starred) is picked out by UID SEARCH with
    /// INBOX selected, which `refresh` has just done.
    nonisolated private static func fetchList(
        _ mailbox: Mailbox,
        on client: IMAPClient,
        folders: IMAPClient.SpecialFolders,
        isGmail: Bool,
        inboxExists: Int,
        limit: Int
    ) async throws -> [EmailMessage] {
        switch mailbox {
        case .primary:
            guard isGmail else {
                return try await client.fetchHeaders(exists: inboxExists, limit: limit)
            }
            // Gmail: the Primary tab only. Should the server balk at the
            // extension, the whole inbox is the honest fallback.
            do {
                // Bounded to recent mail: an unbounded category search
                // walks the whole mailbox on Gmail's side and takes seconds.
                return try await client.fetchHeaders(searching: "X-GM-RAW \"category:primary newer_than:90d\"", limit: limit)
            } catch MailError.badResponse {
                return try await client.fetchHeaders(exists: inboxExists, limit: limit)
            }
        case .starred:
            return try await client.fetchHeaders(searching: "FLAGGED", limit: limit)
        case .important, .sent, .spam:
            guard let folder = folder(for: mailbox, in: folders) else { return [] }
            let exists = try await client.select(folder)
            return try await client.fetchHeaders(exists: exists, limit: limit)
        }
    }

    /// The IMAP folder behind a section; nil when the server has none.
    nonisolated private static func folder(for mailbox: Mailbox, in folders: IMAPClient.SpecialFolders) -> String? {
        switch mailbox {
        case .primary, .starred: "INBOX"
        case .important: folders.important
        case .sent: folders.sent
        case .spam: folders.junk
        }
    }

    /// Switches the section on screen. Its list is fetched again when it
    /// was never fetched, came back empty, or has gone stale.
    func select(_ mailbox: Mailbox) {
        guard mailbox != selectedMailbox else { return }
        selectedMailbox = mailbox
        if !isDemo {
            defaults.set(mailbox.rawValue, forKey: Mailbox.defaultsKey)
        }
        // Search results are INBOX hits; they do not belong to the new section.
        if searchResults != nil {
            clearSearch()
        }
        guard !isDemo, isStale(mailbox) else { return }
        refreshSoon()
    }

    private func isStale(_ mailbox: Mailbox) -> Bool {
        guard let fetchedAt = refreshedAt[mailbox], !(messagesByMailbox[mailbox] ?? []).isEmpty else {
            return true
        }
        return Date().timeIntervalSince(fetchedAt) > Self.staleAfter
    }

    /// Puts a freshly fetched list in place and lets go of the bodies no
    /// list holds any more. The same message shows up in several sections (a
    /// starred inbox mail is in Primary and Starred) and shares one body.
    private func store(list: [EmailMessage], for mailbox: Mailbox) {
        var list = list
        for index in list.indices {
            // The body brought the whole chain; headers only name the parent.
            if let body = bodies[list[index].key] { list[index].references = body.references }
        }
        if messagesByMailbox[mailbox] != list {
            messagesByMailbox[mailbox] = list
        }
        let listed = Set(messagesByMailbox.values.joined().map(\.key))
        bodies = bodies.filter { listed.contains($0.key) }
        saveCachedLists()
    }

    // MARK: - Header cache

    /// The last fetched headers of every section, so a launch shows mail
    /// at once and "Checking" only ever replaces a list, never an empty
    /// panel. Headers only — bodies are re-fetched — so the file stays at
    /// a few tens of kilobytes; one read at launch, one write per change.
    private static let cacheURL: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("com.dk2la.pocket", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("mail-headers.json")
    }()

    private func loadCachedLists() {
        guard let data = try? Data(contentsOf: Self.cacheURL),
              let lists = try? JSONDecoder().decode([Mailbox: [EmailMessage]].self, from: data)
        else { return }
        messagesByMailbox = lists
        savedLists = lists
        log.info("header cache loaded sections=\(lists.count, privacy: .public)")
    }

    private func saveCachedLists() {
        // Demo lists must never land in the cache the real account reads.
        guard !isDemo, messagesByMailbox != savedLists else { return }
        savedLists = messagesByMailbox
        let lists = messagesByMailbox
        let url = Self.cacheURL
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(lists) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Whether a message was listed from the Sent folder — its row shows
    /// the recipient rather than the sender.
    func isSentMessage(_ message: EmailMessage) -> Bool {
        guard let sent = specialFolders?.sent else { return false }
        return message.mailbox == sent
    }

    /// "18811" reads as noise, not information — the badge caps at 99+.
    var unreadBadge: String? {
        guard unreadCount > 0 else { return nil }
        return unreadCount > 99 ? "99+" : "\(unreadCount)"
    }

    // MARK: - Search

    /// Opens the search row with a query and runs it — the assistant's
    /// way of handing a search to the user.
    func search(_ query: String) {
        isSearchOpen = true
        searchQuery = query
        runSearch()
    }

    func toggleSearch() {
        isSearchOpen.toggle()
        if !isSearchOpen {
            clearSearch()
        }
    }

    /// Back to the live inbox list; the search row stays open.
    func clearSearch() {
        searchQuery = ""
        searchResults = nil
    }

    func runSearch() {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, !isSearching else { return }
        if isDemo {
            runDemoSearch(query)
            return
        }
        guard let session = session(.user) else { return }
        isSearching = true
        let limit = Self.messageLimit
        Task { [weak self] in
            do {
                // Search covers the inbox, whatever section is showing.
                let found = try await session.run(in: "INBOX") { client -> [EmailMessage] in
                    let uids = try await client.searchUIDs(query: query, limit: limit)
                    return try await client.fetchHeaders(uids: uids)
                }
                guard let self else { return }
                self.searchResults = found
                self.log.info("search hits=\(found.count, privacy: .public)")
            } catch {
                guard let self else { return }
                self.searchResults = []
                self.log.error("search failed: \(error.localizedDescription, privacy: .public)")
                self.noteSignedOut(by: error)
            }
            self?.isSearching = false
        }
    }

    // MARK: - Message actions

    /// Whether "archive" means anything for a message: it must still be in
    /// the inbox. Sent and Spam mail is not there to begin with; Gmail's
    /// Important is a label on inbox mail, so it qualifies.
    func canArchive(_ message: EmailMessage) -> Bool {
        if message.mailbox == "INBOX" { return true }
        if let important = specialFolders?.important, message.mailbox == important { return true }
        return false
    }

    /// Moves the message out of INBOX. Optimistic: the row disappears at
    /// once; a failed move logs, surfaces, and the next poll resyncs.
    func archive(_ message: EmailMessage) {
        guard canArchive(message) else { return }
        let session = session(.user)
        guard isDemo || session != nil else { return }
        if message.isUnread, message.mailbox == "INBOX" {
            unreadCount = max(0, unreadCount - 1)
        }
        let key = message.key
        for mailbox in messagesByMailbox.keys {
            messagesByMailbox[mailbox]?.removeAll { $0.key == key }
        }
        searchResults?.removeAll { $0.key == key }
        if openMessage?.key == key {
            closeMessage()
        }
        // Demo: the row is gone, and that is the whole story.
        guard let session else { return }
        let messageID = message.messageID
        let folders = archiveFolders
        Task { [weak self] in
            do {
                try await session.run(in: "INBOX") { client in
                    // Listed from another folder (Gmail's Important): the
                    // inbox copy has a UID of its own — find it by Message-ID.
                    let uid: UInt32
                    if key.mailbox == "INBOX" {
                        uid = key.uid
                    } else {
                        guard let messageID, let found = try await client.findUID(messageID: messageID) else {
                            throw MailError.badResponse("message is not in INBOX")
                        }
                        uid = found
                    }
                    var lastError: Error = MailError.badResponse("no archive folder")
                    for folder in folders {
                        do {
                            try await client.move(uid: uid, to: folder)
                            return
                        } catch {
                            lastError = error
                        }
                    }
                    throw lastError
                }
                self?.log.info("archived uid=\(key.uid, privacy: .public) from=\(key.mailbox, privacy: .public)")
            } catch {
                guard let self else { return }
                self.log.error("archive failed: \(error.localizedDescription, privacy: .public)")
                self.refresh()
            }
        }
    }

    /// Candidate destinations, most likely first. Gmail files everything in
    /// All Mail; the rest of the world calls the folder Archive.
    private var archiveFolders: [String] {
        switch EmailProvider(rawValue: config?.presetID ?? "") {
        case .gmail: ["[Gmail]/All Mail", "Archive"]
        default: ["Archive", "[Gmail]/All Mail", "Archived"]
        }
    }

    /// Deep link into Mail.app by Message-ID, with a bare mailto: fallback.
    func openInMailApp() {
        guard let message = openMessage else { return }
        let link = message.messageID?
            .trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
            .addingPercentEncoding(withAllowedCharacters: .urlHostAllowed)
            .flatMap { URL(string: "message://%3C\($0)%3E") }
        if let url = link ?? URL(string: "mailto:") {
            NSWorkspace.shared.open(url)
        }
    }

    func open(_ message: EmailMessage) {
        if openMessage?.key != message.key {
            resetComposer()
        }
        var opened = message
        if opened.bodyPlain == nil, let body = bodies[message.key]?.body {
            opened.fill(with: body)
        }
        openMessage = opened
        if opened.bodyPlain == nil {
            loadBody(for: message)
        }
        if message.isUnread {
            markRead(message)
        }
    }

    func closeMessage() {
        openMessage = nil
        resetComposer()
    }

    private func resetComposer() {
        // A reply draft belongs to the previous message; a new-mail draft
        // survives navigation.
        if replySource != nil {
            clearDraft()
        }
        sendError = nil
        didSend = false
    }

    private func clearDraft() {
        composeTo = ""
        composeCc = ""
        composeSubject = ""
        draft = ""
        composeMode = nil
        replySource = nil
    }

    private func loadBody(for message: EmailMessage) {
        guard !isDemo, let session = session(.user) else { return }
        isLoadingBody = true
        let startedAt = ContinuousClock.now
        Task { [weak self] in
            do {
                let body = try await Self.fetchBody(of: message, on: session)
                let elapsed = ContinuousClock.now - startedAt
                self?.log.info("body ready in \(elapsed.milliseconds, privacy: .public) ms")
                self?.store(body, key: message.key)
            } catch {
                // Nothing is stored, so the next open (or prefetch) retries.
                self?.log.error("body load failed: \(error.localizedDescription, privacy: .public)")
                self?.noteSignedOut(by: error)
            }
            self?.isLoadingBody = false
        }
    }

    /// Fetched, decoded and packed off the main actor.
    nonisolated private static func fetchBody(of message: EmailMessage, on session: MailSession) async throws -> PackedBody {
        try await session.run(in: message.mailbox) { client in
            PackedBody(try await client.fetchBody(uid: message.uid, part: message.textPart))
        }
    }

    private func store(_ body: PackedBody, key: MessageKey) {
        // A letter of an account replaced meanwhile is in no list, and its
        // key may come back as another letter's.
        if messagesByMailbox.values.joined().contains(where: { $0.key == key }) { bodies[key] = body }
        if openMessage?.key == key {
            openMessage?.fill(with: body.body)
        }
    }

    /// Downloads bodies not in memory yet, newest first, on the background
    /// connection. Opening a message then shows it instantly instead of
    /// paying network round trips while the user stares at a placeholder.
    private func prefetchBodies() {
        guard prefetchTask == nil, let session = session(.poll) else { return }
        let pending = messages.filter { bodies[$0.key] == nil }
        guard !pending.isEmpty else { return }
        prefetchTask = Task { [weak self] in
            defer { self?.prefetchTask = nil }
            var fetched = 0
            for message in pending {
                guard !Task.isCancelled else { return }
                // A message may have been opened (and loaded) meanwhile.
                guard self?.bodies[message.key] == nil,
                      let body = try? await Self.fetchBody(of: message, on: session)
                else { continue }
                self?.store(body, key: message.key)
                fetched += 1
            }
            if fetched > 0 {
                self?.log.info("prefetched bodies=\(fetched, privacy: .public)")
            }
        }
    }

    // MARK: - Compose

    /// Reply / Reply all / Forward the open message. Re-opening the same
    /// message in the same mode keeps its draft; switching mode re-seeds
    /// recipients, subject and threading but keeps the typed text.
    func startReply(_ mode: ReplyMode = .reply) {
        guard let message = openMessage else { return }
        if replySource?.key != message.key {
            clearDraft()
            replySource = ReplySource(key: message.key)
        }
        if composeMode != mode {
            seedCompose(mode, from: message)
        }
        sendError = nil
        didSend = false
        isComposeOpen = true
    }

    private func seedCompose(_ mode: ReplyMode, from message: EmailMessage) {
        // Leaving Forward takes its quoted block back out of the draft; the
        // user's own words above it stay.
        if let quote = replySource?.quote, draft.hasSuffix(quote) {
            draft = String(draft.dropLast(quote.count))
            replySource?.quote = nil
        }
        replySource?.inReplyTo = mode == .forward ? nil : message.messageID
        replySource?.references = mode == .forward ? [] : message.references
        switch mode {
        case .reply, .replyAll:
            composeTo = message.replyTo ?? message.fromAddress
            composeCc = mode == .reply ? "" : replyAllRecipients(for: message).joined(separator: ", ")
            composeSubject = MailComposer.replySubject(message.subject)
        case .forward:
            composeTo = ""
            composeCc = ""
            composeSubject = MailComposer.forwardSubject(message.subject)
            let quote = MailComposer.forwardQuote(
                of: message,
                // The plain part, else the HTML flattened.
                text: MessageBody(text: message.bodyPlain ?? "", html: message.bodyHTML).readableText,
                headerLabel: L10n.t(.mailForwardedHeader)
            )
            draft = draft.trimmingCharacters(in: .whitespacesAndNewlines) + quote
            replySource?.quote = quote
        }
        composeMode = mode
    }

    /// Everyone on the message besides its sender and this account,
    /// first occurrence wins.
    func replyAllRecipients(for message: EmailMessage) -> [String] {
        var seen = Set([message.fromAddress, message.replyTo ?? "", config?.email ?? "", ""].map { $0.lowercased() })
        return (message.to + message.cc).filter { seen.insert($0.lowercased()).inserted }
    }

    /// Blank message. An unsent new-mail draft survives closing the form;
    /// only leftovers of a reply are cleared.
    func startNewMail() {
        if replySource != nil {
            clearDraft()
        }
        sendError = nil
        didSend = false
        isComposeOpen = true
    }

    /// Back: the form closes, the draft stays.
    func closeCompose() {
        isComposeOpen = false
    }

    /// Cancel: the draft is gone.
    func discardCompose() {
        isComposeOpen = false
        clearDraft()
        sendError = nil
    }

    var canSendCompose: Bool {
        !isSending
            && composeTo.trimmingCharacters(in: .whitespaces).contains("@")
            && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// "a@x.com, b@y.com" → ["a@x.com", "b@y.com"]
    private static func addressList(_ text: String) -> [String] {
        text.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.contains("@") }
    }

    /// The compose form as a message, fields trimmed.
    private func composedMail(from sender: String) -> OutgoingMail {
        OutgoingMail(
            from: sender,
            to: composeTo.trimmingCharacters(in: .whitespaces),
            cc: Self.addressList(composeCc),
            subject: composeSubject.trimmingCharacters(in: .whitespacesAndNewlines),
            body: draft.trimmingCharacters(in: .whitespacesAndNewlines),
            inReplyTo: replySource?.inReplyTo,
            references: replySource?.references ?? []
        )
    }

    func sendCompose() {
        guard let config, canSendCompose else { return }
        if isDemo {
            sendDemoCompose(from: config.email)
            return
        }
        // A signed-in account without its key is signed out, as on reading.
        guard config.auth == .password || (!isSignedOut && hasSecret) else {
            enterSignedOut()
            sendError = L10n.t(.mailSignedOut)
            return
        }
        guard hasSecret else {
            sendError = "No password in Keychain"
            return
        }
        let mail = composedMail(from: config.email)
        isSending = true
        sendError = nil
        Task { [weak self] in
            let client = SMTPClient(
                host: config.smtpHost,
                port: config.smtpPort,
                usesSTARTTLS: config.smtpUsesSTARTTLS
            )
            do {
                guard let credential = try await self?.currentCredential() else { return }
                try await client.connect()
                do {
                    try await client.login(user: config.email, credential: credential)
                } catch MailError.authFailed where credential.isAccessToken {
                    // As on IMAP: a refused key is renewed once and retried.
                    guard let renewed = try await self?.currentCredential(rejected: credential) else { return }
                    try await client.login(user: config.email, credential: renewed)
                }
                try await client.send(mail)
                await client.quit()
                guard let self else { return }
                self.isSending = false
                self.didSend = true
                self.discardCompose()
                self.log.info("mail sent reply=\(mail.inReplyTo != nil, privacy: .public)")
            } catch {
                await client.quit()
                guard let self else { return }
                self.isSending = false
                self.sendError = self.noteSignedOut(by: error) ? L10n.t(.mailSignedOut) : MailSignInError.message(for: error)
                self.log.error("send failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Optimistic local flip, then the server call.
    func markRead(_ message: EmailMessage) {
        let session = session(.poll)
        guard isDemo || session != nil else { return }
        let key = message.key
        // The badge counts INBOX; a message read in another folder is not
        // in it (or, on Gmail, the next poll settles it).
        let listed = messagesByMailbox.values.joined().first { $0.key == key }
        if key.mailbox == "INBOX", listed?.isUnread ?? message.isUnread {
            unreadCount = max(0, unreadCount - 1)
        }
        for mailbox in messagesByMailbox.keys {
            if let index = messagesByMailbox[mailbox]?.firstIndex(where: { $0.key == key && $0.isUnread }) {
                messagesByMailbox[mailbox]?[index].isUnread = false
            }
        }
        if openMessage?.key == key {
            openMessage?.isUnread = false
        }
        guard let session else { return }
        Task {
            // Failure is fine: the next poll reconciles the flag.
            try? await session.run(in: key.mailbox) { try await $0.markSeen(uid: key.uid) }
        }
    }

    // MARK: - Demo mode

    /// Parks the real account and shows scripted lists as a connected Gmail
    /// account. Sessions are dropped so nothing in flight can land on top.
    func enterDemo(account: EmailAccountConfig, folders: IMAPClient.SpecialFolders, lists: [Mailbox: [EmailMessage]]) {
        guard !isDemo else { return }
        refreshTask?.cancel()
        refreshTask = nil
        dropSessions()
        restoreAccount = { [weak self, config, connection, unreadCount, selectedMailbox, messagesByMailbox, specialFolders, openMessage] in
            self?.config = config
            self?.connection = connection
            self?.unreadCount = unreadCount
            self?.selectedMailbox = selectedMailbox
            self?.messagesByMailbox = messagesByMailbox
            self?.specialFolders = specialFolders
            self?.openMessage = openMessage
        }
        config = account
        specialFolders = folders
        messagesByMailbox = lists
        selectedMailbox = .primary
        unreadCount = (lists[.primary] ?? []).filter(\.isUnread).count
        openMessage = nil
        isSearchOpen = false
        clearSearch()
        discardCompose()
        didSend = false
        connection = .online
        log.info("demo on")
    }

    /// Brings the real account back exactly as it was, then refreshes it.
    func exitDemo() {
        guard let restoreAccount else { return }
        self.restoreAccount = nil
        restoreAccount()
        isSearchOpen = false
        clearSearch()
        // `sendError` is always nil here: a demo send cannot fail.
        discardCompose()
        log.info("demo off")
        if config != nil {
            refresh()
        }
    }

    /// Local substring search over every cached list, with a short pause
    /// so the search row shows its working state like the real one.
    private func runDemoSearch(_ query: String) {
        isSearching = true
        let needle = query.lowercased()
        let hits = cachedMessages.filter { message in
            [message.subject, message.fromName, message.fromAddress, message.bodyPlain ?? ""]
                .contains { $0.lowercased().contains(needle) }
        }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard let self, self.isDemo else { return }
            self.searchResults = hits
            self.isSearching = false
        }
    }

    /// "Sends" the draft: a moment of spinner, then it appears in Sent.
    private func sendDemoCompose(from sender: String) {
        let mail = composedMail(from: sender)
        isSending = true
        sendError = nil
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard let self, self.isDemo else { return }
            let nextUID = ((self.messagesByMailbox[.sent] ?? []).map(\.uid).max() ?? 0) + 1
            let sent = EmailMessage(
                uid: nextUID,
                mailbox: self.specialFolders?.sent ?? "Sent",
                subject: mail.subject,
                fromName: DemoFixtures.userName,
                fromAddress: sender,
                to: [mail.to],
                cc: mail.cc,
                date: Date(),
                isUnread: false,
                messageID: "<demo-sent-\(nextUID)@pocket.app>",
                references: mail.inReplyTo.map { [$0] } ?? [],
                bodyPlain: mail.body
            )
            self.messagesByMailbox[.sent, default: []].insert(sent, at: 0)
            self.isSending = false
            self.didSend = true
            self.discardCompose()
        }
    }
}
