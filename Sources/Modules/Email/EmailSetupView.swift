import AppKit
import SwiftUI

/// Mail on the Settings → Accounts page. The saved account with Change (a
/// password account), Remove and, once its access is gone, Sign in again;
/// setup itself is the mail service's one `MailSetupFlow`, the same
/// the Mail module shows, so the routes per provider, the wait for the
/// browser and the messages are the same in both places, and setup begun in
/// one is the setup the other shows.
struct EmailSetupView: View {
    var service: EmailService

    private var flow: MailSetupFlow { service.setup }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let config = service.config, service.needsSignInAgain {
                signInAgain(config)
            } else if flow.isActive {
                setupForm
            } else if let config = service.config {
                accountRow(config)
            } else {
                SettingRow(title: L10n.t(.mailSetupTitle), subtitle: L10n.t(.mailSetupSub)) {
                    PaletteButton(L10n.t(.mailAddAction), filled: true) { service.beginSetup() }
                }
            }
        }
        // No account (or one without its secret): the form is right there,
        // as it always was on this page.
        .onAppear {
            if service.needsSetup { service.beginSetup() }
        }
        .animation(Theme.stateSpring, value: flow.isActive)
        .animation(Theme.stateSpring, value: flow.phase)
        .animation(Theme.stateSpring, value: flow.route)
        .animation(Theme.stateSpring, value: flow.draft.provider)
        .animation(Theme.stateSpring, value: flow.passwordWasPickedUp)
    }

    // MARK: - Saved account

    private func accountRow(_ config: EmailAccountConfig) -> some View {
        let provider = EmailProvider(rawValue: config.presetID) ?? .custom
        let how = config.auth == .signIn
            ? L10n.f(.mailSignedInWith, provider.signInProvider?.name ?? provider.title)
            : L10n.t(.mailPasswordAccount)
        return SettingRow(title: config.email, subtitle: how) {
            HStack(spacing: 14) {
                PaletteButton(L10n.t(.mailRemove), color: Theme.critical.opacity(0.9)) {
                    service.removeAccount()
                }
                // A signed-in account changes by Remove and adding again.
                if config.auth == .password {
                    PaletteButton(L10n.t(.mailChangeAccount), filled: true) { service.beginSetup() }
                }
            }
        }
    }

    /// A signed-in account whose access is gone: the module's "Sign in
    /// again", for the connected address, with the same wait and reasons.
    @ViewBuilder
    private func signInAgain(_ config: EmailAccountConfig) -> some View {
        let busy = flow.phase == .connecting || flow.phase == .waitingForBrowser
        SettingRow(title: config.email, subtitle: L10n.t(.mailSignedOut)) {
            HStack(spacing: 14) {
                PaletteButton(L10n.t(.mailRemove), color: Theme.critical.opacity(0.9)) {
                    service.removeAccount()
                }
                PaletteButton(busy ? L10n.t(.mailChecking) : L10n.t(.mailSignInAgain), filled: true) {
                    service.signInAgain()
                }
                .disabled(busy)
            }
        }
        if flow.phase == .waitingForBrowser {
            MailSignInWaitingCard { flow.cancelSignIn() }
                .padding(.bottom, 12)
        } else if case .failed = flow.phase {
            failureNote(passwordOffered: false)
                .padding(.bottom, 12)
        }
    }

    // MARK: - Setup

    @ViewBuilder
    private var setupForm: some View {
        SettingRow(title: L10n.t(.mailProvider)) {
            WindowSegmented(
                options: EmailProvider.allCases.map { ($0, $0.title) },
                selection: Binding(get: { flow.draft.provider }, set: { flow.select($0) })
            )
        }
        Hairline(color: Palette.hairline)
        switch flow.route {
        case .signIn: signInChoice
        case .password: passwordForm
        }
    }

    private var signInLabel: String {
        let provider = flow.draft.provider
        return L10n.f(.mailSignInWith, provider.signInProvider?.name ?? provider.title)
    }

    /// Sign-in first, "Connect with a password" under it — the module's
    /// choice, with its button and waiting card.
    @ViewBuilder
    private var signInChoice: some View {
        VStack(alignment: .leading, spacing: 10) {
            if flow.phase == .waitingForBrowser {
                MailSignInWaitingCard { flow.cancelSignIn() }
            } else {
                // Yandex does not tell Pocket the address: it is asked first.
                if flow.signInNeedsAddress {
                    SetupFieldRow(title: L10n.t(.mailAddress)) {
                        TextField("name@yandex.ru", text: Bindable(flow).draft.email)
                    }
                }
                if flow.routes.contains(.signIn) {
                    MailSignInButton(label: signInLabel, busy: flow.phase == .connecting, enabled: flow.canSignIn) {
                        Task { await flow.signIn() }
                    }
                } else {
                    // Outlook in a build without Microsoft's identifier.
                    note(L10n.t(.mailSignInNotAvailable), color: Palette.ink40)
                }
                if flow.draft.provider == .gmail {
                    note(L10n.t(.mailGoogleUnverifiedNote), color: Palette.ink40)
                }
                failureNote(passwordOffered: flow.routes.contains(.password))
            }
        }
        .padding(.vertical, 12)
        if flow.phase != .waitingForBrowser {
            actionRow {
                if flow.routes.contains(.password) {
                    PaletteButton(L10n.t(.mailConnectWithPassword)) { flow.choose(.password) }
                }
            }
        }
    }

    @ViewBuilder
    private var passwordForm: some View {
        let draft = Bindable(flow).draft
        let provider = flow.draft.provider
        SetupFieldRow(title: L10n.t(.mailAddress)) {
            TextField("name@example.com", text: draft.email)
        }
        Hairline(color: Palette.hairline)
        SetupFieldRow(title: L10n.t(.mailPassword), subtitle: L10n.t(.mailPasswordHint), width: 200) {
            SecureField("", text: draft.password)
        }
        if provider == .custom {
            Hairline(color: Palette.hairline)
            SetupFieldRow(title: L10n.t(.mailImapHost)) {
                TextField("imap.example.com", text: draft.imapHost)
                TextField("993", text: draft.imapPort).frame(width: 56)
            }
            Hairline(color: Palette.hairline)
            SetupFieldRow(title: L10n.t(.mailSmtpHost)) {
                TextField("smtp.example.com", text: draft.smtpHost)
                TextField("465", text: draft.smtpPort).frame(width: 56)
            }
        }
        if let url = provider.appPasswordURL {
            Hairline(color: Palette.hairline)
            VStack(alignment: .leading, spacing: 6) {
                PaletteButton(L10n.t(.mailGetAppPassword)) { NSWorkspace.shared.open(url) }
                if flow.passwordWasPickedUp {
                    Label(L10n.t(.mailPasswordPickedUp), systemImage: "checkmark")
                        .font(Theme.subFont)
                        .foregroundStyle(Palette.accent)
                } else {
                    note(L10n.t(.mailAppPasswordStep), color: Palette.ink40)
                }
            }
            .padding(.vertical, 12)
        }
        if case .failed = flow.phase {
            failureNote(passwordOffered: true)
                .padding(.top, 8)
        }
        Hairline(color: Palette.hairline)
        actionRow {
            // The way back to the provider's sign-in.
            if flow.routes.contains(.signIn) {
                PaletteButton(signInLabel) { flow.choose(.signIn) }
            }
        } trailing: {
            PaletteButton(
                flow.phase == .connecting ? L10n.t(.mailChecking) : L10n.t(.mailConnect),
                filled: true
            ) {
                Task { await flow.connect() }
            }
            .disabled(!flow.canConnect)
        }
    }

    // MARK: - Pieces

    /// The other route on the left; Remove (for a saved account), Cancel and
    /// the route's own button on the right.
    private func actionRow(
        @ViewBuilder leading: () -> some View,
        @ViewBuilder trailing: () -> some View = { EmptyView() }
    ) -> some View {
        HStack(spacing: 14) {
            leading()
            Spacer(minLength: 0)
            if service.config != nil {
                PaletteButton(L10n.t(.mailRemove), color: Theme.critical.opacity(0.9)) {
                    service.removeAccount()
                    flow.cancel()
                }
            }
            PaletteButton(L10n.t(.mailCancel), color: Palette.ink60) { flow.cancel() }
            trailing()
        }
        .padding(.top, 12)
    }

    @ViewBuilder
    private func failureNote(passwordOffered: Bool) -> some View {
        if case .failed(let failure) = flow.phase {
            note(EmailModuleSetupView.text(for: failure, passwordOffered: passwordOffered), color: Theme.critical.opacity(0.9))
            if failure == .signInMailClientsOff, let url = flow.draft.provider.mailClientSettingsURL {
                PaletteButton(L10n.t(.mailOpenYandexMailSettings)) { NSWorkspace.shared.open(url) }
            }
        }
    }

    private func note(_ text: String, color: Color) -> some View {
        Text(text)
            .font(Theme.subFont)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}
