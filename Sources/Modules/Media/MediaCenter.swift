import AppKit
import Observation
import OSLog
import SwiftUI

/// Aggregates every playback context on the machine and exposes observable
/// state for the UI.
///
/// Everything is event-driven: MediaRemote's now-playing notifications, the
/// distributed notifications Spotify and Music post, and NSWorkspace launch/
/// quit events each trigger one `refresh()`. Nothing polls while idle, and
/// progress is derived from the last timing sample by the views.
///
/// Data sources differ per context: Spotify and Apple Music are queried and
/// controlled through their notifications plus AppleScript (works even when
/// they are not the system's now-playing app), everything else through
/// MediaRemote, which only exposes the *currently* active item.
@MainActor
@Observable
final class MediaCenter {
    /// Identity and play state of the current item. Reassigned only on real
    /// changes — a player re-publishing its progress leaves it untouched, so
    /// title/artwork views are not invalidated by timing updates.
    private(set) var track: MediaTrack?
    private(set) var artwork: NSImage?
    /// Average artwork color — tints the player card.
    private(set) var artworkAccent: Color?
    private(set) var availableSources: [MediaSourceKind] = []
    private(set) var activeSource: MediaSourceKind?

    /// Demo mode: one scripted player stands in for every real source.
    private var demoSource: DemoMediaSource?

    /// Songs heard on this Mac — "recently played" and "on repeat".
    var history: PlayHistory { demoSource?.history ?? ownHistory }
    private let ownHistory = PlayHistory()
    /// Title and artist of the song last counted as a play.
    @ObservationIgnored private var lastCountedKey: String?

    private let players: [MusicProvider: ScriptedPlayer] = [.spotify: SpotifySource(), .appleMusic: MusicSource()]
    private let system = SystemNowPlayingSource()
    /// Debounce for notification bursts (a track change fires several).
    @ObservationIgnored private var pendingRefresh: Task<Void, Never>?
    @ObservationIgnored private var artworkTask: Task<Void, Never>?
    @ObservationIgnored private var lastArtworkKey: String?
    /// Explicit user choice — auto-follow never overrides it while the
    /// source stays available.
    @ObservationIgnored private var pinnedSource: MediaSourceKind?
    /// Dedicated players currently running, kept current by NSWorkspace
    /// launch/quit notifications instead of a scan per refresh. Observed:
    /// the provider chooser shows it, and it changes rarely.
    private var runningPlayers: Set<MusicProvider> = []
    private let log = Logger(subsystem: "com.dk2la.pocket", category: "media")
    @ObservationIgnored private var lastLoggedSources: [String] = []
    /// Last known automation-permission statuses, refreshed off-thread.
    /// Observed for the provider chooser; written only on real changes.
    private var permissionCache: [MusicProvider: AutomationPermission.Status] = [:]
    /// Players whose latest probe has not returned yet, and when it started.
    /// Drives the 60 s "stop waiting on a hung probe" rule; cleared when the
    /// player quits so a relaunch is probed at once.
    @ObservationIgnored private var permissionProbes: [MusicProvider: Date] = [:]
    /// Off until the welcome tour is over: reading Spotify or Music through
    /// AppleScript raises the Automation prompt. Meanwhile MediaRemote data
    /// stands in; a user command may still ask.
    @ObservationIgnored private var playerScriptsAllowed = false
    /// Bumped by every `refresh()` call — see there.
    @ObservationIgnored private var refreshGeneration = 0

    private static let permissionProbeTimeout: TimeInterval = 60
    private static let fallbackPollInterval: Duration = .seconds(5)
    private static let refreshDebounce: Duration = .milliseconds(120)
    /// A re-published sample within this much of the derived position is
    /// the same state, not a change worth invalidating views for.
    private static let positionDriftTolerance: TimeInterval = 1

    init() {
        let onChange: @MainActor () -> Void = { [weak self] in self?.scheduleRefresh() }
        players.values.forEach { $0.startObserving(onChange) }
        if !system.startObserving(onChange) {
            // No change notifications — a slow safety-net poll instead.
            Task { [weak self] in
                while true {
                    try? await Task.sleep(for: Self.fallbackPollInterval)
                    await self?.refresh()
                }
            }
        }

        // One scan at start-up; launch/quit notifications keep it current.
        runningPlayers = Set(NSWorkspace.shared.runningApplications.compactMap(MusicProvider.init(app:)))
        runningPlayers.forEach(probePermission)
        observeWorkspace()

        Task { await refresh() }
    }

