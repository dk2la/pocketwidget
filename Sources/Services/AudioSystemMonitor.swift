import CoreAudio
import AudioToolbox
import Foundation
import Observation
import OSLog

/// Watches the default audio output device and its volume. Keeps observable
/// state for module views, emits events on device/volume changes, and can
/// set the system volume.
@MainActor
@Observable
final class AudioSystemMonitor {
    private(set) var volume: Double = 0
    private(set) var currentDeviceName: String?

    @ObservationIgnored var onEvent: ((LiveEvent) -> Void)?

    @ObservationIgnored private var deviceID = AudioObjectID(kAudioObjectUnknown)
    /// Default level (persisted by the unified log) on purpose: audio
    /// glitches are diagnosed after the fact from `log show`.
    @ObservationIgnored private let log = Logger(subsystem: "com.dk2la.pocket", category: "audio")
    /// The first device-change callback fires for the device present at
    /// launch — that one should not produce a visible event.
    @ObservationIgnored private var suppressInitialDeviceEvent = true

    @ObservationIgnored private var defaultOutputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    @ObservationIgnored private var volumeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain
    )

    /// Stored so the exact same block can be detached from the previous
    /// device when the default output changes.
    @ObservationIgnored private let volumeListener: AudioObjectPropertyListenerBlock = { _, _ in
        MainActor.assumeIsolated {
            AudioSystemMonitorRegistry.shared?.volumeDidChange()
        }
    }
    @ObservationIgnored private let deviceListener: AudioObjectPropertyListenerBlock = { _, _ in
        MainActor.assumeIsolated {
            AudioSystemMonitorRegistry.shared?.defaultDeviceDidChange()
        }
    }

    init() {
        AudioSystemMonitorRegistry.shared = self
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &defaultOutputAddress,
            .main,
            deviceListener
        )
        defaultDeviceDidChange()
    }

    private func defaultDeviceDidChange() {
        var newID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &defaultOutputAddress, 0, nil, &size, &newID
        ) == noErr, newID != AudioObjectID(kAudioObjectUnknown), newID != deviceID else { return }

        if deviceID != AudioObjectID(kAudioObjectUnknown) {
            AudioObjectRemovePropertyListenerBlock(deviceID, &volumeAddress, .main, volumeListener)
        }
        deviceID = newID
        AudioObjectAddPropertyListenerBlock(deviceID, &volumeAddress, .main, volumeListener)
        // Listeners follow the real device even in demo; the readout does not.
        if isDemo {
            suppressInitialDeviceEvent = false
            return
        }
        currentDeviceName = deviceName(deviceID)
        refreshVolume()
        log.notice("default output -> \(self.currentDeviceName ?? "?", privacy: .public) id=\(newID, privacy: .public) volume=\(self.volume, privacy: .public)")

        if suppressInitialDeviceEvent {
            suppressInitialDeviceEvent = false
        } else if let name = currentDeviceName {
            onEvent?(.audioDevice(name: name))
        }
    }

    private func volumeDidChange() {
        guard !isDemo else { return }
        refreshVolume()
        onEvent?(.volume(level: volume))
    }

    // MARK: - Demo mode

    /// Scripted output device and level; the slider moves the scripted
    /// level only, never the Mac's volume.
    private(set) var isDemo = false

    func enterDemo(volume: Double, deviceName: String) {
        guard !isDemo else { return }
        isDemo = true
        self.volume = volume
        currentDeviceName = deviceName
    }

    func exitDemo() {
        guard isDemo else { return }
        isDemo = false
        guard deviceID != AudioObjectID(kAudioObjectUnknown) else { return }
        currentDeviceName = deviceName(deviceID)
        refreshVolume()
    }

    private func refreshVolume() {
        guard deviceID != AudioObjectID(kAudioObjectUnknown) else { return }
        var level: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(deviceID, &volumeAddress, 0, nil, &size, &level) == noErr
        else { return }
        volume = Double(level)
    }

    /// Sets the system output volume (0...1). The property listener fires
    /// afterwards and keeps `volume` in sync.
    func setVolume(_ level: Double) {
        if isDemo {
            volume = min(max(level, 0), 1)
            return
        }
        guard deviceID != AudioObjectID(kAudioObjectUnknown) else { return }
        var value = Float32(min(max(level, 0), 1))
        let size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectSetPropertyData(deviceID, &volumeAddress, 0, nil, size, &value)
        log.notice("set volume \(value, privacy: .public) status=\(status, privacy: .public)")
        if status == noErr {
            volume = Double(value)
        }
    }

    /// The speaker button: silence, or half volume again.
    func toggleMute() {
        setVolume(volume > 0 ? 0 : 0.5)
    }

    var volumeSymbol: String {
        volume > 0 ? "speaker.wave.2.fill" : "speaker.slash.fill"
    }

    private func deviceName(_ id: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }
}

/// Bridge between non-isolated CoreAudio callbacks and the MainActor monitor.
@MainActor
enum AudioSystemMonitorRegistry {
    static weak var shared: AudioSystemMonitor?
}
