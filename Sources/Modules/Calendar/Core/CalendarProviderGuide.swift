import Foundation

/// One tile of the "Add calendar" page and the steps behind it: how to add
/// that provider's account in System Settings ▸ Internet Accounts, where
/// macOS signs in and Pocket then reads the calendars through EventKit.
/// Every provider lives in `all`; `AddCalendarPage` renders any of them.
struct CalendarProviderGuide: Identifiable {
    enum Provider: String, CaseIterable {
        case iCloud, google, microsoft, yahoo, yandex, other
    }

    /// A step's text: a localized line, with the value it names (a menu
    /// item, a server address) kept out of the translation.
    struct Step {
        let key: AddCalKey
        var argument: String?

        @MainActor var text: String {
            argument.map { L10n.f(key, $0) } ?? L10n.t(key)
        }
    }

    struct Link {
        let title: AddCalKey
        let url: URL
    }

    let id: Provider
    /// The tile's caption: a brand name, or a localized one for "Other".
    let name: String
    /// A smaller second line on the tile ("Exchange", "CalDAV").
    var detail: String?
    let icon: String
    let steps: [Step]
    /// A caveat under the steps (Microsoft work accounts).
    var note: AddCalKey?
    /// A page the steps need (Yandex app passwords).
    var link: Link?

    static let yandexServer = "caldav.yandex.ru"
    static let yandexAppPasswords = URL(string: "https://id.yandex.ru/security/app-passwords")!

    /// The six tiles, in order.
    @MainActor static var all: [CalendarProviderGuide] {
        [
            CalendarProviderGuide(
                id: .iCloud,
                name: "iCloud",
                icon: "icloud",
                steps: [
                    Step(key: .addCalStepOpenSettings),
                    Step(key: .addCalStepAddAccount, argument: "iCloud"),
                    Step(key: .addCalStepAppleAccount),
                    Step(key: .addCalStepTurnOnCalendars),
                ]
            ),
            CalendarProviderGuide(
                id: .google,
                name: "Google",
                icon: "g.circle",
                steps: [
                    Step(key: .addCalStepOpenSettings),
                    Step(key: .addCalStepAddAccount, argument: "Google"),
                    Step(key: .addCalStepSignInBrowser),
                    Step(key: .addCalStepTurnOnCalendars),
                ]
            ),
            CalendarProviderGuide(
                id: .microsoft,
                name: "Microsoft",
                detail: "Exchange",
                icon: "building.2",
                steps: [
                    Step(key: .addCalStepOpenSettings),
                    Step(key: .addCalStepAddAccount, argument: "Microsoft Exchange"),
                    Step(key: .addCalStepExchangeSignIn),
                    Step(key: .addCalStepTurnOnCalendars),
                ],
                note: .addCalMicrosoftNote
            ),
            CalendarProviderGuide(
                id: .yahoo,
                name: "Yahoo",
                icon: "y.circle",
                steps: [
                    Step(key: .addCalStepOpenSettings),
                    Step(key: .addCalStepAddAccount, argument: "Yahoo!"),
                    Step(key: .addCalStepSignInBrowser),
                    Step(key: .addCalStepTurnOnCalendars),
                ]
            ),
            CalendarProviderGuide(
                id: .yandex,
                name: L10n.t(.addCalYandex),
                icon: "y.square",
                steps: [
                    Step(key: .addCalStepOpenSettings),
                    Step(key: .addCalStepAddCalDAV),
                    Step(key: .addCalStepYandexServer, argument: yandexServer),
                    Step(key: .addCalStepYandexPassword),
                    Step(key: .addCalStepTurnOnCalendars),
                ],
                link: Link(title: .addCalYandexPasswordLink, url: yandexAppPasswords)
            ),
            CalendarProviderGuide(
                id: .other,
                name: L10n.t(.addCalOther),
                detail: "CalDAV",
                icon: "server.rack",
                steps: [
                    Step(key: .addCalStepOpenSettings),
                    Step(key: .addCalStepAddCalDAV),
                    Step(key: .addCalStepOtherServer),
                    Step(key: .addCalStepTurnOnCalendars),
                ]
            ),
        ]
    }

    @MainActor static func guide(_ id: Provider) -> CalendarProviderGuide {
        all.first { $0.id == id } ?? all[0]
    }
}
