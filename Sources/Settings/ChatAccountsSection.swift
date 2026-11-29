import SwiftUI

/// The rows of Settings → Accounts → Chats: every added messenger account
/// with its page's state and a way to sign out, then a way to add another.
/// Signing in itself happens on the messenger's page in the Chats module,
/// so "Add account" only leads to it.
struct ChatAccountsRows: View {
    var service: ChatsService
    let onAdd: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if service.accounts.isEmpty {
                Text(L10n.t(.chatsAccountsEmpty))
                    .font(Theme.bodyFont)
                    .foregroundStyle(Palette.ink40)
                    .padding(.vertical, 14)
                Hairline(color: Palette.hairline)
            }
            ForEach(service.accounts) { account in
                ChatAccountRow(service: service, account: account)
                Hairline(color: Palette.hairline)
            }
            HStack {
                PillButton(L10n.t(.chatsAddAccount), systemName: "plus", size: .small, action: onAdd)
                    .accessibilityIdentifier("settings.chats.add")
                Spacer(minLength: 0)
            }
            .padding(.vertical, 12)
        }
    }
}

/// One account: the messenger's glyph, which account it is, whether its
/// page is loaded, Sign out, and its background switch.
private struct ChatAccountRow: View {
    var service: ChatsService
    let account: ChatAccount

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: account.messenger.icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 30, height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Palette.raised)
                    )
                VStack(alignment: .leading, spacing: 3) {
                    Text(account.title)
                        .font(Theme.bodyFont)
                        .fontWeight(.medium)
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Text(detail)
                        .font(Theme.subFont)
                        .foregroundStyle(Palette.ink40)
                        .lineLimit(1)
                    stateLine
                }
                Spacer(minLength: 0)
                PillButton(L10n.t(.chatsSignOut), size: .small) {
                    Task { await service.removeAccount(id: account.id) }
                }
                .accessibilityIdentifier("settings.chats.signout.\(account.messenger.rawValue)")
            }
            .padding(.vertical, 12)
            Hairline(color: Palette.hairline)
            SettingRow(
                title: WebClientStrings.backgroundTitle,
                subtitle: WebClientStrings.backgroundSubtitle(account.messenger)
            ) {
                InstrumentToggle(
                    isOn: Binding(
                        get: { service.accounts.first { $0.id == account.id }?.backgroundNotifications ?? false },
                        set: { service.setBackgroundNotifications($0, accountID: account.id) }
                    )
                )
            }
            Hairline(color: Palette.hairline)
            ChatAccountStorageRow(account: account)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings.chats.account.\(account.messenger.rawValue)")
    }

    /// "Mattermost · chat.example.com": the messenger, then the account's
    /// second line when it has one.
    private var detail: String {
        [account.messenger.title, account.subtitle]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    private var stateLine: some View {
        let state = service.connectionState(of: account.id)
        let appearance = Self.appearance(of: state)
        return HStack(spacing: 5) {
            Circle()
                .fill(appearance.color)
                .frame(width: 5, height: 5)
            Text(L10n.t(appearance.label))
                .font(Theme.subFont)
                .foregroundStyle(Palette.ink40)
                .lineLimit(1)
        }
        .help(failure(of: state))
    }

    private func failure(of state: ChatConnectionState) -> String {
        if case .failed(let reason) = state { return reason }
        return ""
    }

    /// A page that is not loaded is idle by design (it unloads once off
    /// screen), not offline.
    private static func appearance(of state: ChatConnectionState) -> (label: L10nKey, color: Color) {
        switch state {
        case .online: (.chatsStateOnline, Palette.accent)
        case .connecting: (.chatsStateConnecting, Palette.ink40)
        case .offline: (.chatsStateIdle, Palette.ink40)
        case .failed: (.chatsStateRetrying, Theme.critical)
        }
    }
}

/// How much the account takes on this Mac, and a way to drop its cache.
/// The size is measured when the row appears and after clearing.
private struct ChatAccountStorageRow: View {
    let account: ChatAccount
    @State private var bytes: Int64?
    @State private var measured = false
    @State private var clearing = false

    var body: some View {
        SettingRow(title: WebClientStrings.storageTitle, subtitle: subtitle) {
            PillButton(WebClientStrings.clearCache, size: .small) {
                Task { await clear() }
            }
            .disabled(clearing || bytes == nil)
            .accessibilityIdentifier("settings.chats.clearcache.\(account.messenger.rawValue)")
        }
        .task(id: account.id) { await measure() }
    }

    private var subtitle: String? {
        guard measured else { return nil }
        guard let bytes else { return WebClientStrings.storageEmpty }
        return WebClientStrings.storageSubtitle(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
    }

    private var storeID: UUID { WebClientAccounts.dataStoreID(for: account) }

    private func measure() async {
        bytes = await WebClientDataStore.size(identifier: storeID)
        measured = true
    }

    private func clear() async {
        clearing = true
        await WebClientDataStore.clearCache(identifier: storeID)
        await measure()
        clearing = false
    }
}
