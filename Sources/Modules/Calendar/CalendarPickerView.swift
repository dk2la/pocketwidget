import SwiftUI

/// Calendar visibility picker — every account configured in the system
/// (iCloud, Google, Exchange, …) grouped by source, then each connected
/// online account as its own group under its address, with its status and
/// a way to remove it. "Add account" at the bottom signs in to another.
struct CalendarPickerView: View {
    var service: CalendarService
    var accounts: CalendarAccounts

    @State private var adding = false

    private var groups: [CalendarGroup] {
        CalendarGroups.make(service.calendars, accounts: accounts.accounts)
    }

    /// The sign-in of a new account is waiting or failed: its line shows
    /// whether or not "Add account" was opened.
    private var addingInProgress: Bool {
        guard let attempt = accounts.signInState.attempt else { return false }
        return attempt.accountID == nil
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(groups) { group in
                    if let account = group.account {
                        CalendarAccountHeader(accounts: accounts, account: account)
                            .padding(.top, 4)
                    } else {
                        Text(group.title)
                            .font(Theme.captionFont)
                            .foregroundStyle(Theme.textTertiary)
                    }
                    ForEach(group.calendars) { calendar in
                        row(for: calendar)
                    }
                }
                // The ways in keep a button's width in a wide panel.
                VStack(alignment: .leading, spacing: 8) {
                    if service.systemCalendarsNeedPermission {
                        CalendarMacAccessButton(service: service)
                            .padding(.top, 6)
                    }
                    addAccount
                }
                .frame(maxWidth: 320, alignment: .leading)
            }
            .padding(.trailing, 4)
        }
        .animation(Theme.stateSpring, value: adding)
        .animation(Theme.stateSpring, value: accounts.signInState)
    }

    @ViewBuilder
    private var addAccount: some View {
        if !accounts.availableProviders.isEmpty {
            if adding || addingInProgress {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L10n.t(.calAccAddAccount))
                            .font(Theme.captionFont)
                            .foregroundStyle(Theme.textTertiary)
                        Spacer(minLength: 0)
                        if !addingInProgress {
                            Button {
                                adding = false
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(Theme.textTertiary)
                                    .frame(width: 18, height: 18)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PressableStyle())
                            .help(L10n.t(.calAccCancel))
                        }
                    }
                    CalendarSignInButtons(accounts: accounts)
                }
                .padding(.top, 6)
            } else {
                ModuleButton(label: L10n.t(.calAccAddAccount), systemName: "plus", height: 28) {
                    adding = true
                }
                .padding(.top, 6)
            }
        }
    }

    private func row(for calendar: CalendarInfo) -> some View {
        Button {
            service.toggleCalendar(calendar.id)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: service.isEnabled(calendar.id) ? "checkmark.circle.fill" : "circle")
                    .font(Theme.iconSmallFont)
                    .foregroundStyle(service.isEnabled(calendar.id) ? calendar.color : Theme.textQuaternary)
                Text(calendar.title)
                    .font(Theme.bodyFont)
                    .lineLimit(1)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// An online account's heading in the widget: its provider, its address,
/// how it is doing, and a menu with Sign in again and Remove account
/// (which asks first). When access ended it says so with a Sign in again
/// button; when unreachable, that the last events are shown.
struct CalendarAccountHeader: View {
    var accounts: CalendarAccounts
    let account: CalendarAccount

    @State private var confirmingRemove = false

    private var status: CalendarSourceStatus? { accounts.status(of: account.id) }

    private var isSigningIn: Bool {
        accounts.signInState.isWaiting && accounts.signInState.attempt?.accountID == account.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                CalendarProviderMark(kind: account.provider, size: 14)
                Text(account.address)
                    .font(Theme.captionFont)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(account.address)
                badge
                Spacer(minLength: 0)
                menu
            }
            if confirmingRemove {
                CalendarRemoveConfirmation(account: account) {
                    confirmingRemove = false
                } onRemove: {
                    confirmingRemove = false
                    accounts.remove(account.id)
                }
            }
            switch status {
            case .needsSignInAgain:
                note(L10n.t(.calAccSignedOutNote))
                if !isSigningIn {
                    ModuleButton(label: L10n.t(.calAccSignInAgain), kind: .light, height: 26) {
                        Task { await accounts.signInAgain(account.id) }
                    }
                }
            case .unreachable:
                note(L10n.t(.calAccUnreachableNote))
            default:
                EmptyView()
            }
            CalendarSignInLine(accounts: accounts, accountID: account.id)
        }
        .animation(Theme.stateSpring, value: confirmingRemove)
    }

    @ViewBuilder
    private var badge: some View {
        switch status {
        case .needsSignInAgain:
            // The note under the heading says it in words.
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.critical)
                .help(L10n.t(.calAccNeedsSignInAgain))
        case .unreachable:
            Image(systemName: "wifi.slash")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.textQuaternary)
                .help(L10n.t(.calAccUnreachable))
        default:
            EmptyView()
        }
    }

    private var menu: some View {
        Menu {
            Button(L10n.t(.calAccSignInAgain)) {
                Task { await accounts.signInAgain(account.id) }
            }
            .disabled(accounts.signInState.isWaiting)
            Button(L10n.t(.calAccRemoveAccount), role: .destructive) {
                confirmingRemove = true
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 22, height: 16)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(account.provider.name)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Theme.subFont)
            .foregroundStyle(Theme.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
