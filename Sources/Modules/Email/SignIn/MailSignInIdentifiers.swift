import Foundation

/// The identifiers Pocket is registered under at each mail provider. While
/// one is empty, that provider is not sign-in capable and setup offers no
/// button for it.
///
/// They are not in the repository. The release build gets them from the
/// `MAIL_*` repository secrets, which CI writes into the gitignored
/// `Support/MailSignIn.local.xcconfig`; a local build reads the same file on
/// the owner's Mac. From there they reach Info.plist (see project.yml) and
/// are read here. A clone without that file builds with sign-in off.
///
/// None of them can be kept from a user who unpacks the app: a client
/// identifier is sent in the clear in every browser sign-in, and Google says
/// a desktop app's "client secret" is not confidential. Sign-in is protected
/// by PKCE instead.
enum MailSignInIdentifiers {
    /// Google Cloud "Desktop app" OAuth client.
    static let googleClientID = value("PocketMailGoogleClientID")
    /// Shown next to the client ID on the same Google page.
    static let googleClientSecret = value("PocketMailGoogleClientSecret")

    /// Microsoft Entra app registration ("Application (client) ID"), public
    /// client, personal and work accounts.
    static let microsoftClientID = value("PocketMailMicrosoftClientID")

    /// Yandex ID app ("ClientID").
    static let yandexClientID = value("PocketMailYandexClientID")
    /// The app's "Client secret". Yandex does not need it with PKCE on the
    /// code exchange and lists it as optional on renewal; set
    /// `POCKET_MAIL_YANDEX_CLIENT_SECRET` only if renewal turns out to refuse
    /// without it.
    static let yandexClientSecret = value("PocketMailYandexClientSecret")

    /// An Info.plist string, or "" when it is missing or the build setting
    /// behind it was not set.
    private static func value(_ key: String) -> String {
        let raw = Bundle.main.object(forInfoDictionaryKey: key) as? String ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("$(") ? "" : trimmed
    }
}
