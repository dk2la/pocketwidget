import SwiftUI

/// The Chats part of the panel header: the back action of "Add…". Navigation
/// state lives in `ChatsService`; `PanelHeaderView` only asks.
@MainActor
enum ChatsHeader {
    /// One level up, or nil at the root.
    static func backAction(for service: ChatsService) -> (() -> Void)? {
        service.canGoBack ? { service.back() } : nil
    }
}

/// The two dropdowns over the page — messenger, then account or workspace
/// of that messenger with "Add…" and "Remove". The picker and the
/// Mattermost address have no account to switch yet.
struct ChatsHeaderAccessories: View {
    var service: ChatsService

    var body: some View {
        if service.screen == .web, service.selectedAccount != nil {
            messengerMenu
            accountMenu
        }
    }

    private var messengerMenu: some View {
        HeaderDropdownMenu(label: service.selectedMessenger?.title ?? "", help: ChatUIText.messengerHelp, maxLabelWidth: 72) {
            ForEach(service.signedInMessengers) { messenger in
                Button {
                    service.select(messenger: messenger)
                } label: {
                    if messenger == service.selectedMessenger {
                        Label(messenger.title, systemImage: "checkmark")
                    } else {
                        Text(messenger.title)
                    }
                }
            }
            Divider()
            Button(ChatUIText.addMessenger) { service.beginAddAccount() }
        }
    }

    private var accountMenu: some View {
        HeaderDropdownMenu(label: service.selectedAccount?.title ?? "", help: ChatUIText.accountHelp, maxLabelWidth: 88) {
            ForEach(service.accountsOfSelectedMessenger) { account in
                Button {
                    service.select(accountID: account.id)
                } label: {
                    if account.id == service.selectedAccountID {
                        Label(account.title, systemImage: "checkmark")
                    } else {
                        Text(account.title)
                    }
                }
            }
            Divider()
            Button(ChatUIText.addAccount) { service.beginAddAccount(service.selectedMessenger) }
            if let account = service.selectedAccount {
                Button(ChatUIText.removeAccount(account.title), role: .destructive) {
                    Task { await service.removeAccount(id: account.id) }
                }
            }
        }
    }
}

/// A header dropdown: the look of the Assistant's provider button (label
/// and a small chevron on a hover tile), opening a native menu — one
/// the panel's own-popup check already knows not to close on. Chats and
/// the Calendar source switcher use it.
struct HeaderDropdownMenu<Items: View>: View {
    let label: String
    let help: String
    var maxLabelWidth: CGFloat
    @ViewBuilder var items: Items

    @State private var hovered = false

    var body: some View {
        Menu {
            items
        } label: {
            HStack(spacing: 4) {
                Text(label)
                    .font(Theme.subFont)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: maxLabelWidth)
                    .fixedSize(horizontal: true, vertical: false)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
            }
            .foregroundStyle(hovered ? Theme.textSecondary : Theme.textTertiary)
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(hovered ? Theme.raisedFill : .clear)
            )
            .contentShape(Rectangle())
        }
        // Plain button style: the borderless menu style flattens a custom
        // label to "image, then title" and would put the chevron first.
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.15), value: hovered)
        .help(help)
    }
}
