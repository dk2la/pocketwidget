import Foundation

/// One sign-in the person started: a new account at `kind`, or signing in
/// again to the account `accountID`.
struct CalendarSignInAttempt: Equatable, Sendable {
    let kind: SignInProviderKind
    /// nil for a new account.
    let accountID: String?
}

/// Where a calendar sign-in stands, for the buttons that started it.
enum CalendarSignInState: Equatable, Sendable {
    case idle
    /// The provider's page is open in the browser; Cancel stops the wait.
    case waiting(CalendarSignInAttempt)
    /// It ended without an account; Try again repeats the attempt.
    case failed(CalendarSignInAttempt, CalendarSignInFailure)

    /// The attempt waiting or failed, if any.
    var attempt: CalendarSignInAttempt? {
        switch self {
        case .idle: nil
        case .waiting(let attempt), .failed(let attempt, _): attempt
        }
    }

    var isWaiting: Bool {
        if case .waiting = self { return true }
        return false
    }

    var failure: CalendarSignInFailure? {
        if case .failed(_, let failure) = self { return failure }
        return nil
    }
}

/// Why a calendar sign-in did not connect, in terms a person can act on.
enum CalendarSignInFailure: Equatable, Sendable {
    /// "Cancel" or "Deny" on the provider's page.
    case denied
    /// Nobody came back from the browser in time.
    case timedOut
    /// No network, or the provider did not answer.
    case unreachable
    /// Nothing could open the provider's page.
    case browserUnavailable
    /// The port the browser comes back to is taken by another app.
    case portUnavailable
    /// Signing in again brought back another address than the account's.
    case wrongAccount(expected: String)
    /// The sign-in went through but the calendar list did not load with
    /// the new key (calendar access not granted, API off for the account).
    case calendarsNotLoaded
    /// The refresh key could not be written to the Keychain.
    case notSaved
    /// Any other refusal by the provider.
    case refused

    /// A sign-in that ended without keys. nil for `.cancelled`: Pocket
    /// stopped waiting itself, there is nothing to tell.
    init?(signIn error: Error) {
        switch error {
        case MailSignInError.cancelled: return nil
        case MailSignInError.denied: self = .denied
        case MailSignInError.timedOut: self = .timedOut
        case MailSignInError.unreachable: self = .unreachable
        case MailSignInError.browserUnavailable: self = .browserUnavailable
        case MailSignInError.portUnavailable: self = .portUnavailable
        default: self = .refused
        }
    }

    /// What the screen says, in the app's language. The texts that say
    /// nothing about mail are shared with Mail sign-in.
    @MainActor
    var message: String {
        switch self {
        case .denied: L10n.t(.mailErrorSignInDenied)
        case .timedOut: L10n.t(.mailErrorSignInTimedOut)
        case .unreachable: L10n.t(.mailErrorSignInUnreachable)
        case .browserUnavailable: L10n.t(.mailErrorSignInBrowserUnavailable)
        case .portUnavailable: L10n.t(.mailErrorSignInPortInUse)
        case .wrongAccount(let expected): L10n.f(.calAccErrorWrongAccount, expected)
        case .calendarsNotLoaded: L10n.t(.calAccErrorCalendarsNotLoaded)
        case .notSaved: L10n.t(.calAccErrorNotSaved)
        case .refused: L10n.t(.mailErrorSignInRefused)
        }
    }
}
