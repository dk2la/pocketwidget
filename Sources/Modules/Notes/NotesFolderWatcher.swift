import CoreServices
import Foundation

// MARK: - FSEvents

/// FSEvents stream on one folder (recursive, file-level). fseventsd already
/// coalesces on its side (`latency`); a second 300 ms debounce on the queue
/// turns an atomic save (temp file + rename) into a single rescan.
final class NotesFolderWatcher {
    /// Handed to the C callback through the stream context. The stream
    /// retains it via the context callbacks, so it outlives any in-flight
    /// callback even after the watcher itself is gone.
    private final class Relay: @unchecked Sendable {
        let queue = DispatchQueue(label: "com.dk2la.pocket.notes.fsevents", qos: .utility)
        let onChange: @MainActor @Sendable () -> Void
        /// Only touched on `queue` (the stream's dispatch queue).
        var pending: DispatchWorkItem?

        init(onChange: @escaping @MainActor @Sendable () -> Void) {
            self.onChange = onChange
        }

        /// Runs on `queue`: re-arms the debounce, then hops to the main actor.
        func fire() {
            pending?.cancel()
            let onChange = self.onChange
            let item = DispatchWorkItem {
                Task { @MainActor in onChange() }
            }
            pending = item
            queue.asyncAfter(deadline: .now() + .milliseconds(300), execute: item)
        }

        func cancelPending() {
            queue.async { [self] in
                pending?.cancel()
                pending = nil
            }
        }
    }

    private let relay: Relay
    private var stream: FSEventStreamRef?

    /// Nil when the stream cannot be created or started.
    init?(folder: URL, onChange: @escaping @MainActor @Sendable () -> Void) {
        relay = Relay(onChange: onChange)
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(relay).toOpaque(),
            retain: { info in
                guard let info else { return nil }
                return UnsafeRawPointer(Unmanaged<Relay>.fromOpaque(info).retain().toOpaque())
            },
            release: { info in
                guard let info else { return }
                Unmanaged<Relay>.fromOpaque(info).release()
            },
            copyDescription: nil
        )
        // Context-free: everything it needs travels through `info`.
        let callback: FSEventStreamCallback = { _, info, count, _, flags, _ in
            // The store rescans after Pocket's own changes by itself.
            let ownEvent = FSEventStreamEventFlags(kFSEventStreamEventFlagOwnEvent)
            guard let info, (0..<count).contains(where: { flags[$0] & ownEvent == 0 }) else { return }
            Unmanaged<Relay>.fromOpaque(info).takeUnretainedValue().fire()
        }
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagNoDefer
                | kFSEventStreamCreateFlagMarkSelf
        )
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            [folder.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.5,
            flags
        ) else { return nil }
        FSEventStreamSetDispatchQueue(stream, relay.queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return nil
        }
        self.stream = stream
    }

    deinit {
        stop()
    }

    /// Idempotent. After this no callback fires and no debounced rescan is
    /// still pending.
    func stop() {
        guard let stream else { return }
        self.stream = nil
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        relay.cancelPending()
    }
}
