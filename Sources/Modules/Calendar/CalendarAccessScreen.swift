import SwiftUI

/// The Calendar module before anything shows: no system permission and no
/// online account ready. Offers both ways in — "Allow access to Mac
/// calendars" and one "Sign in with …" per provider — so a refused
/// permission never locks the module. An account that needs signing in
/// again is listed with its button.
struct CalendarAccessScreen: View {
    var service: CalendarService
    var accounts: CalendarAccounts

    private var label: String? {
        if !accounts.availableProviders.isEmpty { return L10n.t(.calAccEmptyHint) }
        return service.access == .denied ? L10n.t(.calAccMacCalendarsOff) : nil
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 12) {
                    VStack(spacing: 6) {
                        Image(systemName: service.access == .denied ? "lock.fill" : "calendar")
                            .font(Theme.iconLargeFont)
                            .foregroundStyle(Theme.textQuaternary)
                        if let label {
                            Text(label)
                                .font(Theme.bodyFont)
                                .foregroundStyle(Theme.textTertiary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    VStack(spacing: 4) {
                        CalendarMacAccessButton(service: service)
                        if service.access == .denied, label != L10n.t(.calAccMacCalendarsOff) {
                            Text(L10n.t(.calAccMacCalendarsOff))
                                .font(Theme.captionFont)
                                .foregroundStyle(Theme.textQuaternary)
                        }
                    }
                    ForEach(accounts.accounts) { account in
                        CalendarAccountHeader(accounts: accounts, account: account)
                            .padding(10)
                            .background(Theme.cardFill, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                    }
                    CalendarSignInButtons(accounts: accounts)
                }
                .frame(maxWidth: 280)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
        .animation(Theme.stateSpring, value: accounts.signInState)
    }
}
