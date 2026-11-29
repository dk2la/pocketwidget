import Foundation
import Observation
import OSLog

/// The Chats module: every added messenger account, the one on screen, and
/// which pages are loaded. Each account is a messenger's own web client
/// (`ChatConnection`); this type never knows which messenger it talks to
/// beyond `Messenger`'s own flags.
///
/// Pages are loaded while on screen and unloaded by `WebClientLifecycle` —
/// `reviewWebClients()` applies it on every switch of account, and the app
/// calls it once a minute for a closed panel.
@MainActor
@Observable
final class ChatsService {
    typealias ConnectionFactory = @MainActor (ChatAccount) -> any ChatConnection

    enum Screen: Hashable {
        /// Which messenger to add. Also the empty module.
        case picker
        /// A messenger that needs something before its page (Mattermost's
        /// server address).
        case signIn(Messenger)
        /// The selected account's page fills the module.
        case web
    }

    private(set) var accounts: [ChatAccount]
    private(set) var selectedAccountID: String?
    private(set) var screen: Screen = .picker
    /// Where `back()` returns from the picker or a sign-in opened by "Add…".
    @ObservationIgnored private var screenBeforeAdding: Screen?

    private var states: [String: ChatConnectionState] = [:]
    private var unread: [String: Int] = [:]

    /// The widget's Chats panel is open. Decides whether the page is on
    /// screen.
    var isPanelVisible = false {
        didSet {
            guard oldValue != isPanelVisible else { return }
            noteActivityIfShown()
            if isPanelVisible { loadSelectedIfNeeded() }
        }
    }

    /// A notification the widget should show in its live event pill.
    @ObservationIgnored var onNotify: ((ChatNotification) -> Void)?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let makeConnection: ConnectionFactory
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var connections: [String: any ChatConnection] = [:]
    @ObservationIgnored private var loaded: Set<String> = []
    @ObservationIgnored private var lastShown: [String: Date] = [:]
    @ObservationIgnored private var inFlight: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private let log = Logger(subsystem: "com.dk2la.pocket", category: "chats")

    private enum Keys {
        static let accounts = "chats.accounts"
        static let selected = "chats.selectedAccount"
    }

    init(
        defaults: UserDefaults,
        now: @escaping () -> Date = Date.init,
        makeConnection: @escaping ConnectionFactory
    ) {
        self.defaults = defaults
        self.now = now
        self.makeConnection = makeConnection
        let stored = defaults.data(forKey: Keys.accounts)
            .flatMap { try? JSONDecoder().decode([ChatAccount].self, from: $0) } ?? []
        accounts = stored
        let remembered = defaults.string(forKey: Keys.selected)
        selectedAccountID = stored.first { $0.id == remembered }?.id ?? stored.first?.id
        screen = rootScreen
    }

    // MARK: - Reading

    var selectedAccount: ChatAccount? {
        accounts.first { $0.id == selectedAccountID }
    }

    var selectedMessenger: Messenger? { selectedAccount?.messenger }

    /// The second header dropdown: accounts of the messenger on screen.
    var accountsOfSelectedMessenger: [ChatAccount] {
        guard let messenger = selectedMessenger else { return [] }
        return accounts.filter { $0.messenger == messenger }
    }

    /// The first header dropdown: messengers with at least one account.
    var signedInMessengers: [Messenger] {
        Messenger.allCases.filter { messenger in accounts.contains { $0.messenger == messenger } }
    }

    func connectionState(of accountID: String) -> ChatConnectionState {
        states[accountID] ?? .offline
    }

    /// The connection behind an account — the page's view needs its page
    /// object. Nil until the account was loaded once.
    func connection(for accountID: String) -> (any ChatConnection)? {
        connections[accountID]
    }

    /// Whether the account's page is in memory now.
    func isLoaded(_ accountID: String) -> Bool { loaded.contains(accountID) }

    /// What every page last reported in its title. Drives the strip badge.
    var totalUnread: Int { unread.values.reduce(0, +) }

