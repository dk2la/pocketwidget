import Foundation

/// Who should hold key focus while a module window is open. Every key,
/// shortcut and click inside the module window goes to Pocket and only to
/// Pocket; the collapsed strip never takes focus.
///
/// Pure: `PanelFocusKeeper` feeds it window and app events and carries out
/// the action it returns.
struct PanelFocus {
    enum Action: Equatable {
        case none
        /// Make the panel key (Spotlight style, without activating the app).
        case takeKey
        /// Hand key focus back to the app the user was in.
        case giveUpKey
    }

    private(set) var isModuleOpen = false
    /// The user went to another app (clicked it, switched to it) since the
    /// panel was last key. Focus is theirs to bring back with a click.
    private(set) var userLeft = false

    /// A module window opened: take focus now, not on the next click —
    /// otherwise keys typed before that click reach the app behind.
    mutating func moduleOpened() -> Action {
        isModuleOpen = true
        userLeft = false
        return .takeKey
    }

    mutating func moduleClosed() -> Action {
        guard isModuleOpen else { return .none }
        isModuleOpen = false
        userLeft = false
        return .giveUpKey
    }

    mutating func panelBecameKey() {
        userLeft = false
    }

    /// A click in another app, or another app came forward.
    mutating func userWentElsewhere() {
        userLeft = true
    }

    /// One of Pocket's windows gave up key status — a popover, picker or
    /// dialog closed, or the panel itself lost key. `ownWindowIsKey`: some
    /// other window of Pocket's holds key now (a popover on top, a dialog).
    func keyReleased(panelIsKey: Bool, ownWindowIsKey: Bool) -> Action {
        guard isModuleOpen, !userLeft, !panelIsKey, !ownWindowIsKey else { return .none }
        return .takeKey
    }
}

/// The window server hands a click on a fully transparent pixel of a
/// non-opaque window to the window underneath. A backing this faint under
/// the strip and the module window is invisible, yet non-zero in an 8-bit
/// alpha channel, so every click on the visible shape stays in Pocket.
enum PanelHitArea {
    static let backingOpacity = 0.01
}
