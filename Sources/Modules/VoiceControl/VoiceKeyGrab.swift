import AppKit
import Carbon.HIToolbox
import OSLog

/// Takes Esc — and, while a step waits for a yes, Return — away from the
/// frontmost app for as long as a voice command lasts. A Carbon hotkey with
/// no modifiers: system-wide without Input Monitoring, registered only for
/// the moment it is needed and dropped right after, so typing anywhere else
/// is never affected.
@MainActor
final class VoiceKeyGrab {
    enum Key: UInt32, CaseIterable {
        case escape = 1
        case returnKey = 2
        case keypadEnter = 3

        fileprivate var keyCode: UInt32 {
            switch self {
            case .escape: UInt32(kVK_Escape)
            case .returnKey: UInt32(kVK_Return)
            case .keypadEnter: UInt32(kVK_ANSI_KeypadEnter)
            }
        }
    }

    /// Esc pressed while grabbed.
    var onEscape: (() -> Void)?
    /// Return (or keypad Enter) pressed while grabbed.
    var onReturn: (() -> Void)?

    private var refs: [Key: EventHotKeyRef] = [:]
    /// Esc should be grabbed (from `grabEscape` until `releaseAll`), even
    /// while `passingEscape` has let go of it for a moment.
    private var escapeWanted = false
    private var eventHandler: EventHandlerRef?
    private let log = Logger(subsystem: "com.dk2la.pocket", category: "voice")

    /// Four-char-code namespace of these grabs ("PVKG"), apart from
    /// HotkeyService's.
    nonisolated fileprivate static let signature: OSType = 0x50564B47

    /// Lets go of Esc while `body` runs so an Esc Pocket posts itself (a
    /// voice step) reaches the app instead of this grab — which would cancel
    /// the command. Grabs it again a moment later, once the posted event has
    /// gone by, unless the command ended meanwhile.
    func passingEscape<T>(_ body: () async -> T) async -> T {
        release(.escape)
        let result = await body()
        try? await Task.sleep(for: Self.postedKeyPassage)
        if escapeWanted { grab(.escape) }
        return result
    }

    /// Time for a key event posted at the HID tap to reach the frontmost app.
    private static let postedKeyPassage: Duration = .milliseconds(150)

    func grabEscape() {
        escapeWanted = true
        grab(.escape)
    }

    func grabReturn() {
        grab(.returnKey)
        grab(.keypadEnter)
    }

    func releaseReturn() {
        release(.returnKey)
        release(.keypadEnter)
    }

    func releaseAll() {
        escapeWanted = false
        for key in Array(refs.keys) {
            release(key)
        }
    }

    private func grab(_ key: Key) {
        guard refs[key] == nil else { return }
        installEventHandlerIfNeeded()
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            key.keyCode,
            0,
            EventHotKeyID(signature: Self.signature, id: key.rawValue),
            GetApplicationEventTarget(),
            0,
            &ref
        )
        guard status == noErr, let ref else {
            log.error("key grab failed key=\(key.rawValue, privacy: .public) status=\(status, privacy: .public)")
            return
        }
        refs[key] = ref
    }

    private func release(_ key: Key) {
        if let ref = refs.removeValue(forKey: key) {
            UnregisterEventHotKey(ref)
        }
    }

    fileprivate func fire(_ id: UInt32) {
        switch Key(rawValue: id) {
        case .escape: onEscape?()
        case .returnKey, .keypadEnter: onReturn?()
        case nil: break
        }
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            voiceKeyGrabCallback,
            1,
            &spec,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
    }

    // No deinit: owned by VoiceControlService for the app's lifetime.
}

/// Carbon callback, on the main run loop. Hotkeys of other signatures are
/// passed on to the next handler (HotkeyService).
private func voiceKeyGrabCallback(
    _ handler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    var hotkeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotkeyID
    )
    guard status == noErr, hotkeyID.signature == VoiceKeyGrab.signature else {
        return OSStatus(eventNotHandledErr)
    }
    let grab = Unmanaged<VoiceKeyGrab>.fromOpaque(userData).takeUnretainedValue()
    MainActor.assumeIsolated {
        grab.fire(hotkeyID.id)
    }
    return noErr
}
