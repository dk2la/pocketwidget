import AppKit
import SwiftUI

/// Where a piece of mail setup sits. What it shows is the same in both
/// places; the look is each place's own.
enum MailSetupPlace {
    /// The Mail module in the widget.
    case module
    /// Settings → Accounts.
    case settings
}

extension EnvironmentValues {
    @Entry var mailSetupPlace = MailSetupPlace.module
}

extension View {
    /// Every step of mail setup moves on the panel's spring.
    func animatesMailSetup(_ flow: MailSetupFlow) -> some View {
        animation(Theme.stateSpring, value: flow.phase)
            .animation(Theme.stateSpring, value: flow.route)
            .animation(Theme.stateSpring, value: flow.draft.provider)
            .animation(Theme.stateSpring, value: flow.passwordWasPickedUp)
    }

    /// An equal-width tile of a row to choose from (mailboxes, mail
    /// providers): the selected one is the light tile, the rest sit on
    /// card fill.
    func choiceTile(selected: Bool, radius: CGFloat, height: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(selected ? Theme.inkOnAccent : Theme.textSecondary)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(shape.fill(selected ? Theme.lightFill : Theme.cardFill))
            .overlay(shape.stroke(Theme.hairlineSoft, lineWidth: selected ? 0 : 1))
            .contentShape(shape)
    }
}

/// Mail setup, the same steps in the Mail module and in Settings. A
/// provider Pocket can sign in at opens on its "Sign in with …" button with
/// "Connect with a password" under it; the password route is provider,
/// address, password, Connect. Everything lives in `MailSetupFlow`, so the
/// form is the same when the panel is opened again after a trip to the
/// browser, the wait for a sign-in included.
struct MailSetupForm: View {
    var flow: MailSetupFlow
    /// Offered next to Cancel, for an account that is already saved.
    var onRemove: (() -> Void)?

    @Environment(\.mailSetupPlace) private var place

    /// The module spaces its cards; Settings sets rows between hairlines.
    private var inSettings: Bool { place == .settings }

    var body: some View {
        VStack(alignment: .leading, spacing: inSettings ? 0 : 10) {
            providerPicker
            switch flow.route {
            case .signIn: signInChoice
            case .password: passwordForm
            }
        }
    }

    @ViewBuilder
    private var providerPicker: some View {
        let options = EmailProvider.allCases
        if inSettings {
            SettingRow(title: L10n.t(.mailProvider)) {
                WindowSegmented(
                    options: options.map { ($0, $0.title) },
                    selection: Binding(get: { flow.draft.provider }, set: { flow.select($0) })
                )
            }
            Hairline()
        } else {
            HStack(spacing: 6) {
                ForEach(options) { provider in
                    let selected = provider == flow.draft.provider
                    Button {
                        flow.select(provider)
                    } label: {
                        Text(provider.title)
                            .font(Theme.subFont)
                            .fontWeight(selected ? .semibold : .medium)
                            .choiceTile(selected: selected, radius: Theme.controlRadius, height: 32)
                    }
                    .buttonStyle(PressableStyle())
                }
            }
        }
    }

    // MARK: - Sign-in route

    /// "Sign in with …" or the line that this build cannot sign in,
    /// Google's warning for Gmail, and why the last try failed.
    @ViewBuilder
    private var signInChoice: some View {
        let provider = flow.draft.provider
        let waiting = flow.phase == .waitingForBrowser
        VStack(alignment: .leading, spacing: 10) {
            if waiting {
                MailSignInWaitingCard(flow: flow)
            } else {
                if flow.routes.contains(.signIn) {
                    MailSignInButton(
                        label: L10n.f(.mailSignInWith, provider.signInName),
                        busy: flow.phase == .connecting,
                        enabled: flow.canSignIn
                    ) {
                        Task { await flow.signIn() }
                    }
                } else {
                    // Outlook in a build without Microsoft's identifier: a
                    // plain line, not a button that cannot work.
                    MailSetupNote(text: L10n.t(.mailSignInNotAvailable))
                }
                if provider == .gmail {
                    MailSetupNote(text: L10n.t(.mailGoogleUnverifiedNote))
                }
                MailSetupFailureNote(flow: flow, passwordOffered: flow.routes.contains(.password))
            }
        }
        .padding(.vertical, inSettings ? 12 : 0)
        if !waiting {
            actions
        }
    }

    // MARK: - Password route

