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
    private(set) var isDemo = false
    @ObservationIgnored private var demoSource: DemoMediaSource?

    /// Songs heard on this Mac — "recently played" and "on repeat".
    @ObservationIgnored let history = PlayHistory()
    /// Title and artist of the song last counted as a play.
    @ObservationIgnored private var lastCountedKey: String?

    @ObservationIgnored private let spotify = SpotifySource()
    @ObservationIgnored private let music = MusicSource()
    @ObservationIgnored private let system = SystemNowPlayingSource()
    /// Slow safety-net poll, only when MediaRemote notifications are
    /// unavailable.
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    /// Debounce for notification bursts (a track change fires several).
    @ObservationIgnored private var pendingRefresh: Task<Void, Never>?
    @ObservationIgnored private var artworkTask: Task<Void, Never>?
    @ObservationIgnored private var lastArtworkKey: String?
    /// Explicit user choice — auto-follow never overrides it while the
    /// source stays available.
    @ObservationIgnored private var pinnedSource: MediaSourceKind?
    /// Bundle ID of the app MediaRemote currently reports as now-playing.
    @ObservationIgnored private var activeClientBundleID: String?
    /// The MediaRemote item from the latest refresh — lends timing and
    /// artwork bytes to a dedicated player that is the now-playing app.
    @ObservationIgnored private var systemTrack: MediaTrack?
    /// Dedicated players currently running, kept current by NSWorkspace
    /// launch/quit notifications instead of a scan per refresh. Observed:
    /// the provider chooser shows it, and it changes rarely.
    private var runningPlayers: Set<String> = []
    @ObservationIgnored private let log = Logger(subsystem: "com.dk2la.pocket", category: "media")
    @ObservationIgnored private var lastLoggedSources: [String] = []
    /// Last known automation-permission statuses, refreshed off-thread.
    /// Observed for the provider chooser; written only on real changes.
    private var permissionCache: [String: AutomationPermission.Status] = [:]
    /// Per player: when its latest probe started. Drives the 60 s "stop
    /// waiting on a hung probe" rule; cleared when the player quits so a
    /// relaunch is probed at once.
    @ObservationIgnored private var permissionProbeStarted: [String: Date] = [:]
    /// Players whose latest probe has not returned yet.
    @ObservationIgnored private var permissionProbesInFlight: Set<String> = []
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

    nonisolated private static let playerBundleIDs: Set<String> = [SpotifySource.bundleID, MusicSource.bundleID]

    init() {
        let onChange: @MainActor () -> Void = { [weak self] in self?.scheduleRefresh() }
        spotify.startObserving(onChange)
        music.startObserving(onChange)
        if !system.startObserving(onChange) {
            // No change notifications — the old poll, at a lazy cadence.
            pollTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: MediaCenter.fallbackPollInterval)
                    await self?.refresh()
                }
            }
        }

        // One scan at start-up; launch/quit notifications keep it current.
        runningPlayers = Self.playerBundleIDs.intersection(
            NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        )
        for bundleID in runningPlayers { probePermission(for: bundleID) }
        observeWorkspace()

        Task { await refresh() }
    }

    private func observeWorkspace() {
        let names = [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification]
        for name in names {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                // Extract the plain values before hopping: the notification
                // itself is not Sendable.
                let bundleID = Self.playerBundleID(in: note)
                let launched = note.name == NSWorkspace.didLaunchApplicationNotification
                MainActor.assumeIsolated {
                    guard let self, let bundleID else { return }
                    if launched { self.playerDidLaunch(bundleID) } else { self.playerDidTerminate(bundleID) }
                }
            }
        }
    }

    /// Bundle ID from a workspace launch/quit notification, if it concerns
    /// one of the dedicated players.
    nonisolated private static func playerBundleID(in note: Notification) -> String? {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let bundleID = app.bundleIdentifier, playerBundleIDs.contains(bundleID)
        else { return nil }
        return bundleID
    }

    private func playerDidLaunch(_ bundleID: String) {
        runningPlayers.insert(bundleID)
        probePermission(for: bundleID)
        scheduleRefresh()
    }

    private func playerDidTerminate(_ bundleID: String) {
        runningPlayers.remove(bundleID)
        permissionProbeStarted[bundleID] = nil
        permissionProbesInFlight.remove(bundleID)
        switch MediaSourceKind(bundleID: bundleID) {
        case .spotify: spotify.forget()
        case .appleMusic: music.forget()
        case .client: break
        }
        scheduleRefresh()
    }

    func allowPlayerScripts() {
        guard !playerScriptsAllowed else { return }
        playerScriptsAllowed = true
        scheduleRefresh()
    }

    /// Passive reads of a dedicated player go through AppleScript only once
    /// allowed, or when Automation was granted already (nothing to prompt).
    private func mayScript(_ kind: MediaSourceKind) -> Bool {
        switch kind {
        case .spotify, .appleMusic: playerScriptsAllowed || permissionCache[kind.id] == .granted
        case .client: true
        }
    }

    func select(_ kind: MediaSourceKind) {
        pinnedSource = kind
        if activeSource != kind { activeSource = kind }
        Task { await refresh() }
    }

    func label(for kind: MediaSourceKind) -> String {
        switch kind {
        case .spotify: "Spotify"
        case .appleMusic: "Music"
        case .client(let bundleID): NowPlayingClients.displayName(for: bundleID)
        }
    }

    /// Whether transport commands can reach a context right now. MediaRemote
    /// only accepts commands for the active now-playing app, so inactive
    /// browser contexts are read-only until they start playing again.
    func canControl(_ kind: MediaSourceKind) -> Bool {
        switch kind {
        case .spotify, .appleMusic: true
        case .client(let bundleID): bundleID == activeClientBundleID
        }
    }

    var canControlActive: Bool {
        activeSource.map(canControl) ?? false
    }

    var supportsLike: Bool {
        activeSource == .appleMusic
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
        guard let playID = entry.playID, let provider = MusicProvider(bundleID: entry.sourceID) else { return }
        let kind = entry.source
        Task {
            let wasRunning = runningPlayers.contains(provider.bundleID)
            guard await launch(provider) else { return }
            // A player that has just started takes a moment before it
            // accepts Apple Events — retry for a few seconds.
            for attempt in 0..<(wasRunning ? 1 : 5) {
                if attempt > 0 { try? await Task.sleep(for: .seconds(1)) }
                if await play(playID, in: kind) { break }
            }
            select(kind)
        }
    }

    /// Whether the play command reached the player.
    private func play(_ playID: String, in kind: MediaSourceKind) async -> Bool {
        switch kind {
        case .spotify:
            await spotify.play(uri: playID)
            return !spotify.lastCommandFailed
        case .appleMusic:
            await music.play(persistentID: playID)
            return !music.lastCommandFailed
        case .client:
            return true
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
        let source = source(for: activeSource)
        Task {
            await operation(source)
            if source.lastCommandFailed {
                // Most likely a revoked Automation permission — re-probe now.
                probePermission(for: activeSource.id)
            }
            // Give the player a moment to apply the command before re-reading.
            try? await Task.sleep(for: .milliseconds(150))
            await refresh()
        }
    }

    // MARK: - Refresh

    private func source(for kind: MediaSourceKind) -> any MediaSource {
        if let demoSource { return demoSource }
        return switch kind {
        case .spotify: spotify
        case .appleMusic: music
        case .client: system
        }
    }

    // MARK: - Demo mode

    /// Swaps every real player for the scripted one. Player notifications
    /// keep arriving; each refresh simply reads the demo source instead.
    func enterDemo() {
        guard !isDemo else { return }
        isDemo = true
        let source = DemoMediaSource()
        source.onChange = { [weak self] in self?.scheduleRefresh() }
        demoSource = source
        let demo = DemoMediaSource.demoHistory()
        history.enterDemo(entries: demo.entries, covers: demo.covers)
        lastCountedKey = nil
        pinnedSource = nil
        Task { await refresh() }
    }

    func exitDemo() {
        guard isDemo else { return }
        isDemo = false
        demoSource?.stop()
        demoSource = nil
        history.exitDemo()
        lastCountedKey = nil
        apply(nil)
        availableSources = []
        activeSource = nil
        Task { await refresh() }
    }

    private func refreshDemo(generation: Int) async {
        guard let demoSource else { return }
        if availableSources != [.spotify] { availableSources = [.spotify] }
        if activeSource != .spotify { activeSource = .spotify }
        let track = await demoSource.fetchTrack()
        guard generation == refreshGeneration else { return }
        apply(track)
    }

    /// Notification entry point. A single event tends to arrive as a burst
    /// (MediaRemote posts info/app/is-playing changes back to back, the
    /// player its own notification), so refreshes are coalesced.
    private func scheduleRefresh() {
        pendingRefresh?.cancel()
        pendingRefresh = Task { [weak self] in
            try? await Task.sleep(for: MediaCenter.refreshDebounce)
            guard !Task.isCancelled, let self else { return }
            await self.refresh()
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

        if isDemo {
            await refreshDemo(generation: generation)
            return
        }

        let systemTrack = await system.fetchTrack()
        guard generation == refreshGeneration else { return }
        self.systemTrack = systemTrack
        activeClientBundleID = system.nowPlayingBundleID

        let sources = await discoverSources()
        guard generation == refreshGeneration else { return }
        if sources != availableSources { availableSources = sources }
        resolveActiveSource(systemIsPlaying: systemTrack?.isPlaying ?? false)

        let ids = availableSources.map(\.id)
        if ids != lastLoggedSources {
            lastLoggedSources = ids
            log.info("""
            sources=[\(ids.joined(separator: ","), privacy: .public)] \
            active=\(self.activeSource?.id ?? "nil", privacy: .public) \
            systemClient=\(self.activeClientBundleID ?? "nil", privacy: .public)
            """)
        }

        guard let activeSource else {
            apply(nil)
            return
        }

        var newTrack: MediaTrack?
        switch activeSource {
        case .spotify, .appleMusic:
            guard mayScript(activeSource) else {
                newTrack = activeClientBundleID == activeSource.id ? systemTrack : nil
                break
            }
            let source = source(for: activeSource)
            // The player's own notification may be unavailable (permission
            // pending, no notification yet) — fall back to system data when
            // this player is the active one.
            newTrack = await source.fetchTrack()
                ?? (activeClientBundleID == activeSource.id ? systemTrack : nil)
            guard generation == refreshGeneration else { return }
            if var track = newTrack {
                if let systemTrack, activeClientBundleID == activeSource.id, systemTrack.title == track.title {
                    // MediaRemote has the freshest sample for the now-playing
                    // app (it sees seeks the player's notification does not).
                    track.playback = systemTrack.playback
                    track.isPlaying = systemTrack.isPlaying
                } else if track.playback == nil {
                    track.playback = await source.fetchPlayback()
                    guard generation == refreshGeneration else { return }
                }
                newTrack = track
            }
        case .client(let bundleID):
            newTrack = bundleID == activeClientBundleID ? systemTrack : nil
        }
        apply(newTrack.map { track in
            var track = track
            track.source = activeSource
            return track
        })
    }

    /// Every app publishing media state, plus running dedicated players that
    /// have not published anything yet.
    private func discoverSources() async -> [MediaSourceKind] {
        var sources: [MediaSourceKind] = []
        for bundleID in await NowPlayingClients.bundleIDs() {
            let kind = MediaSourceKind(bundleID: bundleID)
            if !sources.contains(kind) { sources.append(kind) }
        }
        if runningPlayers.contains(SpotifySource.bundleID), !sources.contains(.spotify) {
            sources.append(.spotify)
        }
        if runningPlayers.contains(MusicSource.bundleID), !sources.contains(.appleMusic) {
            sources.append(.appleMusic)
        }
        // Only the dedicated players are ever probed, so a client never
        // has an entry and always passes.
        return sources.filter { permissionCache[$0.id] != .denied }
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
    private func probePermission(for bundleID: String) {
        guard Self.playerBundleIDs.contains(bundleID), runningPlayers.contains(bundleID) else { return }
        let now = Date()
        if permissionProbesInFlight.contains(bundleID), let started = permissionProbeStarted[bundleID],
           now.timeIntervalSince(started) < Self.permissionProbeTimeout {
            return
        }
        permissionProbeStarted[bundleID] = now
        permissionProbesInFlight.insert(bundleID)
        Task { [weak self] in
            let status = await Task.detached {
                AutomationPermission.status(towardsBundleID: bundleID)
            }.value
            guard let self, self.permissionProbeStarted[bundleID] == now else { return }
            self.permissionProbesInFlight.remove(bundleID)
            if self.permissionCache[bundleID] != status {
                self.permissionCache[bundleID] = status
                // The answer decides whether the source is listed at all.
                self.scheduleRefresh()
            }
        }
    }

    private func resolveActiveSource(systemIsPlaying: Bool) {
        let playingKind: MediaSourceKind? = if systemIsPlaying, let bundleID = activeClientBundleID {
            MediaSourceKind(bundleID: bundleID)
        } else {
            nil
        }

        if let pinned = pinnedSource, !availableSources.contains(pinned) {
            pinnedSource = nil
        }
        // Resolved locally and stored once — assigning the observable on
        // every refresh would invalidate views even when nothing changed.
        var resolved = activeSource
        if let active = resolved, !availableSources.contains(active) {
            resolved = nil
        }

        if let pinned = pinnedSource {
            resolved = pinned
        } else if resolved == nil {
            resolved = playingKind ?? availableSources.first
        } else if let playingKind, playingKind != resolved, !(track?.isPlaying ?? false) {
            // No explicit pin, the current context is silent and something
            // else is playing — follow the sound.
            resolved = playingKind
        }
        if resolved != activeSource { activeSource = resolved }
    }

    private func apply(_ newTrack: MediaTrack?) {
        let now = Date()
        if let newTrack, let current = track, current.isSameItem(as: newTrack),
           abs(current.position(at: now) - newTrack.position(at: now)) < Self.positionDriftTolerance {
            // Same item, same state, progress within tolerance of what the
            // stored sample already predicts — keep the observable as is.
        } else if newTrack != track {
            track = newTrack
        }

        if let newTrack, newTrack.isPlaying {
            // A song counts as played once it is heard playing; pausing and
            // resuming it does not count again.
            let key = PlayHistoryEntry.key(title: newTrack.title, artist: newTrack.artist)
            if key != lastCountedKey {
                lastCountedKey = key
                history.recordPlay(newTrack)
                if let artwork, newTrack.artworkKey == lastArtworkKey {
                    history.attachArtwork(artwork, to: newTrack)
                }
            }
        }

        if let newTrack {
            if newTrack.artworkKey != lastArtworkKey {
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
                    }
                    // Artwork often lands a beat after the metadata (the
                    // player publishes it once loaded) — an empty result is
                    // retried on the next event rather than never.
                    if image == nil { self.lastArtworkKey = nil }
                }
            }
        } else {
            if artwork != nil { artwork = nil }
            if artworkAccent != nil { artworkAccent = nil }
            lastArtworkKey = nil
        }
    }

    /// The system item carries the artwork bytes whenever the player is the
    /// now-playing app — no osascript/temp file (Music) or download
    /// (Spotify) needed. Otherwise ask the source.
    private func loadArtwork(for track: MediaTrack) async -> NSImage? {
        if let demoSource {
            return await demoSource.fetchArtwork(for: track)
        }
        if activeClientBundleID == track.source.id, system.lastTitle == track.title,
           let image = await system.fetchArtwork(for: track) {
            return image
        }
        guard mayScript(track.source) else { return nil }
        return await source(for: track.source).fetchArtwork(for: track)
    }
}