    /// A web client needs a wide panel while it is on screen.
    var minimumPanelWidth: Double? {
        screen == .web ? selectedMessenger?.minimumPanelWidth : nil
    }

    // MARK: - Lifecycle

    /// Loads the pages kept for background notifications; called once at
    /// launch. The rest load when they come on screen.
    func start() async {
        await withTaskGroup(of: Void.self) { group in
            for account in accounts where account.backgroundNotifications && !loaded.contains(account.id) {
                loaded.insert(account.id)
                lastShown[account.id] = now()
                group.addTask { await self.connect(account) }
            }
        }
    }

    /// Applies `WebClientLifecycle` to every loaded page.
    func reviewWebClients() {
        for id in loaded {
            guard let account = accounts.first(where: { $0.id == id }) else { continue }
            if !lifecycle(of: account).keepsLoaded(now: now()) {
                log.info("unloading idle web client")
                connections[id]?.disconnect()
                loaded.remove(id)
                states[id] = .offline
            }
        }
    }

    func lifecycle(of account: ChatAccount) -> WebClientLifecycle {
        WebClientLifecycle(
            isOnScreen: isShown(account.id),
            isSelected: selectedAccountID == account.id && screen == .web,
            lastShown: lastShown[account.id],
            backgroundNotifications: account.backgroundNotifications
        )
    }

    /// The user clicked or typed in the page, so it is on screen now.
    func noteWebActivity(accountID: String) {
        lastShown[accountID] = now()
    }

    /// Waits for background work the service started. Tests use it; the app
    /// never needs to.
    func settle() async {
        while let task = inFlight.values.first {
            await task.value
        }
    }

    // MARK: - Accounts and navigation

    /// The first dropdown, or a picker tile: the messenger's first account,
    /// or a new one when there is none.
    func select(messenger: Messenger) {
        if let account = accounts.first(where: { $0.messenger == messenger }) {
            select(accountID: account.id)
        } else {
            beginAddAccount(messenger)
        }
    }

    func select(accountID: String) {
        guard accounts.contains(where: { $0.id == accountID }) else { return }
        show(accountID)
        loadSelectedIfNeeded()
        // The page just hidden is over a gigabyte for a signed-in WhatsApp;
        // free it now rather than at the next minute's review.
        reviewWebClients()
    }

    /// "Add…" in the account dropdown (with the messenger) or a new
    /// messenger (without). A messenger that signs in inside its page gets
    /// its account at once; Mattermost asks for its server first.
    func beginAddAccount(_ messenger: Messenger? = nil) {
        if screenBeforeAdding == nil, !accounts.isEmpty { screenBeforeAdding = screen }
        guard let messenger else {
            screen = .picker
            return
        }
        if messenger.needsServerAddress {
            screen = .signIn(messenger)
        } else {
            let existing = accounts.filter { $0.messenger == messenger }
            add(WebClientAccounts.newAccount(messenger, existing: existing))
        }
    }

    /// Saves a new account and shows its page.
    func add(_ account: ChatAccount) {
        if let index = accounts.firstIndex(where: { $0.id == account.id }) {
            accounts[index] = account
        } else {
            accounts.append(account)
        }
        saveAccounts()
        show(account.id)
        load(account)
        reviewWebClients()
    }

    /// Frees the page and erases the account's session from this Mac.
    func removeAccount(id: String) async {
        // A page not opened this launch has no connection, yet its session
        // still sits on disk; a fresh connection erases it.
        let account = accounts.first { $0.id == id }
        if let connection = connections[id] ?? account.map(makeConnection) {
            connection.onEvent = nil
            await connection.signOut()
        }
        connections[id] = nil
        loaded.remove(id)
        lastShown[id] = nil
        accounts.removeAll { $0.id == id }
        unread[id] = nil
        states[id] = nil
        saveAccounts()
        if selectedAccountID == id {
            selectedAccountID = accounts.first?.id
            defaults.set(selectedAccountID, forKey: Keys.selected)
            screenBeforeAdding = nil
            screen = rootScreen
            loadSelectedIfNeeded()
        }
    }

