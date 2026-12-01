import Foundation

/// Runs `tick` every `interval` while started. Online accounts have no
/// change notifications, so polling is how changes made on a phone or the
/// provider's site reach Pocket. `sleep` is injected so tests need not wait.
@MainActor
final class CalendarRefreshTimer {
    typealias Sleep = @Sendable (Duration) async throws -> Void

    private let interval: Duration
    private let sleep: Sleep
    private let tick: @MainActor () async -> Void
    private var task: Task<Void, Never>?

    var isRunning: Bool { task != nil }

    init(
        interval: Duration,
        sleep: @escaping Sleep = { try await Task.sleep(for: $0) },
        tick: @escaping @MainActor () async -> Void
    ) {
        self.interval = interval
        self.sleep = sleep
        self.tick = tick
    }

    /// The first tick comes one interval after starting.
    func start() {
        guard task == nil else { return }
        let interval = interval
        let sleep = sleep
        task = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await sleep(interval)
                } catch {
                    return
                }
                guard !Task.isCancelled, let self else { return }
                await self.tick()
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}
