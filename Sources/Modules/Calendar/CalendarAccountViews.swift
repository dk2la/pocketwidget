import SwiftUI

/// Where a piece of the calendar accounts UI sits. What it does is the
/// same everywhere; the look is each place's own.
enum CalendarAccountsPlace {
    /// The Calendar module in the widget, and the onboarding card.
    case module
    /// Settings → Accounts.
    case settings
}

/// One "Sign in with …" button per provider this build can sign in with,
/// then how the sign-in of a new account is going. Nothing in demo mode
/// or in a build without identifiers.
struct CalendarSignInButtons: View {
    var accounts: CalendarAccounts
    var place: CalendarAccountsPlace = .module

    var body: some View {
        let providers = accounts.availableProviders
        if !providers.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                switch place {
                case .module:
                    ForEach(providers, id: \.self) { kind in
                        CalendarAccountTile(label: L10n.f(.calAccSignInWith, kind.name), enabled: !accounts.signInState.isWaiting) {
                            CalendarProviderMark(kind: kind, size: 18)
                        } action: {
                            Task { await accounts.signIn(with: kind) }
                        }
                    }
                case .settings:
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { pills(providers) }
                        VStack(alignment: .leading, spacing: 8) { pills(providers) }
                    }
                }
                CalendarSignInLine(accounts: accounts, accountID: nil, place: place)
            }
        }
    }

    @ViewBuilder
    private func pills(_ providers: [SignInProviderKind]) -> some View {
        ForEach(providers, id: \.self) { kind in
            PillButton(L10n.f(.calAccSignInWith, kind.name), systemName: "plus", size: .small) {
                Task { await accounts.signIn(with: kind) }
            }
            .disabled(accounts.signInState.isWaiting)
        }
    }
}

/// A full-width button in the widget — "Sign in with …", "Allow access to
/// Mac calendars" — so the ways in line up as one column.
struct CalendarAccountTile<Mark: View>: View {
    let label: String
    var isPrimary = false
    var enabled = true
    @ViewBuilder let mark: () -> Mark
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.controlRadius + 1, style: .continuous)
        Button(action: action) {
            HStack(spacing: 8) {
                mark()
                Text(label)
                    .font(Theme.subFont)
                    .fontWeight(isPrimary ? .semibold : .medium)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(isPrimary ? Theme.inkOnAccent : Theme.textPrimary)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(shape.fill(isPrimary ? Theme.lightFill : Theme.raisedFill))
            .contentShape(shape)
        }
        .buttonStyle(PressableStyle())
        .opacity(enabled ? 1 : 0.35)
        .disabled(!enabled)
    }
}

/// The provider's initial on a small tile — Pocket ships no brand logos.
struct CalendarProviderMark: View {
    let kind: SignInProviderKind
    var size: CGFloat = 18
    var fill: Color = Theme.raisedFill
    var ink: Color = Theme.textPrimary

    var body: some View {
        Text(String(kind.name.prefix(1)))
            .font(.system(size: size * 0.55, weight: .bold, design: .rounded))
            .foregroundStyle(ink)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).fill(fill))
            .accessibilityHidden(true)
    }
}

/// How the sign-in placed here is going: waiting for the browser with
/// Cancel, or why it failed with Try again. `accountID` nil is a new
/// account (under the sign-in buttons); otherwise signing in again to that
/// account (under its row). Nothing for another attempt.
struct CalendarSignInLine: View {
    var accounts: CalendarAccounts
    var accountID: String?
    var place: CalendarAccountsPlace = .module

    var body: some View {
        let state = accounts.signInState
        if let attempt = state.attempt, attempt.accountID == accountID {
            if state.isWaiting {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    note(L10n.t(.calAccWaiting))
                    Spacer(minLength: 0)
                    button(L10n.t(.calAccCancel)) { accounts.cancelSignIn() }
                }
            } else if let failure = state.failure {
                VStack(alignment: .leading, spacing: 6) {
                    note(failure.message, isFailure: true)
                    HStack(spacing: 8) {
                        button(L10n.t(.calAccTryAgain), primary: true) {
                            Task { await accounts.retrySignIn() }
                        }
                        button(L10n.t(.calAccCancel)) { accounts.dismissFailure() }
                    }
                }
            }
        }
    }

    private func note(_ text: String, isFailure: Bool = false) -> some View {
        Text(text)
            .font(Theme.subFont)
            .foregroundStyle(color(isFailure: isFailure))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func color(isFailure: Bool) -> Color {
        switch place {
        case .module: isFailure ? Theme.critical : Theme.textSecondary
        case .settings: isFailure ? Theme.critical.opacity(0.9) : Palette.ink40
        }
    }

    @ViewBuilder
    private func button(_ title: String, primary: Bool = false, action: @escaping () -> Void) -> some View {
        switch place {
        case .module:
            ModuleButton(label: title, kind: primary ? .light : .ghost, height: 26, action: action)
        case .settings:
            PillButton(title, style: primary ? .primary : .secondary, size: .small, action: action)
        }
    }
}

/// "Allow access to Mac calendars": asks the question while it is still
/// unanswered, and once refused, guides to System Settings.
struct CalendarMacAccessButton: View {
    var service: CalendarService
    var place: CalendarAccountsPlace = .module

    var body: some View {
        switch place {
        case .module:
            CalendarAccountTile(label: L10n.t(.calAccAllowMacCalendars), isPrimary: true) {
                Image(systemName: "calendar")
                    .font(.system(size: 11, weight: .semibold))
            } action: {
                allow()
            }
        case .settings:
            PillButton(L10n.t(.calAccAllowMacCalendars), systemName: "calendar", size: .small, action: allow)
        }
    }

    private func allow() {
        if service.systemPermissionRefused {
            PermissionGuide.shared.show(.calendars) {
                Task { await service.requestAccess() }
            }
        } else {
            Task { await service.requestAccess() }
        }
    }
}

/// Remove asks first: the question with the account's address, Cancel and
/// Remove account.
struct CalendarRemoveConfirmation: View {
    let account: CalendarAccount
    var place: CalendarAccountsPlace = .module
    let onCancel: () -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.f(.calAccRemoveConfirm, account.address))
                .font(Theme.subFont)
                .foregroundStyle(place == .module ? Theme.textSecondary : Palette.ink40)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                switch place {
                case .module:
                    ModuleButton(label: L10n.t(.calAccCancel), height: 26, action: onCancel)
                    ModuleButton(label: L10n.t(.calAccRemoveAccount), height: 26, tint: Theme.critical, action: onRemove)
                case .settings:
                    PillButton(L10n.t(.calAccCancel), size: .small, action: onCancel)
                    PaletteButton(L10n.t(.calAccRemoveAccount), color: Theme.critical, action: onRemove)
                }
            }
        }
    }
}