    private func observeWorkspace() {
        let names = [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification]
        for name in names {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                // Extract the plain values before hopping: the notification
                // itself is not Sendable.
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard let provider = app.flatMap(MusicProvider.init(app:)) else { return }
                let launched = note.name == NSWorkspace.didLaunchApplicationNotification
                MainActor.assumeIsolated {
                    if launched { self?.playerDidLaunch(provider) } else { self?.playerDidTerminate(provider) }
                }
            }
        }
    }

    private func playerDidLaunch(_ provider: MusicProvider) {
        runningPlayers.insert(provider)
        probePermission(for: provider)
        scheduleRefresh()
    }

    private func playerDidTerminate(_ provider: MusicProvider) {
        runningPlayers.remove(provider)
        permissionProbes[provider] = nil
        players[provider]?.forget()
        scheduleRefresh()
    }

    func allowPlayerScripts() {
        guard !playerScriptsAllowed else { return }
        playerScriptsAllowed = true
        scheduleRefresh()
    }

    /// The dedicated player behind a source, for passive reads: those go
    /// through AppleScript only once allowed, or when Automation was granted
    /// already (nothing to prompt).
    private func readablePlayer(for kind: MediaSourceKind) -> ScriptedPlayer? {
        guard let provider = kind.provider, playerScriptsAllowed || permissionCache[provider] == .granted
        else { return nil }
        return players[provider]
    }

    func select(_ kind: MediaSourceKind) {
        pinnedSource = kind
        if activeSource != kind { activeSource = kind }
        Task { await refresh() }
    }

    func label(for kind: MediaSourceKind) -> String {
        switch kind.provider {
        case .spotify: "Spotify"
        case .appleMusic: "Music"
        case nil:
            NSRunningApplication.runningApplications(withBundleIdentifier: kind.id).first?.localizedName
                ?? kind.id.components(separatedBy: ".").last?.capitalized ?? kind.id
        }
    }

    /// Whether transport commands can reach a context right now. MediaRemote
    /// only accepts commands for the active now-playing app, so inactive
    /// browser contexts are read-only until they start playing again.
    func canControl(_ kind: MediaSourceKind) -> Bool {
        kind.provider != nil || kind.id == system.nowPlayingBundleID
    }

    var canControlActive: Bool {
        activeSource.map(canControl) ?? false
    }

    var supportsLike: Bool {
        activeSource?.provider == .appleMusic
    }

    // MARK: - Commands

    func togglePlayPause() { command { await $0.togglePlayPause() } }
    func next() { command { await $0.next() } }
    func previous() { command { await $0.previous() } }
    func like() { command { await $0.like() } }

    /// Starts a remembered song in the player it was heard in, launching
    /// the player in the background first when it is not running.
    func replay(_ entry: PlayHistoryEntry) {
        if let demoSource {
            demoSource.play(title: entry.title)
            scheduleRefresh()
            return
        }
        guard let playID = entry.playID, let provider = MusicProvider(bundleID: entry.sourceID),
              let player = players[provider] else { return }
        Task {
            let wasRunning = runningPlayers.contains(provider)
            guard await launch(provider) else { return }
            // A player that has just started takes a moment before it
            // accepts Apple Events — retry for a few seconds.
            for attempt in 0..<(wasRunning ? 1 : 5) {
                if attempt > 0 { try? await Task.sleep(for: .seconds(1)) }
                await player.play(playID)
                if !player.lastCommandFailed { break }
            }
            select(MediaSourceKind(provider))
        }
    }

    /// Scrubbing. The position is applied locally at once — the follow-up
    /// refresh would otherwise snap the knob back for a moment.
    func seek(toFraction fraction: Double) {
        guard var current = track, current.duration > 0 else { return }
        let seconds = max(0, min(current.duration, fraction * current.duration))
        current.playback = MediaPlayback(
            elapsed: seconds,
            timestamp: Date(),
            rate: current.playback?.rate ?? (current.isPlaying ? 1 : 0)
        )
        track = current
        command { await $0.seek(to: seconds) }
    }

    private func command(_ operation: @escaping @MainActor (any MediaSource) async -> Void) {
        guard let activeSource, canControl(activeSource) else { return }
        let player: (any MediaSource)? = demoSource ?? activeSource.provider.flatMap { players[$0] }
        let source = player ?? system
        Task {
            await operation(source)
            if source.lastCommandFailed, let provider = activeSource.provider {
                // Most likely a revoked Automation permission — re-probe now.
                probePermission(for: provider)
            }
            // Give the player a moment to apply the command before re-reading.
            try? await Task.sleep(for: .milliseconds(150))
            await refresh()
        }
    }

    // MARK: - Demo mode

    /// Swaps every real player for the scripted one. Player notifications
    /// keep arriving; each refresh simply reads the demo source instead.
    func enterDemo() {
        guard demoSource == nil else { return }
        demoSource = DemoMediaSource { [weak self] in self?.scheduleRefresh() }
        lastCountedKey = nil
        pinnedSource = nil
        Task { await refresh() }
    }

    func exitDemo() {
        guard let demoSource else { return }
        demoSource.stop()
        self.demoSource = nil
        lastCountedKey = nil
        apply(nil)
        availableSources = []
        activeSource = nil
        Task { await refresh() }
    }

    private func refreshDemo(_ demoSource: DemoMediaSource, generation: Int) async {
        let demo = MediaSourceKind(.spotify)
        if availableSources != [demo] { availableSources = [demo] }
        if activeSource != demo { activeSource = demo }
        let track = await demoSource.fetchTrack()
        guard generation == refreshGeneration else { return }
        apply(track)
    }

    // MARK: - Refresh

    /// Notification entry point. A single event tends to arrive as a burst
    /// (MediaRemote posts info/app/is-playing changes back to back, the
    /// player its own notification), so refreshes are coalesced.
    private func scheduleRefresh() {
        pendingRefresh?.cancel()
        pendingRefresh = Task { [weak self] in
            try? await Task.sleep(for: Self.refreshDebounce)
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    /// `select`, `command`, notifications and the fallback poll all call
    /// this, so passes can overlap. Rather than serialising them, each pass
    /// takes a generation number and bails out after every `await` once a
    /// newer pass has started — the newest request always wins and an older
    /// snapshot can never land on top of a newer one.
    private func refresh() async {
        refreshGeneration &+= 1
        let generation = refreshGeneration

        if let demoSource {
            await refreshDemo(demoSource, generation: generation)
            return
        }

        let systemTrack = await system.fetchTrack()
        guard generation == refreshGeneration else { return }
        let sources = await discoverSources()
        guard generation == refreshGeneration else { return }
        if sources != availableSources { availableSources = sources }
        let client = system.nowPlayingBundleID.map(MediaSourceKind.init(id:))
        resolveActiveSource(playing: systemTrack?.isPlaying == true ? client : nil)

        let ids = availableSources.map(\.id)
        if ids != lastLoggedSources {
            lastLoggedSources = ids
            log.info("""
            sources=[\(ids.joined(separator: ","), privacy: .public)] \
            active=\(self.activeSource?.id ?? "nil", privacy: .public) \
            systemClient=\(client?.id ?? "nil", privacy: .public)
            """)
        }

        guard let activeSource else {
            apply(nil)
            return
        }
        // MediaRemote's item, when the active source is the now-playing app.
        // It stands in for a player whose own state is unavailable
        // (permission pending, no notification yet).
        let shared = client == activeSource ? systemTrack : nil
        var newTrack = shared
        if let player = readablePlayer(for: activeSource) {
            let own = await player.fetchTrack()
            guard generation == refreshGeneration else { return }
            if var own {
                if let shared, shared.title == own.title {
                    // MediaRemote has the freshest sample for the now-playing
                    // app (it sees seeks the player's notification does not).
                    own.playback = shared.playback
                    own.isPlaying = shared.isPlaying
                } else if own.playback == nil {
                    own.playback = await player.fetchPlayback()
                    guard generation == refreshGeneration else { return }
                }
                newTrack = own
            }
        }
        apply(newTrack)
    }

    /// Every app publishing media state, plus running dedicated players that
    /// have not published anything yet, without the players that refused.
    private func discoverSources() async -> [MediaSourceKind] {
        let clients = await system.clients().map(MediaSourceKind.init(id:))
        let running = MusicProvider.allCases.filter(runningPlayers.contains).map { MediaSourceKind($0) }
        return (clients + running).reduce(into: []) { sources, kind in
            let isDenied = kind.provider.map { permissionCache[$0] == .denied } ?? false
            if !isDenied, !sources.contains(kind) { sources.append(kind) }
        }
    }

    /// Probes a player's Automation permission — on first sight of it
    /// (start-up scan or launch notification) and after a user command
    /// fails; never on a timer. Between probes the cached (or undetermined)
    /// status keeps the source visible.
    ///
    /// AEDeterminePermissionToAutomateTarget synchronously round-trips to
    /// the target app and hangs indefinitely when that app is not servicing
    /// Apple Events (observed with Spotify) — it must never run on the main
    /// thread, and a hung probe must not freeze the cache: after 60 s a new
    /// probe may start alongside it, and only the latest probe's answer is
    /// kept.
    private func probePermission(for provider: MusicProvider) {
        guard runningPlayers.contains(provider) else { return }
        let now = Date()
        if let started = permissionProbes[provider], now.timeIntervalSince(started) < Self.permissionProbeTimeout {
            return
        }
        permissionProbes[provider] = now
        Task { [weak self] in
            let status = await Self.permission(for: provider)
            guard let self, self.permissionProbes[provider] == now else { return }
            self.permissionProbes[provider] = nil
            self.remember(status, for: provider)
        }
    }

    private static func permission(for provider: MusicProvider, asking: Bool = false) async -> AutomationPermission.Status {
        await Task.detached {
            AutomationPermission.status(towardsBundleID: provider.bundleID, asking: asking)
        }.value
    }

    private func remember(_ status: AutomationPermission.Status, for provider: MusicProvider) {
        guard permissionCache[provider] != status else { return }
        permissionCache[provider] = status
        // The answer decides whether the source is listed at all.
        scheduleRefresh()
    }

    private func resolveActiveSource(playing: MediaSourceKind?) {
        if let pinned = pinnedSource, !availableSources.contains(pinned) {
            pinnedSource = nil
        }
        // Resolved locally and stored once — assigning the observable on
        // every refresh would invalidate views even when nothing changed.
        var resolved = activeSource.flatMap { availableSources.contains($0) ? $0 : nil }
        if let pinned = pinnedSource {
            resolved = pinned
        } else if resolved == nil {
            resolved = playing ?? availableSources.first
        } else if let playing, !(track?.isPlaying ?? false) {
            // No explicit pin, the current context is silent and something
            // else is playing — follow the sound.
            resolved = playing
        }
        if resolved != activeSource { activeSource = resolved }
    }

    private func apply(_ newTrack: MediaTrack?) {
        guard let newTrack else {
            if track != nil { track = nil }
            if artwork != nil { artwork = nil }
            if artworkAccent != nil { artworkAccent = nil }
            lastArtworkKey = nil
            return
        }
        let now = Date()
        // Same item, same state, progress within tolerance of what the
        // stored sample already predicts — keep the observable as is.
        let isKnown = track.map { current in
            current.isSameItem(as: newTrack)
                && abs(current.position(at: now) - newTrack.position(at: now)) < Self.positionDriftTolerance
        } ?? false
        if !isKnown, newTrack != track { track = newTrack }

        // A song counts as played once it is heard playing; pausing and
        // resuming it does not count again.
        let key = PlayHistoryEntry.key(title: newTrack.title, artist: newTrack.artist)
        if newTrack.isPlaying, key != lastCountedKey {
            lastCountedKey = key
            history.recordPlay(newTrack)
            if let artwork, newTrack.artworkKey == lastArtworkKey {
                history.attachArtwork(artwork, to: newTrack)
            }
        }

        guard newTrack.artworkKey != lastArtworkKey else { return }
        lastArtworkKey = newTrack.artworkKey
        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            guard let self else { return }
            let image = await self.loadArtwork(for: newTrack)
            guard !Task.isCancelled else { return }
            if image != nil || self.artwork != nil {
                self.artwork = image
                self.artworkAccent = image?.averageColor
            }
            if let image {
                self.history.attachArtwork(image, to: newTrack)
            } else {
                // Artwork often lands a beat after the metadata (the
                // player publishes it once loaded) — an empty result is
                // retried on the next event rather than never.
                self.lastArtworkKey = nil
            }
        }
    }

    /// The system item carries the artwork bytes whenever the player is the
    /// now-playing app — no osascript/temp file (Music) or download
    /// (Spotify) needed. Otherwise ask the player.
    private func loadArtwork(for track: MediaTrack) async -> NSImage? {
        if let demoSource { return await demoSource.fetchArtwork(for: track) }
        if system.nowPlayingBundleID == track.source.id, let image = await system.fetchArtwork(for: track) {
            return image
        }
        return await readablePlayer(for: track.source)?.fetchArtwork(for: track)
    }
}

