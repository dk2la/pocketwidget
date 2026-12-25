import AppKit
import ImageIO

/// A controllable playback context (a dedicated player app or the system
/// now-playing item).
@MainActor
protocol MediaSource: AnyObject {
    /// Whether the most recent transport command failed to reach the player.
    /// Only the AppleScript sources can tell (a failed `osascript` usually
    /// means a denied Automation permission); MediaRemote has no feedback
    /// channel, so the default never reports a failure.
    var lastCommandFailed: Bool { get }
    /// Current item from whatever the source already knows (a cached
    /// notification payload, the MediaRemote item). Must not poll the
    /// player for progress — `playback` may come back `nil`.
    func fetchTrack() async -> MediaTrack?
    /// Asks the player where playback stands. Only called when `fetchTrack`
    /// returned no timing and the system item cannot supply it.
    func fetchPlayback() async -> MediaPlayback?
    func fetchArtwork(for track: MediaTrack) async -> NSImage?
    func togglePlayPause() async
    func next() async
    func previous() async
    func like() async
    /// Jump playback to an absolute position.
    func seek(to seconds: Double) async
}

extension MediaSource {
    var lastCommandFailed: Bool { false }
    func fetchPlayback() async -> MediaPlayback? { nil }
    func like() async {}
}

extension NSImage {
    /// Decoded no larger than it is drawn: a player may hand out a cover of
    /// 3000 × 3000, which is 36 MB of pixels. `side` is what the shorter
    /// side has to fill, in pixels.
    convenience init?(cover data: Data, side: CGFloat) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = info[kCGImagePropertyPixelHeight] as? CGFloat, min(width, height) > 0,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: (side * max(width, height) / min(width, height)).rounded(.up),
              ] as CFDictionary)
        else { return nil }
        self.init(cgImage: image, size: .zero)
    }

    /// The player card's cover: 200 pt at 2x, a touch larger under the
    /// pointer. Decoded off the main thread.
    static func artwork(from data: Data) async -> NSImage? {
        await Task.detached(priority: .userInitiated) { NSImage(cover: data, side: 410) }.value
    }
}

/// A music app read through its own notifications and driven by AppleScript.
/// It posts what it plays on every play, pause and track change; a script
/// only asks for what the notification lacks, and once for the whole state
/// of a player that was already running before we subscribed.
@MainActor
class ScriptedPlayer: MediaSource {
    struct State {
        /// The player's own handle on the song.
        var id: String?
        var title: String
        var artist: String
        var duration: TimeInterval
        var isPlaying: Bool
        var playback: MediaPlayback?
    }

    /// `nil` until the first notification or script read.
    final var state: State?
    final private(set) var lastCommandFailed = false
    /// The player said "Stopped", or the script read failed (permission
    /// pending or denied): do not fork again until a notification or a
    /// relaunch gives a reason to.
    private var skipsScriptRead = false

    private let provider: MusicProvider
    private let notifications: [String]
    private let durationField: String
    private let idField: String
    private static let separator = "|~|"

    /// `durationField` is an AppleScript expression in seconds, `idField`
    /// one for `State.id`, both about `t`, the current track.
    init(_ provider: MusicProvider, notifications: [String], durationField: String, idField: String) {
        self.provider = provider
        self.notifications = notifications
        self.durationField = durationField
        self.idField = idField
    }

    // MARK: - Notifications

    /// `handler` runs on the main actor after each payload has been absorbed.
    final func startObserving(_ handler: @escaping @MainActor () -> Void) {
        for name in notifications {
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(name), object: nil, queue: .main
            ) { [weak self] note in
                let payload = PlayerInfoPayload(note.userInfo)
                MainActor.assumeIsolated {
                    self?.absorb(payload)
                    handler()
                }
            }
        }
    }

    /// Payload keys both players share: "Name", "Artist", "Player State"
    /// ("Playing"/"Paused"/"Stopped").
    private func absorb(_ info: PlayerInfoPayload) {
        let playerState = info.strings["Player State"]
        guard playerState != "Stopped", let title = info.strings["Name"] else {
            state = nil
            skipsScriptRead = true
            return
        }
        skipsScriptRead = false
        var new = State(
            title: title, artist: info.strings["Artist"] ?? "", duration: 0, isPlaying: playerState == "Playing"
        )
        complete(&new, from: info)
        state = new
    }

    /// Fills in what each player names its own way: id, duration, position.
    func complete(_ state: inout State, from info: PlayerInfoPayload) {}

    /// Player quit — forget its state so nothing stale is reported and a
    /// relaunch starts from a fresh script read.
    final func forget() {
        state = nil
        skipsScriptRead = false
    }

    // MARK: - Reading

    func fetchTrack() async -> MediaTrack? {
        if state == nil, !skipsScriptRead {
            await readState()
        }
        guard let state else { return nil }
        return MediaTrack(
            source: MediaSourceKind(provider),
            title: state.title,
            artist: state.artist,
            duration: state.duration,
            playback: state.playback,
            isPlaying: state.isPlaying,
            artworkKey: state.id ?? "\(state.title)-\(state.artist)",
            playID: state.id
        )
    }

    func fetchPlayback() async -> MediaPlayback? { state?.playback }
    func fetchArtwork(for track: MediaTrack) async -> NSImage? { nil }

    private func readState() async {
        let fields = ["name of t", "artist of t", durationField, "player position", "(player state as text)", idField]
        let output = await tell("""
        if player state is stopped then return "stopped"
        set t to current track
        return \(fields.joined(separator: " & \"\(Self.separator)\" & "))
        """)
        guard let output, output != "stopped" else {
            skipsScriptRead = true
            return
        }
        let parts = output.components(separatedBy: Self.separator)
        guard parts.count >= fields.count else { return }
        let isPlaying = parts[4] == "playing"
        state = State(
            id: parts[5].isEmpty ? nil : parts[5],
            title: parts[0],
            artist: parts[1],
            duration: Self.number(parts[2]) ?? 0,
            isPlaying: isPlaying,
            playback: MediaPlayback(elapsed: Self.number(parts[3]) ?? 0, timestamp: Date(), rate: isPlaying ? 1 : 0)
        )
    }

    /// AppleScript writes numbers with the system's decimal separator.
    static func number(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: "."))
    }

    // MARK: - Commands

    /// Runs `body` in the player if it is running — a bare `tell` would
    /// launch a quit one.
    final func tell(_ body: String) async -> String? {
        await AppleScriptRunner.run("""
        if application id "\(provider.bundleID)" is running then
        	tell application id "\(provider.bundleID)"
        		\(body)
        	end tell
        end if
        """)
    }

    /// The trailing `return "ok"` tells a silent success apart from a
    /// failure (osascript prints nothing to stdout in either case).
    func command(_ body: String) async {
        lastCommandFailed = await tell(body + "\nreturn \"ok\"") != "ok"
    }

    final func togglePlayPause() async { await command("playpause") }
    final func next() async { await command("next track") }
    final func previous() async { await command("previous track") }
    func seek(to seconds: Double) async { await command("set player position to \(Int(seconds))") }
    func like() async {}
    /// Starts the song that `MediaTrack.playID` came from.
    func play(_ id: String) async {}
}
