import SwiftUI

/// Mail on the Settings → Accounts page. The saved account with Change (a
/// password account), Remove and, once its access is gone, Sign in again;
/// setup itself is the mail service's one `MailSetupFlow` in the same form
/// the Mail module shows, so setup begun in one is the setup the other
/// shows.
struct EmailSetupView: View {
    var service: EmailService

    private var flow: MailSetupFlow { service.setup }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let config = service.config, service.needsSignInAgain {
                accountRow(config)
                signInAgainState.padding(.bottom, 12)
            } else if flow.isActive {
                // Removing the account ends setup too.
                MailSetupForm(flow: flow, onRemove: service.config == nil ? nil : { service.removeAccount() })
            } else if let config = service.config {
                accountRow(config)
            } else {
                SettingRow(title: L10n.t(.mailSetupTitle), subtitle: L10n.t(.mailSetupSub)) {
                    PaletteButton(L10n.t(.mailAddAction), filled: true) { service.beginSetup() }
                }
            }
        }
        .environment(\.mailSetupPlace, .settings)
        // No account (or one without its secret): the form is right there,
        // as it always was on this page.
        .onAppear {
            if service.needsSetup { service.beginSetup() }
        }
        .animation(Theme.stateSpring, value: flow.isActive)
        .animatesMailSetup(flow)
    }

    private func accountRow(_ config: EmailAccountConfig) -> some View {
        SettingRow(title: config.email, subtitle: accountStatus(config)) {
            HStack(spacing: 14) {
                PaletteButton(L10n.t(.mailRemove), color: Theme.critical.opacity(0.9)) {
                    service.removeAccount()
                }
                if service.needsSignInAgain {
                    if service.canSignInAgain {
                        let busy = flow.phase == .connecting || flow.phase == .waitingForBrowser
                        PaletteButton(L10n.t(busy ? .mailChecking : .mailSignInAgain), filled: true) {
                            service.signInAgain()
                        }
                        .disabled(busy)
                    }
                } else if config.auth == .password {
                    // A signed-in account changes by Remove and adding again.
                    PaletteButton(L10n.t(.mailChangeAccount), filled: true) { service.beginSetup() }
                }
            }
        }
    }

    private func accountStatus(_ config: EmailAccountConfig) -> String {
        if service.needsSignInAgain { return L10n.t(.mailSignedOut) }
        guard config.auth == .signIn else { return L10n.t(.mailPasswordAccount) }
        return L10n.f(.mailSignedInWith, (EmailProvider(rawValue: config.presetID) ?? .custom).signInName)
    }

    /// Under a signed-in account whose access is gone: the module's "Sign
    /// in again" for the connected address, with the same wait and reasons.
    @ViewBuilder
    private var signInAgainState: some View {
        if !service.canSignInAgain {
            // A build without the provider's identifier: a plain line, not
            // a button that cannot work.
            MailSetupNote(text: L10n.t(.mailSignInNotAvailable))
        } else if flow.phase == .waitingForBrowser {
            MailSignInWaitingCard(flow: flow)
        } else if case .failed = flow.phase {
            VStack(alignment: .leading, spacing: 10) {
                MailSetupFailureNote(flow: flow, passwordOffered: false)
            }
        }
    }
}
