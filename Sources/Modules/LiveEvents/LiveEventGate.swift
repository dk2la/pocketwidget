import Foundation

/// Show/skip rule for live events on the widget. An open module panel is
/// the user's work — the pill must not cover it; locked, the widget shows
/// nothing but the lock. A minimized strip still shows events, and which
/// modules are enabled does not matter for system events ("timer finished"
/// shows with the Timer module off). A chat message does depend on it: its
/// pill opens the Chats panel, which is not there with the module off.
enum LiveEventGate {
    static func shouldShow(
        _ event: LiveEvent,
        panelOpen: Bool,
        locked: Bool,
        minimized: Bool,
        chatsEnabled: Bool = true
    ) -> Bool {
        guard !panelOpen, !locked else { return false }
        if case .chatMessage = event { return chatsEnabled }
        return true
    }
}
