import AppKit
import SwiftUI

/// "Add mail" inside the Mail module. A provider Pocket can sign in at opens
/// on its "Sign in with …" button with "Connect with a password" under it;
/// the password route is provider, address, password, Connect. Everything
/// lives in `MailSetupFlow`, so the screen is the same when the panel is
/// opened again after a trip to the browser, the wait for a sign-in
/// included.
struct EmailModuleSetupView: View {
    var flow: MailSetupFlow

    private var card: RoundedRectangle {
        RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                providerRow
                switch flow.route {
                case .signIn: signInChoice
                case .password: passwordForm
                }
            }
        }
        .animation(Theme.stateSpring, value: flow.passwordWasPickedUp)
        .animation(Theme.stateSpring, value: flow.phase)
        .animation(Theme.stateSpring, value: flow.route)
        .animation(Theme.stateSpring, value: flow.draft.provider)
    }

    // MARK: - Sign-in route

    @ViewBuilder
    private var signInChoice: some View {
        if flow.phase == .waitingForBrowser {
            MailSignInWaitingCard { flow.cancelSignIn() }
        } else {
            MailSignInChoiceFields(flow: flow, place: .module)
            HStack(spacing: 8) {
                if flow.routes.contains(.password) {
                    ModuleButton(label: L10n.t(.mailConnectWithPassword)) {
                        flow.choose(.password)
                    }
                }
                Spacer(minLength: 0)
                ModuleButton(label: L10n.t(.mailCancel)) {
                    flow.cancel()
                }
            }
        }
    }

    // MARK: - Password route

    @ViewBuilder
    private var passwordForm: some View {
        let draft = Bindable(flow).draft
        let provider = flow.draft.provider
        VStack(spacing: 0) {
            SetupLine {
                TextField(L10n.t(.mailAddress), text: draft.email)
            }
            Hairline()
            SetupLine {
                SecureField(L10n.t(.mailPassword), text: draft.password)
            }
        }
        .background(Theme.cardFill, in: card)
        if provider == .custom {
            VStack(spacing: 0) {
                SetupLine(caption: "IMAP") {
                    TextField("imap.example.com", text: draft.imapHost)
                    TextField("993", text: draft.imapPort).frame(width: 44)
                }
                Hairline()
                SetupLine(caption: "SMTP") {
                    TextField("smtp.example.com", text: draft.smtpHost)
                    TextField("465", text: draft.smtpPort).frame(width: 44)
                }
            }
            .background(Theme.cardFill, in: card)
        }
        if let url = provider.appPasswordURL {
            VStack(alignment: .leading, spacing: 6) {
                ModuleButton(label: L10n.t(.mailGetAppPassword), systemName: "arrow.up.forward") {
                    NSWorkspace.shared.open(url)
                }
                if flow.passwordWasPickedUp {
                    Label(L10n.t(.mailPasswordPickedUp), systemImage: "checkmark")
                        .font(Theme.subFont)
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 4)
                } else {
                    MailSetupNote(text: L10n.t(.mailAppPasswordStep), place: .module)
                }
            }
        }
        MailSetupFailureNote(flow: flow, passwordOffered: true, place: .module)
        HStack(spacing: 8) {
            // The way back to the provider's sign-in.
            if flow.routes.contains(.signIn) {
                ModuleButton(label: L10n.f(.mailSignInWith, provider.signInName)) {
                    flow.choose(.signIn)
                }
            }
            Spacer(minLength: 0)
            ModuleButton(label: L10n.t(.mailCancel)) {
                flow.cancel()
            }
            ModuleButton(
                label: flow.phase == .connecting ? L10n.t(.mailChecking) : L10n.t(.mailConnect),
                kind: .light,
                enabled: flow.canConnect
            ) {
                Task { await flow.connect() }
            }
        }
    }

    private var providerRow: some View {
        HStack(spacing: 6) {
            ForEach(EmailProvider.allCases) { provider in
                let selected = provider == flow.draft.provider
                let shape = RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                Button {
                    flow.select(provider)
                } label: {
                    Text(provider.title)
                        .font(Theme.subFont)
                        .fontWeight(selected ? .semibold : .medium)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(selected ? Theme.inkOnAccent : Theme.textSecondary)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity)
                        .frame(height: 32)
                        .background(shape.fill(selected ? Theme.lightFill : Theme.cardFill))
                        .overlay(shape.stroke(Theme.hairlineSoft, lineWidth: selected ? 0 : 1))
                        .contentShape(shape)
                }
                .buttonStyle(PressableStyle())
            }
        }
    }
}

