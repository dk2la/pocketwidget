import AppKit
import SwiftUI
import WebKit

/// The web client's screen: the messenger's own page filling the module, a small
/// loading or failure state while it is not there yet, and the account's
/// "Notifications in background" switch under it.
struct WebClientWebContent: View {
    let account: ChatAccount
    var service: ChatsService

    var body: some View {
        VStack(spacing: 8) {
            pageArea
            if connection?.isSigningIn == true {
                Text(WebClientStrings.slackSignInHint)
                    .font(Theme.captionFont)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 2)
            }
            backgroundRow
        }
        .onAppear {
            wireActivity()
        }
        // The connection appears (and is replaced by a fresh page after an
        // unload) with state changes.
        .onChange(of: state) { wireActivity() }
    }

    private var state: ChatConnectionState { service.connectionState(of: account.id) }

    private var connection: WebClientConnection? {
        service.connection(for: account.id) as? WebClientConnection
    }

    /// The account as it is now — the switch changes it.
    private var current: ChatAccount {
        service.accounts.first { $0.id == account.id } ?? account
    }

    /// Clicks and keys in the page count as activity, so a page the user
    /// works in is never taken for idle.
    private func wireActivity() {
        let id = account.id
        connection?.onUserActivity = { [weak service] in service?.noteWebActivity(accountID: id) }
    }

    // MARK: Page

    private var pageArea: some View {
        ZStack {
            if let page = connection?.page {
                WebClientWebHost(webView: page.webView)
            }
            if state != .online {
                placeholder
                    .background(Theme.sheetFill)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .animation(Theme.reduceMotion ? nil : .easeOut(duration: 0.18), value: state == .online)
    }

    @ViewBuilder
    private var placeholder: some View {
        if case .failed(let message) = state {
            ModuleEmptyScreen(label: WebClientStrings.loadFailed(account.messenger), sublabel: message.isEmpty ? nil : message) {
                PillButton(WebClientStrings.tryAgain, systemName: "arrow.clockwise", size: .small) {
                    connection?.retry()
                }
            }
        } else {
            VStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                    .colorScheme(.dark)
                Text(WebClientStrings.loading(account.messenger))
                    .font(Theme.subFont)
                    .foregroundStyle(Theme.textTertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Background notifications

    private var backgroundRow: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(WebClientStrings.backgroundTitle)
                    .font(Theme.subFont)
                    .foregroundStyle(Theme.textSecondary)
                Text(WebClientStrings.backgroundSubtitle(account.messenger))
                    .font(Theme.captionFont)
                    .foregroundStyle(Theme.textQuaternary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            InstrumentToggle(isOn: Binding(
                get: { current.backgroundNotifications },
                set: { service.setBackgroundNotifications($0, accountID: account.id) }
            ))
        }
        .padding(.horizontal, 2)
    }
}

/// Puts the account's live WKWebView on screen. The web view belongs to the
/// connection, not to this view: SwiftUI creates and drops hosts as the
/// panel opens and closes, and each one only re-parents the same web view —
/// so the page, its scroll position and its typed draft survive, and
/// nothing reloads.
private struct WebClientWebHost: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> WebHostView {
        let host = WebHostView()
        host.adopt(webView)
        return host
    }

    func updateNSView(_ host: WebHostView, context: Context) {
        host.adopt(webView)
    }

    static func dismantleNSView(_ host: WebHostView, coordinator: ()) {
        host.release()
    }

    /// Plain container that keeps the web view at its own size.
    final class WebHostView: NSView {
        private weak var adopted: WKWebView?

        func adopt(_ webView: WKWebView) {
            if let adopted, adopted !== webView { adopted.removeFromSuperview() }
            adopted = webView
            guard webView.superview !== self else { return }
            webView.removeFromSuperview()
            webView.translatesAutoresizingMaskIntoConstraints = true
            webView.frame = bounds
            addSubview(webView)
        }

        /// Lets go of the web view, unless a newer host already took it.
        func release() {
            if let adopted, adopted.superview === self { adopted.removeFromSuperview() }
            adopted = nil
        }

        override func resizeSubviews(withOldSize oldSize: NSSize) {
            adopted?.frame = bounds
        }
    }
}
