/// Why voice control cannot take a command right now.
enum VoiceBlocker: Equatable, Sendable {
    /// Notes or Email is dictating: the recognizer is taken.
    case dictationBusy
    /// No OpenRouter key saved.
    case noKey
    /// Microphone or speech recognition not allowed.
    case speechAccess
    /// Accessibility not allowed: Pocket cannot read or press anything.
    case accessibility

    /// Fixed on the Voice control settings page, which then opens.
    var opensSettings: Bool { self != .dictationBusy }
}

/// What voice control checks when the hotkey goes down.
struct VoiceReadiness: Equatable, Sendable {
    var hasKey: Bool
    /// Both microphone and speech recognition.
    var speechGranted: Bool
    var accessibilityGranted: Bool
    var dictationBusy: Bool

    /// The first thing in the way, nil when a command can start.
    var blocker: VoiceBlocker? {
        if dictationBusy { return .dictationBusy }
        if !hasKey { return .noKey }
        if !speechGranted { return .speechAccess }
        if !accessibilityGranted { return .accessibility }
        return nil
    }
}
