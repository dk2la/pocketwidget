import AppKit

/// System-wide "now playing" via the private MediaRemote framework — covers
/// browsers (YouTube etc.) and any app that publishes playback state.
/// Loaded dynamically; if Apple ever blocks access this source simply
/// reports nothing and the dedicated AppleScript sources keep working.
@MainActor
final class SystemNowPlayingSource: MediaSource {
    /// App currently publishing now-playing state.
    private(set) var nowPlayingBundleID: String?

    private static let framework = dlopen(
        "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW
    )

    private static func symbol<T>(_ name: String) -> T? {
        guard let framework, let symbol = dlsym(framework, name) else { return nil }
        return unsafeBitCast(symbol, to: T.self)
    }

    private typealias GetInfoFn = @convention(c) (DispatchQueue, @escaping (CFDictionary?) -> Void) -> Void
    private typealias GetPIDFn = @convention(c) (DispatchQueue, @escaping (Int32) -> Void) -> Void
    private typealias GetClientsFn = @convention(c) (DispatchQueue, @escaping (CFArray?) -> Void) -> Void
    private typealias BundleIDFn = @convention(c) (AnyObject) -> Unmanaged<CFString>?
    private typealias SendCommandFn = @convention(c) (Int32, CFDictionary?) -> Bool

    private let getInfo: GetInfoFn? = symbol("MRMediaRemoteGetNowPlayingInfo")
    private let getPID: GetPIDFn? = symbol("MRMediaRemoteGetNowPlayingApplicationPID")
    private let getClients: GetClientsFn? = symbol("MRMediaRemoteGetNowPlayingClients")
    private let getBundleID: BundleIDFn? = symbol("MRNowPlayingClientGetBundleIdentifier")
    private let sendCommand: SendCommandFn? = symbol("MRMediaRemoteSendCommand")
    private let setElapsed: (@convention(c) (Double) -> Void)? = symbol("MRMediaRemoteSetElapsedTime")
    private let register: (@convention(c) (DispatchQueue) -> Void)? =
        symbol("MRMediaRemoteRegisterForNowPlayingNotifications")

    /// Subscribes to the now-playing change notifications and forwards each
    /// one to `handler` on the main actor. Returns `false` when the register
    /// symbol is unavailable: nothing will ever be posted, and the owner has
    /// to fall back to polling.
    func startObserving(_ handler: @escaping @MainActor () -> Void) -> Bool {
        guard let register else { return false }
        register(.main)
        // The constants' values equal their names.
        for name in ["InfoDidChange", "ApplicationDidChange", "ApplicationIsPlayingDidChange"] {
            NotificationCenter.default.addObserver(
                forName: Notification.Name("kMRMediaRemoteNowPlaying\(name)Notification"), object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated { handler() }
            }
        }
        return true
    }

    /// Bundle IDs of every app that currently publishes media state, most
    /// recent first — the same set Control Center shows.
    ///
    /// Only the *list* is read here. Per-client playback info is deliberately
    /// not requested: `MRMediaRemoteGetNowPlayingInfoForClient` and its
    /// `ForApp` sibling crash or hang when called from outside Apple's own
    /// clients, so track data comes from the current now-playing item or
    /// AppleScript instead.
    func clients() async -> [String] {
        guard let getClients, let getBundleID else { return [] }
        return await withTimeout(seconds: 2) { resume in
            getClients(.main) { array in
                resume(((array as? [AnyObject]) ?? []).compactMap { getBundleID($0)?.takeUnretainedValue() as String? })
            }
        } ?? []
    }

    /// Reads the current item. MediaRemote is not guaranteed to call back
    /// (future macOS hardening), hence the timeouts.
    private func readInfo<T: Sendable>(_ read: @escaping ((String) -> Any?) -> T?) async -> T? {
        guard let getInfo else { return nil }
        return await withTimeout(seconds: 2) { resume in
            getInfo(.main) { dictionary in
                let info = dictionary as? [String: Any]
                resume(read { info?["kMRMediaRemoteNowPlayingInfo" + $0] })
            }
        }
    }

    func fetchTrack() async -> MediaTrack? {
        let current: MediaTrack? = await readInfo { info in
            guard let title = info("Title") as? String else { return nil }
            let rate = info("PlaybackRate") as? Double ?? 0
            return MediaTrack(
                source: MediaSourceKind(id: ""),
                title: title,
                artist: info("Artist") as? String ?? "",
                duration: info("Duration") as? Double ?? 0,
                // The sample as-is (elapsed at `timestamp`); the view
                // derives the live position from it.
                playback: MediaPlayback(
                    elapsed: info("ElapsedTime") as? Double ?? 0,
                    timestamp: info("Timestamp") as? Date ?? Date(),
                    rate: rate
                ),
                isPlaying: rate > 0,
                artworkKey: info("ArtworkIdentifier") as? String ?? title
            )
        }
        guard var current else {
            nowPlayingBundleID = nil
            return nil
        }
        if let getPID, let pid = await withTimeout(seconds: 2, { getPID(.main, $0) }), pid > 0,
           let app = NSRunningApplication(processIdentifier: pid) {
            nowPlayingBundleID = app.bundleIdentifier
        }
        current.source = MediaSourceKind(id: nowPlayingBundleID ?? "")
        return current
    }

    /// Read again rather than kept from `fetchTrack`: the bytes can be
    /// megabytes, and are needed once per item.
    func fetchArtwork(for track: MediaTrack) async -> NSImage? {
        let title = track.title
        guard let data: Data = await readInfo({ info in
            info("Title") as? String == title ? info("ArtworkData") as? Data : nil
        }) else { return nil }
        return await .artwork(from: data)
    }

    func togglePlayPause() async { send(2) }
    func next() async { send(4) }
    func previous() async { send(5) }
    func seek(to seconds: Double) async { setElapsed?(seconds) }

    private func send(_ command: Int32) {
        _ = sendCommand?(command, nil)
    }
}
