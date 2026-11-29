/// One push-to-talk hold of a global hotkey. Carbon may never deliver the
/// key-release when the modifier comes up first, so a hold ends on whichever
/// comes first: the release event or a poll that sees the combination up.
///
/// A poll only counts once it has seen the combination down during this
/// hold — a poll that cannot read the keyboard always reports "up", and must
/// not end the hold the moment it starts.
struct PushToTalkHold: Equatable, Sendable {
    private(set) var isHeld = false
    private var pollSawDown = false

    /// The hotkey went down. True = a hold starts (not a repeat).
    mutating func press() -> Bool {
        guard !isHeld else { return false }
        isHeld = true
        pollSawDown = false
        return true
    }

    /// Carbon's release. True = the hold ends now.
    mutating func release() -> Bool {
        guard isHeld else { return false }
        isHeld = false
        return true
    }

    /// One look at the keyboard while held. True = the hold ends now.
    mutating func poll(comboDown: Bool) -> Bool {
        guard isHeld else { return false }
        if comboDown {
            pollSawDown = true
            return false
        }
        guard pollSawDown else { return false }
        isHeld = false
        return true
    }
}