// MARK: - Providers

/// The provider chooser: which music apps exist, launching one and asking
/// for Automation on the user's behalf.
extension MediaCenter {
    /// A dedicated music app is among the sources — something the buttons
    /// can drive even while it is silent.
    var hasProviderSource: Bool {
        availableSources.contains { MusicProvider(bundleID: $0.id) != nil }
    }

    func status(of provider: MusicProvider) -> MusicProviderStatus {
        .of(
            installed: NSWorkspace.shared.urlForApplication(withBundleIdentifier: provider.bundleID) != nil,
            running: runningPlayers.contains(provider.bundleID),
            automationDenied: permissionCache[provider.bundleID] == .denied
        )
    }

    /// Players a history entry may be replayed in: installed and not
    /// refused. Running is not required — replay launches the player.
    var replayableSourceIDs: Set<String> {
        let providers = MusicProvider.allCases.filter { provider in
            if isDemo { return true }
            let status = status(of: provider)
            return status != .notInstalled && status != .needsPermission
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
                select(MediaSourceKind(bundleID: provider.bundleID))
                requestPermission(for: provider)
            }
        }
    }

    /// Opens the player without taking focus. True once it is running.
    private func launch(_ provider: MusicProvider) async -> Bool {
        let bundleID = provider.bundleID
        if runningPlayers.contains(bundleID) { return true }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        } catch {
            log.error("launch \(bundleID, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
        // The launch notification may land later; the source is listed now.
        if !runningPlayers.contains(bundleID) { playerDidLaunch(bundleID) }
        return true
    }

    /// Raises the Automation consent dialog once the user picked the
    /// provider. Off the main thread: the check round-trips to the player
    /// and can hang (see `probePermission`).
    private func requestPermission(for provider: MusicProvider) {
        let bundleID = provider.bundleID
        guard permissionCache[bundleID] != .granted else { return }
        Task { [weak self] in
            // The consent dialog belongs above the widget. The call may hang
            // (see `probePermission`); the yield's timeout covers that.
            let status = await PanelHold.shared.yielding {
                await Task.detached {
                    AutomationPermission.request(towardsBundleID: bundleID)
                }.value
            }
            guard let self, self.permissionCache[bundleID] != status else { return }
            self.permissionCache[bundleID] = status
            self.scheduleRefresh()
        }
    }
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
