import Foundation

/// One tile of the "Add calendar" page and the steps behind it: how to add
/// that provider's account in System Settings ▸ Internet Accounts, where
/// macOS signs in and Pocket then reads the calendars through EventKit.
@MainActor
struct CalendarProviderGuide: Identifiable {
    enum Provider {
        case iCloud, google, microsoft, yahoo, yandex, other
    }

    let id: Provider
    /// The tile's caption: a brand name, or a localized one for "Other".
    let name: String
    /// A smaller second line on the tile ("Exchange", "CalDAV").
    var detail: String?
    let icon: String
    /// The provider's own steps, between opening Internet Accounts and
    /// turning Calendars on, which every provider shares.
    let ownSteps: [String]
    /// A caveat under the steps (Microsoft work accounts).
    var note: String?
    /// Where Yandex app passwords are made.
    var passwordLink: URL?

    var steps: [String] {
        [L10n.t(.addCalStepOpenSettings)] + ownSteps + [L10n.t(.addCalStepTurnOnCalendars)]
    }

    /// The six tiles, in order.
    static var all: [CalendarProviderGuide] {
        [
            CalendarProviderGuide(
                id: .iCloud, name: "iCloud", icon: "icloud",
                ownSteps: [L10n.f(.addCalStepAddAccount, "iCloud"), L10n.t(.addCalStepAppleAccount)]
            ),
            CalendarProviderGuide(
                id: .google, name: "Google", icon: "g.circle",
                ownSteps: [L10n.f(.addCalStepAddAccount, "Google"), L10n.t(.addCalStepSignInBrowser)]
            ),
            CalendarProviderGuide(
                id: .microsoft, name: "Microsoft", detail: "Exchange", icon: "building.2",
                ownSteps: [L10n.f(.addCalStepAddAccount, "Microsoft Exchange"), L10n.t(.addCalStepExchangeSignIn)],
                note: L10n.t(.addCalMicrosoftNote)
            ),
            CalendarProviderGuide(
                id: .yahoo, name: "Yahoo", icon: "y.circle",
                ownSteps: [L10n.f(.addCalStepAddAccount, "Yahoo!"), L10n.t(.addCalStepSignInBrowser)]
            ),
            CalendarProviderGuide(
                id: .yandex, name: L10n.t(.addCalYandex), icon: "y.square",
                ownSteps: [
                    L10n.t(.addCalStepAddCalDAV),
                    L10n.f(.addCalStepYandexServer, "caldav.yandex.ru"),
                    L10n.t(.addCalStepYandexPassword),
                ],
                passwordLink: URL(string: "https://id.yandex.ru/security/app-passwords")
            ),
            CalendarProviderGuide(
                id: .other, name: L10n.t(.addCalOther), detail: "CalDAV", icon: "server.rack",
                ownSteps: [L10n.t(.addCalStepAddCalDAV), L10n.t(.addCalStepOtherServer)]
            ),
        ]
    }
}
