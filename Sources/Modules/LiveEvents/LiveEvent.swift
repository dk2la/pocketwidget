import Foundation

/// Transient events, shown in the event pill beside the widget strip.
enum LiveEvent: Equatable {
    case charging(percent: Int, plugged: Bool)
    case audioDevice(name: String)
    case volume(level: Double)
    case timerFinished
    case playbookRan(name: String)
    /// A new message in a messenger. Unlike the system events, its pill
    /// takes a click: it opens that chat.
    case chatMessage(ChatNotification)

    /// The pill takes clicks instead of letting them through to what is
    /// under it. A system event is a glance; a message is something to act
    /// on.
    var isInteractive: Bool {
        if case .chatMessage = self { return true }
        return false
    }

    /// How long the pill stays. A message needs a moment more than a volume
    /// sweep: the reader has to take in a name and a line of text, and
    /// reach for the mouse.
    var displayDuration: Duration {
        isInteractive ? .seconds(4) : .milliseconds(2500)
    }
}
