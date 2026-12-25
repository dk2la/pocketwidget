import SwiftUI

/// "Add Mattermost": the one native screen left in the module. Mattermost
/// is self-hosted, so its web app needs the server's address first; signing
/// in (password, SSO) then happens on the server's own page.
struct MattermostSignInView: View {
    var service: ChatsService
    @State private var address = ""
    @State private var invalid = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: Messenger.mattermost.icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                Text(Messenger.mattermost.title)
                    .font(Theme.titleFont)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            .padding(.top, 2)

            TextField(MattermostStrings.serverPlaceholder, text: $address)
                .focused($focused)
                .autocorrectionDisabled()
                .textFieldStyle(.plain)
                .font(Theme.bodyFont)
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Theme.cardFill, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                .accessibilityIdentifier("chats.mattermost.server")

            Text(invalid ? MattermostStrings.invalidAddress : MattermostStrings.serverHint)
                .font(Theme.subFont)
                .foregroundStyle(invalid ? Theme.critical : Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)

            HStack(spacing: 8) {
                Spacer(minLength: 0)
                ModuleButton(label: MattermostStrings.cancel) { service.back() }
                ModuleButton(label: MattermostStrings.open, kind: .light, enabled: !trimmed.isEmpty, action: submit)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.panelInset)
        .padding(.bottom, Theme.panelInset)
        .onSubmit(submit)
        .onChange(of: address) { invalid = false }
        .animation(Theme.stateSpring, value: invalid)
        .onAppear { focused = true }
    }

    private var trimmed: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func submit() {
        guard let server = MattermostServer(input: trimmed) else {
            invalid = true
            return
        }
        let existing = service.accounts.filter { $0.messenger == .mattermost }
        service.add(WebClientAccounts.newMattermostAccount(server: server, existing: existing))
    }
}