    func setBackgroundNotifications(_ enabled: Bool, accountID: String) {
        guard let index = accounts.firstIndex(where: { $0.id == accountID }) else { return }
        accounts[index].backgroundNotifications = enabled
        saveAccounts()
        if enabled, !loaded.contains(accountID) {
            load(accounts[index])
        } else if !enabled {
            reviewWebClients()
        }
    }

    /// One level up: an aborted add returns to where it started.
    func back() {
        switch screen {
        case .signIn, .picker:
            guard !accounts.isEmpty else {
                screen = .picker
                return
            }
            screen = screenBeforeAdding ?? rootScreen
            screenBeforeAdding = nil
        case .web:
            break
        }
        // Back from "Add…" onto a page the review freed meanwhile.
        loadSelectedIfNeeded()
    }

    var canGoBack: Bool {
        switch screen {
        case .signIn: true
        case .picker: !accounts.isEmpty
        case .web: false
        }
    }

    /// A notification was clicked: switch messenger and account if needed.
    func open(_ target: ChatTarget) {
        if selectedAccountID != target.accountID || screen != .web { select(accountID: target.accountID) }
    }

    // MARK: - Connections

    /// Marks the page loaded at once, so a second request before the load
    /// starts does not queue another one, and loads it.
    private func load(_ account: ChatAccount) {
        guard !loaded.contains(account.id) else { return }
        loaded.insert(account.id)
        // Loading counts as shown: the review must not take the page for
        // idle before it even started.
        lastShown[account.id] = now()
        track { await self.connect(account) }
    }

    private func connect(_ account: ChatAccount) async {
        // Unloaded or removed while the load was queued: nothing to load.
        guard loaded.contains(account.id) else { return }
        let connection = connections[account.id] ?? makeConnection(account)
        connections[account.id] = connection
        connection.onEvent = { [weak self] event in self?.handle(event, accountID: account.id) }
        lastShown[account.id] = now()
        states[account.id] = .connecting
        await connection.connect()
    }

    private func handle(_ event: ChatEvent, accountID: String) {
        switch event {
        case .stateChanged(let state):
            states[accountID] = state
        case .unreadTotalChanged(let total):
            unread[accountID] = total
        case .webNotification(let title, let body):
            // A message arriving is not the user looking: it must not keep a
            // hidden page alive (background notifications do that).
            guard let account = accounts.first(where: { $0.id == accountID }), !isShown(accountID) else { return }
            onNotify?(ChatNotification(
                target: ChatTarget(accountID: accountID),
                messenger: account.messenger,
                senderName: title.isEmpty ? account.messenger.title : title,
                preview: ChatNotificationText.preview(body)
            ))
        }
    }

    // MARK: - Helpers

    /// The screen an account opens on.
    private var rootScreen: Screen {
        selectedAccount == nil ? .picker : .web
    }

    private func isShown(_ accountID: String) -> Bool {
        isPanelVisible && selectedAccountID == accountID && screen == .web
    }

    private func noteActivityIfShown() {
        guard let account = selectedAccount, screen == .web else { return }
        lastShown[account.id] = now()
    }

    private func loadSelectedIfNeeded() {
        guard let account = selectedAccount, screen == .web, !loaded.contains(account.id),
              connections[account.id] != nil || isPanelVisible
        else { return }
        load(account)
    }

    /// Puts an account on screen: the page it hides counts as just shown,
    /// so a closed panel's grace starts now.
    private func show(_ accountID: String) {
        if let previous = selectedAccountID, isShown(previous) { lastShown[previous] = now() }
        selectedAccountID = accountID
        defaults.set(accountID, forKey: Keys.selected)
        screenBeforeAdding = nil
        screen = rootScreen
    }

    private func saveAccounts() {
        if let data = try? JSONEncoder().encode(accounts) {
            defaults.set(data, forKey: Keys.accounts)
        }
    }

    private func track(_ work: @escaping @MainActor () async -> Void) {
        let id = UUID()
        inFlight[id] = Task { @MainActor [weak self] in
            await work()
            self?.inFlight[id] = nil
        }
    }
}
