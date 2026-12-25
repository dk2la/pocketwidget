import AppKit

/// Spotify. Its notification lacks only the artwork URL, which takes one
/// script call per track.
final class SpotifySource: ScriptedPlayer {
    private var artworkURLs: [String: String] = [:]
    private static let artworkCacheLimit = 64

    init() {
        super.init(
            .spotify, notifications: ["com.spotify.client.PlaybackStateChanged"],
            durationField: "(duration of t) / 1000", idField: "id of t"
        )
    }

    /// Payload keys: "Track ID", "Duration" (ms), "Playback Position" (s).
    override func complete(_ state: inout State, from info: PlayerInfoPayload) {
        state.id = info.strings["Track ID"]
        state.duration = (info.numbers["Duration"]?.doubleValue ?? 0) / 1000
        state.playback = MediaPlayback(
            elapsed: info.numbers["Playback Position"]?.doubleValue ?? 0, timestamp: Date(), rate: state.isPlaying ? 1 : 0
        )
    }

    override func fetchTrack() async -> MediaTrack? {
        guard var track = await super.fetchTrack() else { return nil }
        guard let id = track.playID else { return track }
        if let url = await artworkURL(for: id) { track.artworkKey = url }
        if !id.hasPrefix("spotify:") { track.playID = nil }
        return track
    }

    /// Remembered per track, so a refresh never forks for a known item.
    private func artworkURL(for id: String) async -> String? {
        if let known = artworkURLs[id] { return known }
        let output = await tell("""
        set t to current track
        return id of t & "|~|" & artwork url of t
        """)
        let parts = output?.components(separatedBy: "|~|") ?? []
        // The player may have moved on while the script ran — only trust an
        // answer that names the track we asked about.
        guard parts.count >= 2, parts[0] == id, !parts[1].isEmpty else { return nil }
        if artworkURLs.count >= Self.artworkCacheLimit { artworkURLs.removeAll() }
        artworkURLs[id] = parts[1]
        return parts[1]
    }

    override func fetchArtwork(for track: MediaTrack) async -> NSImage? {
        guard let url = URL(string: track.artworkKey), url.scheme?.hasPrefix("http") == true,
              let (data, _) = try? await URLSession.shared.data(from: url)
        else { return nil }
        return await .artwork(from: data)
    }

    override func play(_ id: String) async {
        guard id.hasPrefix("spotify:"), !id.contains("\"") else { return }
        await command("play track \"\(id)\"")
    }

    override func seek(to seconds: Double) async {
        await super.seek(to: seconds)
        // Spotify does not announce seeks — move the cached sample so the
        // follow-up refresh does not snap the knob back.
        if !lastCommandFailed {
            state?.playback?.elapsed = seconds
            state?.playback?.timestamp = Date()
        }
    }
}
