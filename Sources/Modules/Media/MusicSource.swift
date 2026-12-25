import AppKit

/// Apple Music. Its notification has no playback position, so progress is
/// borrowed from the system item (MediaRemote) whenever Music is the
/// now-playing app and read through one AppleScript call otherwise — kept
/// until the next notification or command, which may have moved it.
final class MusicSource: ScriptedPlayer {
    init() {
        super.init(
            // Older builds still post under the iTunes name.
            .appleMusic, notifications: ["com.apple.Music.playerInfo", "com.apple.iTunes.playerInfo"],
            durationField: "duration of t", idField: "persistent ID of t"
        )
    }

    /// Payload keys: "PersistentID", "Total Time" (ms).
    override func complete(_ state: inout State, from info: PlayerInfoPayload) {
        // Same 16-digit hex form AppleScript's `persistent ID` uses, so
        // the artwork key does not flip between the two data paths.
        state.id = info.numbers["PersistentID"].map { String(format: "%016llX", $0.uint64Value) }
        state.duration = (info.numbers["Total Time"]?.doubleValue ?? 0) / 1000
    }

    override func fetchPlayback() async -> MediaPlayback? {
        if let playback = state?.playback { return playback }
        let output = await tell("""
        if player state is stopped then return "stopped"
        return (player position as text) & "|~|" & (player state as text)
        """)
        let parts = output?.components(separatedBy: "|~|") ?? []
        guard parts.count >= 2, let position = Self.number(parts[0]) else { return nil }
        let playback = MediaPlayback(elapsed: position, timestamp: Date(), rate: parts[1] == "playing" ? 1 : 0)
        state?.playback = playback
        return playback
    }

    /// Music has no artwork URL — AppleScript writes the raw image bytes to a
    /// temp file (printing ~1 MB as a «data tdta…» literal through the pipe
    /// was far slower), which we read back and delete.
    override func fetchArtwork(for track: MediaTrack) async -> NSImage? {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("pocket-artwork-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let output = await tell("""
        try
        	set f to open for access POSIX file "\(file.path)" with write permission
        	set eof f to 0
        	write (data of artwork 1 of current track) to f
        	close access f
        	return "ok"
        end try
        """)
        guard output == "ok", let data = try? Data(contentsOf: file) else { return nil }
        return await .artwork(from: data)
    }

    override func command(_ body: String) async {
        await super.command(body)
        state?.playback = nil
    }

    override func like() async {
        await command("""
        try
        	set favorited of current track to true
        on error
        	set loved of current track to true
        end try
        """)
    }

    /// Starts a library track by its persistent ID.
    override func play(_ id: String) async {
        guard !id.isEmpty, id.allSatisfy(\.isHexDigit) else { return }
        await command("play (some track of library playlist 1 whose persistent ID is \"\(id)\")")
    }
}
