import SwiftUI

/// The rows of Settings → Accounts → Calendar accounts: every connected
/// online calendar account with its state, Sign in again and Remove, then
/// one "Sign in with …" per provider this build can sign in with. The same
/// `CalendarAccounts` as the widget's picker, so both stay in step.
struct CalendarAccountsRows: View {
    var accounts: CalendarAccounts

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if accounts.accounts.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.t(.calAccNoAccounts))
                        .font(Theme.bodyFont)
                        .foregroundStyle(Palette.ink40)
                    Text(L10n.t(.calAccSettingsSub))
                        .font(Theme.subFont)
                        .foregroundStyle(Palette.ink40)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 14)
                Hairline(color: Palette.hairline)
            }
            ForEach(accounts.accounts) { account in
                CalendarAccountRow(accounts: accounts, account: account)
                Hairline(color: Palette.hairline)
            }
            if !accounts.availableProviders.isEmpty {
                CalendarSignInButtons(accounts: accounts, place: .settings)
                    .padding(.vertical, 12)
            }
        }
        .animation(Theme.stateSpring, value: accounts.signInState)
    }
}

/// One account: the provider's mark, the address, the provider and how the
/// account is doing, Sign in again when access ended, and Remove, which
/// asks first.
private struct CalendarAccountRow: View {
    var accounts: CalendarAccounts
    let account: CalendarAccount

    @State private var confirmingRemove = false

    private var status: CalendarSourceStatus? { accounts.status(of: account.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                CalendarProviderMark(kind: account.provider, size: 30, fill: Palette.raised, ink: Palette.ink)
                VStack(alignment: .leading, spacing: 3) {
                    Text(account.address)
                        .font(Theme.bodyFont)
                        .fontWeight(.medium)
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    stateLine
                }
                Spacer(minLength: 0)
                if status == .needsSignInAgain, !accounts.signInState.isWaiting {
                    PillButton(L10n.t(.calAccSignInAgain), style: .primary, size: .small) {
                        Task { await accounts.signInAgain(account.id) }
                    }
                }
                if !confirmingRemove {
                    // Red text, as Mail's Remove account above.
                    PaletteButton(L10n.t(.calAccRemoveAccount), color: Theme.critical) {
                        confirmingRemove = true
                    }
                }
            }
            if confirmingRemove {
                CalendarRemoveConfirmation(account: account, place: .settings) {
                    confirmingRemove = false
                } onRemove: {
                    confirmingRemove = false
                    accounts.remove(account.id)
                }
            }
            CalendarSignInLine(accounts: accounts, accountID: account.id, place: .settings)
        }
        .padding(.vertical, 12)
        .animation(Theme.stateSpring, value: confirmingRemove)
    }

    /// "Google · Connected", with a dot in the state's colour.
    private var stateLine: some View {
        let appearance: (label: String, color: Color) = switch status {
        case .needsSignInAgain: (L10n.t(.calAccNeedsSignInAgain), Theme.critical)
        case .unreachable: (L10n.t(.calAccUnreachable), Palette.ink40)
        default: (L10n.t(.calAccConnected), Palette.accent)
        }
        return HStack(spacing: 5) {
            Circle()
                .fill(appearance.color)
                .frame(width: 5, height: 5)
            Text("\(account.provider.name) · \(appearance.label)")
                .font(Theme.subFont)
                .foregroundStyle(Palette.ink40)
                .lineLimit(1)
        }
        .help(status == .unreachable ? L10n.t(.calAccUnreachableNote) : "")
    }
}
