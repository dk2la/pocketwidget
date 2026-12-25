import AppKit
import SwiftUI
import Observation
import OSLog

/// What Pocket has heard play, kept on this Mac only: the last tracks with
/// a small cover each, and a play count that picks the "on repeat" track.
/// Stored as JSON plus JPEG thumbnails in Application Support; the demo's
/// scripted list never touches the disk.
@MainActor
@Observable
final class PlayHistory {
    /// Most recent first.
    private(set) var entries: [PlayHistoryEntry] = []
    /// Covers by entry id, loaded from disk on demand.
    private var covers: [String: NSImage] = [:]

    @ObservationIgnored private var accents: [String: Color] = [:]
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    private let isDemo: Bool
    private let log = Logger(subsystem: "com.dk2la.pocket", category: "play-history")

    private static let limit = 40
    /// Plays older than this no longer count toward "on repeat".
    private static let repeatWindow: TimeInterval = 14 * 24 * 3600
    nonisolated private static let folder = URL.applicationSupportDirectory
        .appending(components: "Pocket", "PlayHistory", directoryHint: .isDirectory)
    private static let fileURL = folder.appending(component: "history.json")

    init() {
        isDemo = false
        guard let data = try? Data(contentsOf: Self.fileURL) else { return }
        do {
            entries = try JSONDecoder().decode([PlayHistoryEntry].self, from: data)
        } catch {
            log.error("history unreadable: \(error.localizedDescription, privacy: .public)")
        }
    }

    init(demo entries: [PlayHistoryEntry], covers: [String: NSImage]) {
        isDemo = true
        self.entries = entries
        self.covers = covers
    }

    // MARK: - Reading

    /// Recently played songs that can be started again in one of
    /// `usableSourceIDs`, without the track that is on right now.
    func recent(excluding current: MediaTrack?, usableSourceIDs: Set<String>) -> [PlayHistoryEntry] {
        let currentKey = current.map { PlayHistoryEntry.key(title: $0.title, artist: $0.artist) }
        return ReplayableHistory.filter(entries, usableSourceIDs: usableSourceIDs).filter { $0.id != currentKey }
    }

    /// The most played replayable track of the last two weeks, once
    /// something has been heard more than once.
    func onRepeat(usableSourceIDs: Set<String>) -> PlayHistoryEntry? {
        let since = Date().addingTimeInterval(-Self.repeatWindow)
        return ReplayableHistory.filter(entries, usableSourceIDs: usableSourceIDs)
            .filter { $0.lastPlayed >= since && $0.playCount > 1 }
            .max { ($0.playCount, $0.lastPlayed) < ($1.playCount, $1.lastPlayed) }
    }

    /// Average color of an entry's cover, computed once.
    func accent(for entry: PlayHistoryEntry) -> Color? {
        if let cached = accents[entry.id] { return cached }
        guard let color = cover(for: entry)?.averageColor else { return nil }
        accents[entry.id] = color
        return color
    }

    func cover(for entry: PlayHistoryEntry) -> NSImage? {
        if let image = covers[entry.id] { return image }
        guard !isDemo, let file = entry.artworkFile,
              let image = NSImage(contentsOf: Self.folder.appending(component: file))
        else { return nil }
        // Cached on first use; mutating here is deferred so a view body
        // never writes observable state while it is being evaluated.
        Task { @MainActor in self.covers[entry.id] = image }
        return image
    }

    // MARK: - Recording

    /// A new song started playing.
    func recordPlay(_ track: MediaTrack) {
        guard !track.title.isEmpty, ReplayableHistory.shouldRecord(sourceID: track.source.id) else { return }
        let key = PlayHistoryEntry.key(title: track.title, artist: track.artist)
        var entry = entries.first { $0.id == key } ?? PlayHistoryEntry(
            id: key, title: track.title, artist: track.artist, sourceID: track.source.id,
            playID: nil, playCount: 0, lastPlayed: Date(), artworkFile: nil
        )
        entry.playCount += 1
        entry.lastPlayed = Date()
        entry.sourceID = track.source.id
        if let playID = track.playID { entry.playID = playID }
        entries.removeAll { $0.id == key }
        entries.insert(entry, at: 0)
        trim()
        scheduleSave()
    }

    /// The cover for a song arrived (often a beat after the song itself).
    func attachArtwork(_ image: NSImage, to track: MediaTrack) {
        let key = PlayHistoryEntry.key(title: track.title, artist: track.artist)
        guard let index = entries.firstIndex(where: { $0.id == key }) else { return }
        // The largest tile is 92 pt at 2x, a touch larger under the pointer.
        covers[key] = image.square(side: 190)?.cgImage.map { NSImage(cgImage: $0, size: .zero) }
        guard !isDemo, let data = image.square(side: 160)?
            .representation(using: .jpeg, properties: [.compressionFactor: 0.8])
        else { return }
        let file = Self.fileName(for: key)
        entries[index].artworkFile = file
        let url = Self.folder.appending(component: file)
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
        scheduleSave()
    }

    // MARK: - Storage

    private func trim() {
        guard entries.count > Self.limit else { return }
        let dropped = entries[Self.limit...]
        entries.removeLast(entries.count - Self.limit)
        guard !isDemo else { return }
        for entry in dropped {
            covers[entry.id] = nil
            accents[entry.id] = nil
            if let file = entry.artworkFile {
                try? FileManager.default.removeItem(at: Self.folder.appending(component: file))
            }
        }
    }

    /// Coalesces bursts (a track and its cover land together).
    private func scheduleSave() {
        guard !isDemo else { return }
        saveTask?.cancel()
        let snapshot = entries
        saveTask = Task { [log] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let data = try? JSONEncoder().encode(snapshot) else { return }
            do {
                try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                try data.write(to: Self.fileURL, options: .atomic)
            } catch {
                log.error("history not saved: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private static func fileName(for key: String) -> String {
        var hash: UInt64 = 1469598103934665603
        for byte in key.utf8 {
            hash = (hash ^ UInt64(byte)) &* 1099511628211
        }
        return String(hash, radix: 16) + ".jpg"
    }
}

private extension NSImage {
    /// The middle square, scaled to `side` pixels.
    func square(side: Int) -> NSBitmapImageRep? {
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        let edge = min(size.width, size.height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        draw(
            in: NSRect(x: 0, y: 0, width: side, height: side),
            from: NSRect(x: (size.width - edge) / 2, y: (size.height - edge) / 2, width: edge, height: edge),
            operation: .copy, fraction: 1
        )
        NSGraphicsContext.restoreGraphicsState()
        return bitmap
    }
}