/// The large first choice: "Sign in with …".
struct MailSignInButton: View {
    var label: String
    var busy = false
    var enabled = true
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.controlRadius + 2, style: .continuous)
        Button(action: action) {
            HStack(spacing: 8) {
                if busy {
                    ProgressView().controlSize(.small).tint(Theme.inkOnAccent)
                }
                Text(busy ? L10n.t(.mailChecking) : label)
                    .font(Theme.headlineFont)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Theme.inkOnAccent)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background(shape.fill(Theme.lightFill))
            .contentShape(shape)
        }
        .buttonStyle(PressableStyle())
        .opacity(enabled || busy ? 1 : 0.35)
        .disabled(!enabled)
    }
}

/// Shown while the provider's page is open in the browser.
struct MailSignInWaitingCard: View {
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(L10n.t(.mailSignInWaiting))
                .font(Theme.subFont)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            ModuleButton(label: L10n.t(.mailCancel), action: onCancel)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.cardFill, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }
}

/// Where a piece of mail setup sits. What it shows is the same in both
/// places; the look is each place's own.
enum MailSetupPlace {
    /// The Mail module in the widget.
    case module
    /// Settings → Accounts.
    case settings
}

/// The sign-in choice above its buttons, the same in the module and in
/// Settings: the address first for Yandex, "Sign in with …" or the line
/// that this build cannot sign in, Google's warning for Gmail, and why the
/// last try failed.
struct MailSignInChoiceFields: View {
    var flow: MailSetupFlow
    var place: MailSetupPlace

    var body: some View {
        let provider = flow.draft.provider
        // Yandex does not tell Pocket the address: it is asked first.
        if flow.signInNeedsAddress {
            switch place {
            case .module:
                SetupLine {
                    TextField(L10n.t(.mailAddress), text: Bindable(flow).draft.email)
                }
                .background(Theme.cardFill, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            case .settings:
                SetupFieldRow(title: L10n.t(.mailAddress)) {
                    TextField("name@yandex.ru", text: Bindable(flow).draft.email)
                }
            }
        }
        if flow.routes.contains(.signIn) {
            MailSignInButton(
                label: L10n.f(.mailSignInWith, provider.signInName),
                busy: flow.phase == .connecting,
                enabled: flow.canSignIn
            ) {
                Task { await flow.signIn() }
            }
        } else {
            // Outlook in a build without Microsoft's identifier: a plain
            // line, not a button that cannot work.
            MailSetupNote(text: L10n.t(.mailSignInNotAvailable), place: place)
        }
        if provider == .gmail {
            MailSetupNote(text: L10n.t(.mailGoogleUnverifiedNote), place: place)
        }
        MailSetupFailureNote(flow: flow, passwordOffered: flow.routes.contains(.password), place: place)
    }
}

/// Why the last Connect or sign-in failed, with the way to Yandex's mail
/// settings when that is what is missing. Nothing when nothing failed.
struct MailSetupFailureNote: View {
    var flow: MailSetupFlow
    var passwordOffered: Bool
    var place: MailSetupPlace

    var body: some View {
        if case .failed(let failure) = flow.phase {
            MailSetupNote(text: failure.message(passwordOffered: passwordOffered), place: place, isFailure: true)
            if failure == .signInMailClientsOff, let url = flow.draft.provider.mailClientSettingsURL {
                switch place {
                case .module:
                    ModuleButton(label: L10n.t(.mailOpenYandexMailSettings), systemName: "arrow.up.forward") {
                        NSWorkspace.shared.open(url)
                    }
                case .settings:
                    PaletteButton(L10n.t(.mailOpenYandexMailSettings)) { NSWorkspace.shared.open(url) }
                }
            }
        }
    }
}

/// A short line of text under the setup fields.
struct MailSetupNote: View {
    var text: String
    var place: MailSetupPlace
    var isFailure = false

    var body: some View {
        Text(text)
            .font(Theme.subFont)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, place == .module ? 4 : 0)
    }

    private var color: Color {
        switch place {
        case .module: isFailure ? Theme.critical : Theme.textTertiary
        case .settings: isFailure ? Theme.critical.opacity(0.9) : Palette.ink40
        }
    }
}

/// One line of the setup form: an optional short caption and its fields.
private struct SetupLine<Fields: View>: View {
    var caption: String?
    @ViewBuilder var fields: () -> Fields

    var body: some View {
        HStack(spacing: 10) {
            if let caption {
                Text(caption)
                    .font(Theme.captionFont)
                    .foregroundStyle(Theme.textQuaternary)
                    .frame(width: 36, alignment: .leading)
            }
            fields()
        }
        .textFieldStyle(.plain)
        .font(Theme.bodyFont)
        .foregroundStyle(Theme.textPrimary)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }
}
