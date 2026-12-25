import AppKit
import Observation
import OSLog

/// One countdown timer and one alarm, independent of each other. Both are
/// wall-clock based, so they stay correct through display sleep and
/// timer-tick coalescing. Neither polls: the countdown wakes when its digits
/// change, the alarm when it rings.
@MainActor
@Observable
final class TimerService {
    private(set) var duration: TimeInterval = 25 * 60
    private(set) var remaining: TimeInterval = 25 * 60
    private(set) var isRunning = false
    /// When the alarm rings; `nil` while none is set.
    private(set) var alarmDate: Date?

    /// The widget shows a "timer finished" event on this.
    @ObservationIgnored var onFinished: (() -> Void)?

    /// When the countdown is over; `nil` while it does not run.
    private(set) var endDate: Date?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var alarmTimer: (any DispatchSourceTimer)?
    private let log = Logger(subsystem: "com.dk2la.pocket", category: "timer")

    static let presets: [TimeInterval] = [5 * 60, 10 * 60, 25 * 60, 45 * 60, 60 * 60]

    /// The countdown has nothing to show yet: not going, and not paused
    /// partway. The alarm is separate — see `alarmDate`.
    var isIdle: Bool {
        // Running answers alone: a view that only asks this does not depend
        // on `remaining` and is not redrawn by every tick.
        !isRunning && Self.isIdle(isRunning: false, remaining: remaining, duration: duration)
    }

    nonisolated static func isIdle(
        isRunning: Bool, remaining: TimeInterval, duration: TimeInterval
    ) -> Bool {
        !isRunning && remaining >= duration
    }

    func setDuration(_ newDuration: TimeInterval) {
        guard !isRunning else { return }
        duration = newDuration
        remaining = newDuration
    }

    /// Sets the alarm for the next time the clock shows this hour and
    /// minute, replacing an earlier one. The countdown is left alone.
    func setAlarm(hour: Int, minute: Int) {
        let components = DateComponents(hour: hour, minute: minute, second: 0)
        guard let target = Calendar.current.nextDate(
            after: Date(), matching: components, matchingPolicy: .nextTime
        ) else { return }
        cancelAlarm()
        alarmDate = target
        // A wall-clock timer follows the clock when it is set, and one that
        // passed while the Mac slept fires on waking.
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(wallDeadline: .now() + target.timeIntervalSinceNow, leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.ring() }
        }
        timer.activate()
        alarmTimer = timer
        log.info("alarm set")
    }

    func cancelAlarm() {
        alarmTimer?.cancel()
        alarmTimer = nil
        alarmDate = nil
    }

    private func ring() {
        cancelAlarm()
        NSSound(named: "Glass")?.play()
        onFinished?()
    }

    func start() {
        guard !isRunning, remaining > 0 else { return }
        isRunning = true
        endDate = Date().addingTimeInterval(remaining)
        tickTask = Task { [weak self] in
            while let pause = self?.untilNextTick,
                  (try? await Task.sleep(for: .seconds(pause), tolerance: .milliseconds(20))) != nil {
                self?.tick()
            }
        }
        log.info("started, \(Int(self.remaining), privacy: .public)s")
    }

    func pause() {
        if let left = endDate?.timeIntervalSinceNow, left > 0 { remaining = left }
        stop()
    }

    func reset() {
        stop()
        remaining = duration
    }

    private func stop() {
        guard isRunning else { return }
        isRunning = false
        tickTask?.cancel()
        endDate = nil
    }

    /// The digits are rounded, so they change half a second off each whole
    /// one; the last tick is the end itself.
    private var untilNextTick: TimeInterval? {
        guard let left = endDate?.timeIntervalSinceNow else { return nil }
        let next = left > 0.5 ? (left - 0.5).rounded(.up) - 0.5 : 0
        return max(0, left - next)
    }

    private func tick() {
        guard let endDate else { return }
        remaining = max(0, endDate.timeIntervalSinceNow)
        guard remaining <= 0 else { return }
        reset()
        NSSound(named: "Glass")?.play()
        onFinished?()
    }
}