// MARK: - Providers

/// The provider chooser: which music apps exist, launching one and asking
/// for Automation on the user's behalf.
extension MediaCenter {
    /// A dedicated music app is among the sources — something the buttons
    /// can drive even while it is silent.
    var hasProviderSource: Bool {
        availableSources.contains { $0.provider != nil }
    }

    func status(of provider: MusicProvider) -> MusicProviderStatus {
        .of(
            installed: provider.appURL != nil,
            running: runningPlayers.contains(provider),
            automationDenied: permissionCache[provider] == .denied
        )
    }

    /// Players a history entry may be replayed in: installed and not
    /// refused. Running is not required — replay launches the player.
    var replayableSourceIDs: Set<String> {
        let providers = MusicProvider.allCases.filter {
            demoSource != nil || [.notRunning, .ready].contains(status(of: $0))
        }
        return Set(providers.map(\.bundleID))
    }

    /// The provider chooser's action: get a missing app, send a refused one
    /// to System Settings, otherwise start it in the background, make it
    /// the controlled source and ask for Automation if not asked yet.
    func connect(_ provider: MusicProvider) {
        switch status(of: provider) {
        case .notInstalled:
            if let url = provider.downloadURL { NSWorkspace.shared.open(url) }
        case .needsPermission:
            NSWorkspace.shared.openPrivacyPane("Automation")
        case .notRunning, .ready:
            Task {
                guard await launch(provider) else { return }
                select(MediaSourceKind(provider))
                requestPermission(for: provider)
            }
        }
    }

