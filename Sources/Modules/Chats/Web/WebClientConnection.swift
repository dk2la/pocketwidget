import Foundation
import Observation
import OSLog
import WebKit

/// One account: a messenger's web page, not a chat API. `ChatsService`
/// loads it on screen and unloads it when idle (`WebClientLifecycle`), and
/// reads from it only the unread count (the page title) and the
/// notifications the page raises.
///
/// The page lives in `page` while loaded; `disconnect()` frees it and keeps
/// the account's data store, so the next `connect()` is already signed in.
@MainActor
@Observable
final class WebClientConnection: ChatConnection {
    /// How long a failed load waits before it tries again.
    static let retryDelay: Duration = .seconds(20)

    let account: ChatAccount

    @ObservationIgnored var onEvent: ((ChatEvent) -> Void)?
    /// The user clicked or typed in the page. The page's view sets it (it
    /// has the service); the connection only forwards.
    @ObservationIgnored var onUserActivity: (() -> Void)?

    /// The loaded page; nil until `connect()` and after `disconnect()`.
    private(set) var page: WebClientPage?
    private(set) var state: ChatConnectionState = .offline
    /// Slack's page is on a sign-in step (see `WebClientProfile.isSigningIn`).
    private(set) var isSigningIn = false

    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var lastUnread: Int?
    @ObservationIgnored private let log = Logger(subsystem: "com.dk2la.pocket", category: "chats.web")

    init(account: ChatAccount) {
        self.account = account
    }

    // MARK: - Lifecycle

    func connect() async {
        guard page == nil else { return }
        guard let profile = WebClientProfile.of(account) else {
            // Only a Mattermost account whose stored address went bad.
            update(.failed(""))
            return
        }
        let page = WebClientPage(profile: profile, dataStoreID: WebClientAccounts.dataStoreID(for: account))
        page.onTitleChange = { [weak self] title in self?.titleChanged(title) }
        page.onURLChange = { [weak self] url in self?.isSigningIn = profile.isSigningIn(at: url) }
        page.onNotification = { [weak self] notification in self?.raised(notification) }
        page.onBadge = { [weak self] count in self?.unreadChanged(count) }
        page.onLoadState = { [weak self] loadState in self?.loadStateChanged(loadState) }
        page.onUserActivity = { [weak self] in self?.onUserActivity?() }
        self.page = page
        lastUnread = nil
        update(.connecting)
        page.load()
    }

    /// Frees the page and drops its download cache: the scripts, styles
    /// and media the page fetched, which the next load fetches again. The
    /// sign-in and the chats the messenger keeps (cookies, IndexedDB,
    /// localStorage) stay.
    func disconnect() {
        let hadPage = page != nil
        tearDownPage()
        guard hadPage else { return }
        let id = WebClientAccounts.dataStoreID(for: account)
        Task { await WebClientDataStore.clearCache(identifier: id) }
    }

    private func tearDownPage() {
        retryTask?.cancel()
        retryTask = nil
        page?.tearDown()
        page = nil
        state = .offline
    }

    /// Frees the page and erases the account's session from this Mac. The
    /// messenger may still list Pocket among the user's sessions (WhatsApp's
    /// "Linked devices") until the user ends it there.
    func signOut() async {
        tearDownPage()
        await WebClientDataStore.erase(identifier: WebClientAccounts.dataStoreID(for: account))
    }

    /// "Try again" after a failed load.
    func retry() {
        retryTask?.cancel()
        retryTask = nil
        if page == nil {
            Task { await connect() }
        } else {
            page?.reload()
        }
    }

    // MARK: - Page signals

    private func titleChanged(_ title: String?) {
        // No title yet while the page boots; a count read from nothing would
        // flash the badge to zero.
        guard let title, !title.isEmpty,
              let unread = WebClientTitle.unreadCount(in: title, messenger: account.messenger)
        else { return }
        unreadChanged(unread)
    }

    private func unreadChanged(_ unread: Int) {
        guard unread != lastUnread else { return }
        lastUnread = unread
        onEvent?(.unreadTotalChanged(unread))
    }

    private func raised(_ notification: WebClientBridge.Notification) {
        onEvent?(.webNotification(title: notification.title, body: notification.body))
    }

    /// The sign-in screen and the chat list are often the same page with the
    /// same address, so "loaded" is as much as can be told: the page draws
    /// its sign-in itself and Pocket never sees whether it is shown.
    private func loadStateChanged(_ loadState: WebClientPage.LoadState) {
        switch loadState {
        case .loading:
            // A load that follows a failure is the retry in progress.
            if case .failed = state { retryTask?.cancel() }
            update(.connecting)
        case .loaded:
            retryTask?.cancel()
            retryTask = nil
            update(.online)
        case .failed(let message):
            update(.failed(message))
            scheduleRetry()
        }
    }

    private func update(_ newState: ChatConnectionState) {
        guard newState != state else { return }
        state = newState
        onEvent?(.stateChanged(newState))
    }

    private func scheduleRetry() {
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: Self.retryDelay)
            guard !Task.isCancelled, let self, case .failed = self.state else { return }
            self.log.info("retrying the failed page load")
            self.page?.reload()
        }
    }
}

/// An account's persistent WebKit data store on disk.
enum WebClientDataStore {
    /// What "cache" means here: fetched files only, never the session or
    /// the messenger's own storage.
    static let cacheTypes: Set<String> = [
        WKWebsiteDataTypeDiskCache,
        WKWebsiteDataTypeMemoryCache,
        WKWebsiteDataTypeFetchCache,
        WKWebsiteDataTypeOfflineWebApplicationCache,
    ]

    /// Drops the store's caches. Safe while the page is loaded: it fetches
    /// what it misses again.
    @MainActor
    static func clearCache(identifier: UUID) async {
        await WKWebsiteDataStore(forIdentifier: identifier)
            .removeData(ofTypes: cacheTypes, modifiedSince: .distantPast)
    }

    /// Bytes the account takes on this Mac, measured off the main thread;
    /// nil when it has nothing on disk yet.
    static func size(identifier: UUID) async -> Int64? {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let folder = WebClientStorageSize.folder(
            dataStoreID: identifier, library: library, bundleID: Bundle.main.bundleIdentifier ?? "com.dk2la.pocket"
        )
        return await Task.detached(priority: .utility) { WebClientStorageSize.bytes(in: folder) }.value
    }

    /// How long the store itself is given to become removable.
    private static let removalAttempts = 40

    /// Erases the store: its contents (cookies, IndexedDB, caches) at once,
    /// so the session is gone when this returns, and then the store itself.
    ///
    /// WebKit refuses to remove a store while anything of it runs, and a
    /// web client's service worker takes several seconds to exit after the
    /// page is gone — so that last step keeps trying in the background
    /// instead of holding the caller.
    @MainActor
    static func erase(identifier: UUID) async {
        let store = WKWebsiteDataStore(forIdentifier: identifier)
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        Task { @MainActor in
            for _ in 0..<removalAttempts {
                do {
                    try await WKWebsiteDataStore.remove(forIdentifier: identifier)
                    return
                } catch {
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
        }
    }
}
