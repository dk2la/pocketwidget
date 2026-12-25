import Foundation
import IOKit.ps
import Observation

/// Watches power source changes: keeps observable battery state for module
/// views and emits a charging event whenever the Mac is plugged in/unplugged.
@MainActor
@Observable
final class PowerSourceMonitor {
    private(set) var percent: Int = 0
    private(set) var isPlugged: Bool = false

    @ObservationIgnored var onEvent: ((LiveEvent) -> Void)?

    @ObservationIgnored private var wasOnAC: Bool?

    init() {
        // IOKit takes a plain C function pointer, so the callback gets the
        // instance back from its context. The monitor lives as long as the app.
        let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<PowerSourceMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.powerSourcesDidChange() }
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }

        if let (onAC, percent) = currentPowerState() {
            wasOnAC = onAC
            isPlugged = onAC
            self.percent = percent
        }
    }

    // MARK: - Demo mode

    /// Scripted battery; real IOKit changes are ignored until exit.
    private(set) var isDemo = false

    func enterDemo(percent: Int, plugged: Bool) {
        guard !isDemo else { return }
        isDemo = true
        self.percent = percent
        isPlugged = plugged
    }

    func exitDemo() {
        guard isDemo else { return }
        isDemo = false
        guard let (onAC, percent) = currentPowerState() else { return }
        isPlugged = onAC
        self.percent = percent
        wasOnAC = onAC
    }

    private func powerSourcesDidChange() {
        guard !isDemo, let (onAC, percent) = currentPowerState() else { return }
        isPlugged = onAC
        self.percent = percent
        if let was = wasOnAC, was != onAC {
            onEvent?(.charging(percent: percent, plugged: onAC))
        }
        wasOnAC = onAC
    }

    private func currentPowerState() -> (onAC: Bool, percent: Int)? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }

        for source in list {
            guard let description = IOPSGetPowerSourceDescription(snapshot, source)?
                .takeUnretainedValue() as? [String: Any],
                let state = description[kIOPSPowerSourceStateKey] as? String,
                let percent = description[kIOPSCurrentCapacityKey] as? Int
            else { continue }
            return (state == kIOPSACPowerValue, percent)
        }
        return nil
    }
}