    /// Opens the player without taking focus. True once it is running.
    private func launch(_ provider: MusicProvider) async -> Bool {
        if runningPlayers.contains(provider) { return true }
        guard let url = provider.appURL else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        } catch {
            log.error("launch \(provider.bundleID, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
        // The launch notification may land later; the source is listed now.
        if !runningPlayers.contains(provider) { playerDidLaunch(provider) }
        return true
    }

    /// Raises the Automation consent dialog once the user picked the
    /// provider.
    private func requestPermission(for provider: MusicProvider) {
        guard permissionCache[provider] != .granted else { return }
        Task { [weak self] in
            // The consent dialog belongs above the widget. The call may hang
            // (see `probePermission`); the yield's timeout covers that.
            let status = await PanelHold.shared.yielding { await Self.permission(for: provider, asking: true) }
            self?.remember(status, for: provider)
        }
    }
}

extension MusicProvider {
    init?(app: NSRunningApplication) {
        guard let bundleID = app.bundleIdentifier else { return nil }
        self.init(bundleID: bundleID)
    }

    /// Where the app is installed.
    var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
}

extension NSImage {
    /// Mean of the raw pixel values. Core Image has a filter for it, but
    /// then keeps a Metal device and its caches in memory for good.
    var averageColor: Color? {
        guard let image = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let side = 64
        let own = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(
            data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: own ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        let mean = (0..<3).map { channel in
            let sum = stride(from: channel, to: pixels.count, by: 4).reduce(0) { $0 + Int(pixels[$1]) }
            return Double(sum) / Double(side * side * 255)
        }
        return Color(red: mean[0], green: mean[1], blue: mean[2])
    }
}
