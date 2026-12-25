import AppKit

/// A player that exists only in demo mode: a short playlist with drawn
/// artwork, real transport (play/pause/next/seek) and a clock that moves
/// to the next track when one ends. Presents itself as Spotify so the
/// module shows a familiar label.
@MainActor
final class DemoMediaSource: MediaSource {
    private struct Item {
        let title: String
        let artist: String
        let duration: TimeInterval
        /// Hex, both ends of the cover's gradient.
        let colors: (Int, Int)

        /// A gradient cover with a soft disc — enough for the accent ring and
        /// the average-colour glow, with no bundled assets.
        var artwork: NSImage {
            NSImage(size: NSSize(width: 300, height: 300), flipped: false) { rect in
                NSGradient(starting: Self.color(colors.0), ending: Self.color(colors.1))?.draw(in: rect, angle: 35)
                NSColor.white.withAlphaComponent(0.18).setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 70, dy: 70)).fill()
                NSColor.black.withAlphaComponent(0.35).setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 136, dy: 136)).fill()
                return true
            }
        }

        private static func color(_ hex: Int) -> NSColor {
            let parts = [16, 8, 0].map { CGFloat(hex >> $0 & 0xFF) / 255 }
            return NSColor(red: parts[0], green: parts[1], blue: parts[2], alpha: 1)
        }
    }

    private static let playlist = [
        Item(title: "Golden Hour", artist: "Nova Lane", duration: 214, colors: (0x296BF2, 0x9E33D9)),
        Item(title: "Slow Motion", artist: "The Marlowes", duration: 187, colors: (0xF27333, 0xE62666)),
        Item(title: "Night Drive", artist: "Keira Solis", duration: 256, colors: (0x1AB38C, 0x0D4D73)),
        Item(title: "Weekend Radio", artist: "Lido Club", duration: 201, colors: (0xFACC40, 0xD9591A)),
    ]

    /// A lived-in history: the playlist plus a few songs from "earlier",
    /// with play counts that make one of them "on repeat".
    let history: PlayHistory = {
        let songs = playlist.dropFirst() + [
            Item(title: "Paper Planes", artist: "Juno Ray", duration: 199, colors: (0x333340, 0xD9D9CC)),
            Item(title: "Blue Static", artist: "Harbor Lights", duration: 233, colors: (0x0D4099, 0x4DCCF2)),
        ]
        var covers: [String: NSImage] = [:]
        let entries = zip(songs, [3, 12, 5, 2, 7]).enumerated().map { index, song in
            let key = PlayHistoryEntry.key(title: song.0.title, artist: song.0.artist)
            covers[key] = song.0.artwork
            return PlayHistoryEntry(
                id: key, title: song.0.title, artist: song.0.artist, sourceID: MusicProvider.spotify.bundleID,
                playID: "demo", playCount: song.1,
                lastPlayed: Date().addingTimeInterval(-Double(index + 1) * 1_800), artworkFile: nil
            )
        }
        return PlayHistory(demo: entries, covers: covers)
    }()

    private var index = 0
    private var isPlaying = true
    /// Position at `sampledAt`; the current position is derived from it.
    private var elapsed: TimeInterval = 48
    private var sampledAt = Date()
    private var advanceTask: Task<Void, Never>?
    /// Fired when the track changes on its own (end of track).
    private let onChange: @MainActor () -> Void

    init(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        scheduleAdvance()
    }

    func stop() {
        advanceTask?.cancel()
    }

    private var current: Item { Self.playlist[index] }

    private var position: TimeInterval {
        let raw = isPlaying ? elapsed + Date().timeIntervalSince(sampledAt) : elapsed
        return min(max(0, raw), current.duration)
    }

    private func setPosition(_ seconds: TimeInterval) {
        elapsed = min(max(0, seconds), current.duration)
        sampledAt = Date()
        scheduleAdvance()
    }

    /// Sleeps until the current track ends, then moves on.
    private func scheduleAdvance() {
        advanceTask?.cancel()
        guard isPlaying else { return }
        let remaining = current.duration - position
        advanceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0.2, remaining)))
            guard !Task.isCancelled, let self else { return }
            self.step(by: 1)
            self.onChange()
        }
    }

    private func step(by delta: Int) {
        index = (index + delta + Self.playlist.count) % Self.playlist.count
        setPosition(0)
    }

    // MARK: - MediaSource

    func fetchTrack() async -> MediaTrack? {
        MediaTrack(
            source: MediaSourceKind(.spotify),
            title: current.title,
            artist: current.artist,
            duration: current.duration,
            playback: MediaPlayback(elapsed: position, timestamp: Date(), rate: isPlaying ? 1 : 0),
            isPlaying: isPlaying,
            artworkKey: "demo:" + current.title
        )
    }

    func fetchArtwork(for track: MediaTrack) async -> NSImage? {
        Self.playlist.first { $0.title == track.title }?.artwork
    }

    func togglePlayPause() async {
        let now = position
        isPlaying.toggle()
        setPosition(now)
    }

    func next() async { step(by: 1) }

    func previous() async {
        // Like a real player: early in the track, go back; otherwise restart.
        if position < 4 { step(by: -1) } else { setPosition(0) }
    }

    func seek(to seconds: Double) async { setPosition(seconds) }

    /// Jumps to a playlist item by title (replay from history).
    func play(title: String) {
        guard let target = Self.playlist.firstIndex(where: { $0.title == title }) else { return }
        index = target
        isPlaying = true
        setPosition(0)
    }
}