    @ViewBuilder
    private var passwordForm: some View {
        let draft = Bindable(flow).draft
        let provider = flow.draft.provider
        let address = L10n.t(.mailAddress)
        let addressPrompt: LocalizedStringKey = inSettings ? "name@example.com" : "\(address)"
        let password = L10n.t(.mailPassword)
        fieldGroup {
            MailSetupField(title: address) {
                TextField(addressPrompt, text: draft.email)
            }
            Hairline()
            MailSetupField(title: password, subtitle: L10n.t(.mailPasswordHint), width: 200) {
                SecureField(inSettings ? "" : password, text: draft.password)
            }
        }
        if provider == .custom {
            divider
            fieldGroup {
                MailSetupField(title: L10n.t(.mailImapHost), caption: "IMAP") {
                    TextField("imap.example.com", text: draft.imapHost)
                    TextField("993", text: draft.imapPort).frame(width: inSettings ? 56 : 44)
                }
                Hairline()
                MailSetupField(title: L10n.t(.mailSmtpHost), caption: "SMTP") {
                    TextField("smtp.example.com", text: draft.smtpHost)
                    TextField("465", text: draft.smtpPort).frame(width: inSettings ? 56 : 44)
                }
            }
        }
        if let url = provider.appPasswordURL {
            divider
            VStack(alignment: .leading, spacing: 6) {
                MailSetupButton(label: L10n.t(.mailGetAppPassword), systemName: "arrow.up.forward") {
                    NSWorkspace.shared.open(url)
                }
                if flow.passwordWasPickedUp {
                    Label(L10n.t(.mailPasswordPickedUp), systemImage: "checkmark")
                        .font(Theme.subFont)
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, inSettings ? 0 : 4)
                } else {
                    MailSetupNote(text: L10n.t(.mailAppPasswordStep))
                }
            }
            .padding(.vertical, inSettings ? 12 : 0)
        }
        if case .failed = flow.phase {
            VStack(alignment: .leading, spacing: 10) {
                MailSetupFailureNote(flow: flow, passwordOffered: true)
            }
            .padding(.top, inSettings ? 8 : 0)
        }
        divider
        actions
    }

    @ViewBuilder
    private var divider: some View {
        if inSettings { Hairline() }
    }

    private func fieldGroup(@ViewBuilder _ fields: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0, content: fields)
            .background(
                inSettings ? .clear : Theme.cardFill,
                in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
            )
    }

    // MARK: - Buttons

    /// The other route on the left; Remove (for a saved account), Cancel
    /// and Connect on the right.
    private var actions: some View {
        HStack(spacing: inSettings ? 14 : 8) {
            if flow.route == .signIn, flow.routes.contains(.password) {
                MailSetupButton(label: L10n.t(.mailConnectWithPassword)) { flow.choose(.password) }
            } else if flow.route == .password, flow.routes.contains(.signIn) {
                MailSetupButton(label: L10n.f(.mailSignInWith, flow.draft.provider.signInName)) { flow.choose(.signIn) }
            }
            Spacer(minLength: 0)
            if let onRemove {
                MailSetupButton(label: L10n.t(.mailRemove), color: Theme.critical.opacity(0.9), action: onRemove)
            }
            MailSetupButton(label: L10n.t(.mailCancel), color: Palette.ink60) { flow.cancel() }
            if flow.route == .password {
                MailSetupButton(
                    label: L10n.t(flow.phase == .connecting ? .mailChecking : .mailConnect),
                    isMain: true,
                    enabled: flow.canConnect
                ) {
                    Task { await flow.connect() }
                }
            }
        }
        .padding(.top, inSettings ? 12 : 0)
    }
}

// MARK: - Pieces

/// The large first choice: "Sign in with …".
struct MailSignInButton: View {
    var label: String
    var busy: Bool
    var enabled: Bool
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
    var flow: MailSetupFlow

    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(L10n.t(.mailSignInWaiting))
                .font(Theme.subFont)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            ModuleButton(label: L10n.t(.mailCancel)) { flow.cancelSignIn() }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.cardFill, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }
}

/// Why the last Connect or sign-in failed, with the way to Yandex's mail
/// settings when that is what is missing. Nothing when nothing failed.
struct MailSetupFailureNote: View {
    var flow: MailSetupFlow
    var passwordOffered: Bool

    var body: some View {
        if case .failed(let failure) = flow.phase {
            MailSetupNote(text: failure.message(passwordOffered: passwordOffered), isFailure: true)
            if failure == .signInMailClientsOff, let url = flow.draft.provider.mailClientSettingsURL {
                MailSetupButton(label: L10n.t(.mailOpenYandexMailSettings), systemName: "arrow.up.forward") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }
}

/// A short line of text under the setup fields.
struct MailSetupNote: View {
    var text: String
    var isFailure = false

    @Environment(\.mailSetupPlace) private var place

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

/// A button of the form: the module's button, or a Settings link that is a
/// pill when it is the main one. The glyph is the module's, the colour the
/// link's.
private struct MailSetupButton: View {
    var label: String
    var systemName: String?
    var color = Palette.accent
    var isMain = false
    var enabled = true
    let action: () -> Void

    @Environment(\.mailSetupPlace) private var place

    var body: some View {
        switch place {
        case .module:
            ModuleButton(label: label, systemName: systemName, kind: isMain ? .light : .ghost, enabled: enabled, action: action)
        case .settings:
            PaletteButton(label, color: color, filled: isMain, action: action).disabled(!enabled)
        }
    }
}

/// One line of the form: a row of the module's card with an optional short
/// caption, or a Settings row with the full title.
private struct MailSetupField<Fields: View>: View {
    var title: String
    var subtitle: String?
    var caption: String?
    var width: CGFloat = 260
    @ViewBuilder var fields: () -> Fields

    @Environment(\.mailSetupPlace) private var place

    var body: some View {
        switch place {
        case .module:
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
        case .settings:
            SetupFieldRow(title: title, subtitle: subtitle, width: width, fields: fields)
        }
    }
}
