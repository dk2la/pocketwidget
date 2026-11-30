import Foundation

extension SignInProviderKind {
    /// What Calendar asks for: reading and writing events, listing the
    /// calendars, and the address. Nothing of the mailbox.
    var calendarScopes: [String] {
        switch self {
        case .google:
            [
                "https://www.googleapis.com/auth/calendar.events",
                "https://www.googleapis.com/auth/calendar.calendarlist.readonly",
                "openid",
                "email",
            ]
        case .microsoft:
            [
                "https://graph.microsoft.com/Calendars.ReadWrite",
                "offline_access",
                "openid",
                "email",
                "profile",
            ]
        case .yandex:
            ["calendar:all", "login:email"]
        }
    }
}
