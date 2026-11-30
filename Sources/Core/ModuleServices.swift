import Observation

/// Single shared instances of every module service. Every surface (the
/// widget, Settings, the tour) renders from these — separate copies would
/// diverge (two clipboard histories) or double the work (two media pollers).
@MainActor
final class ModuleServices {
    /// Persisted preferences, for modules that remember a choice.
    let settings: AppSettings
    /// Sparkle. Shared so the status-bar menu and the settings sidebar ask
    /// the same updater.
    let updater = AppUpdater()
    let powerMonitor = PowerSourceMonitor()
    let audioMonitor = AudioSystemMonitor()
    let mediaCenter = MediaCenter()
    let calendarService: CalendarService = {
        let system = EventKitCalendarSource()
        return CalendarService(sources: [system], permission: system, defaults: .app)
    }()
    /// Connected Google and Microsoft calendars, each one a source of
    /// `calendarService` next to the system calendars.
    let calendarAccounts: CalendarAccounts
    let statsService = SystemStatsService()
    let processMonitor = ProcessMonitor()
    let shelfStore = ShelfStore(defaults: .app)
    let clipboardStore = ClipboardStore()
    let timerService = TimerService()
    let notesStore = NotesStore(defaults: .app)
    let speechCapture = SpeechCaptureService()
    let speechSynthesis = SpeechSynthesisService()
    let emailService = EmailService()
    let senderAvatars = SenderAvatarStore()
    let assistantService = AssistantService()
    let playbookStore = PlaybookStore()
    let playbookRunner: PlaybookRunner
    let appShortcuts = AppShortcutsService()
    /// The user's own Telegram, Slack, Mattermost and WhatsApp accounts —
    /// each one a web page on its own data store.
    private let liveChats = ChatsService(defaults: .app) { account in
        WebClientConnection(account: account)
    }
    /// Demo mode's own Chats, which shows only the picker; nil while demo
    /// mode is off.
    private var demoChats: ChatsService?
    /// The Chats service every surface renders from: the user's own, or in
    /// demo mode the scripted one. A surface that reads it while drawing
    /// also follows demo mode, so it switches the moment the mode flips.
    var chatsService: ChatsService {
        demo.isActive ? demoChats ?? liveChats : liveChats
    }
    /// A new chat message worth a pill, from the service on screen only —
    /// the user's pages kept for background notifications stay loaded in
    /// demo mode, and what they receive must not show on a promo recording. The widget sets it.
    var onChatNotification: ((ChatNotification) -> Void)?
    /// Scripted data in every module, for promo recordings.
    let demo = DemoMode()
    /// Global shortcuts — the AppDelegate binds their actions, Settings →
    /// Hotkeys rebinds their keys.
    let hotkeys = HotkeyService()
    /// Trial / License gate. `licensingEnforced` is false in debug builds,
    /// where the gate exists but never locks anything.
    let access: Access
    let licensingEnforced = LicensingConfig.isEnforced

    /// Pocket is locked: surfaces show the lock screen instead of modules.
    var isLocked: Bool {
        licensingEnforced && access.state.isLocked
    }

    init(settings: AppSettings) {
        self.settings = settings
        access = Access.live(enforced: licensingEnforced)
        // Calendar signs in on its own: its own waiting browser page, its
        // own Keychain entries, never Mail's.
        let calendarSignIn = MailSignIn()
        calendarAccounts = CalendarAccounts(
            service: calendarService,
            signIn: BrowserCalendarSignIn(signIn: calendarSignIn),
            keys: CalendarSignInKeychain.accessKeys { provider, refreshToken in
                try await calendarSignIn.refresh(provider: provider, refreshToken: refreshToken)
            },
            clients: .live(),
            defaults: .app
        )
        playbookRunner = PlaybookRunner(timer: timerService)
        // The toolbox needs the fully built container, so it attaches last.
        assistantService.attachToolbox(services: self)
        demo.attach(services: self)
        liveChats.onNotify = { [weak self, weak liveChats] notification in
            guard let liveChats else { return }
            self?.deliver(notification, from: liveChats)
        }
        // An app password Mail setup takes from the clipboard is a secret:
        // Clipboard history must not list it.
        emailService.setup.onPasswordPickedUp = { [clipboardStore] in clipboardStore.withhold($0) }
    }

    private var chatsStarted = false
    private var chatsReviewTask: Task<Void, Never>?

    /// Loads the chat pages kept for background notifications and starts
    /// the minute-by-minute review that unloads an idle page. Called once at launch.
    ///
    /// A locked Pocket (Trial over, no License) shows nothing but the lock
    /// screen, so no messenger page is kept for it either: they load when it
    /// unlocks, and the call is safe to repeat.
    func startChats() {
        // UI tests run on an empty defaults suite: nothing to connect, and
        // no network traffic that could make a run flaky.
        guard !UITestMode.isActive, !chatsStarted else { return }
        guard !isLocked else {
            withObservationTracking {
                _ = isLocked
            } onChange: { [weak self] in
                Task { @MainActor in self?.startChats() }
            }
            return
        }
        chatsStarted = true
        let chats = liveChats
        Task { await chats.start() }
        chatsReviewTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                chats.reviewWebClients()
            }
        }
    }

    /// The widget shows the Chats module (or stopped showing it). Only the
    /// service on screen can be "on screen" — the other one is not drawn.
    func setChatsPanelVisible(_ visible: Bool) {
        liveChats.isPanelVisible = visible && !demo.isActive
        demoChats?.isPanelVisible = visible && demo.isActive
    }

    /// Demo mode on: scripted accounts take the place of the user's.
    func enterChatsDemo() {
        guard demoChats == nil, let service = DemoChats.makeService() else { return }
        service.onNotify = { [weak self, weak service] notification in
            guard let service else { return }
            self?.deliver(notification, from: service)
        }
        demoChats = service
    }

    func exitChatsDemo() {
        demoChats?.onNotify = nil
        demoChats = nil
        DemoChats.discardDefaults()
    }

    private func deliver(_ notification: ChatNotification, from service: ChatsService) {
        guard service === chatsService else { return }
        onChatNotification?(notification)
    }

    /// Starts everything that makes macOS ask for access on its own: the
    /// notes folder (Documents by default), the clipboard, scripting the
    /// music players. On first launch the welcome tour calls it once it is
    /// closed — its pages ask for the calendar and the notes folder first.
    func beginProtectedAccess() {
        // UI tests: a system access prompt would block the run.
        guard !UITestMode.isActive else { return }
        notesStore.activate()
        clipboardStore.startWatching()
        mediaCenter.allowPlayerScripts()
    }
}
