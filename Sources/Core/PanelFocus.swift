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
    /// Key went from the panel to a window of Pocket's own — a popover, a
    /// picker, a dialog — and comes back when that closes.
    private(set) var lentToOwnWindow = false

    /// A module window opened (or another one switched in): take focus now,
    /// not on the next click — otherwise keys typed before that click reach
    /// the app behind.
    mutating func moduleOpened() -> Action {
        isModuleOpen = true
        userLeft = false
        lentToOwnWindow = false
        return .takeKey
    }

    mutating func moduleClosed() -> Action {
        guard isModuleOpen else { return .none }
        isModuleOpen = false
        userLeft = false
        lentToOwnWindow = false
        return .giveUpKey
    }

    mutating func panelBecameKey() {
        userLeft = false
        lentToOwnWindow = false
    }

    /// A click in another app, or another app came forward.
    mutating func userWentElsewhere() {
        userLeft = true
    }

    /// Key status moved. `ownWindowIsKey`: a window of Pocket's other than
    /// the panel holds key now. Focus is taken back only from Pocket's own
    /// windows: key that went to another app — a click, Spotlight, a
    /// password manager popup — stays there.
    mutating func keyMoved(panelIsKey: Bool, ownWindowIsKey: Bool) -> Action {
        guard isModuleOpen, !panelIsKey else { return .none }
        if ownWindowIsKey {
            lentToOwnWindow = true
            return .none
        }
        let wasLent = lentToOwnWindow
        lentToOwnWindow = false
        return wasLent && !userLeft ? .takeKey : .none
    }
}

/// The window server hands a click on a fully transparent pixel of a
/// non-opaque window to the window underneath. A backing this faint under
/// the strip and the module window is invisible, yet non-zero in an 8-bit
/// alpha channel, so every click on the visible shape stays in Pocket.
enum PanelHitArea {
    static let backingOpacity = 0.01
}
