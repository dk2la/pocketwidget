import Foundation

/// What the Calendar module's own views show: every account, or one. Only
/// the module filters by it — the live event pill and the assistant read
/// every enabled calendar whatever it says.
enum CalendarSourceFilter: Equatable {
    case all
    /// One account by its key (`CalendarSourceAccount.key`).
    case account(String)
}

/// One account the source switcher offers: a system account under the name
/// macOS gives it ("iCloud", often the address for Google).
struct CalendarSourceAccount: Identifiable, Equatable {
    /// The account's title — the same ids `CalendarGroups` gives its groups.
    let key: String
    let title: String

    var id: String { key }

    /// The account `calendar` belongs to, by its title.
    static func key(of calendar: CalendarInfo) -> String {
        calendar.sourceTitle
    }

    /// Every account sorted by title, as the picker lists them.
    static func list(_ calendars: [CalendarInfo]) -> [CalendarSourceAccount] {
        Set(calendars.map(\.sourceTitle))
            .sorted()
            .map { CalendarSourceAccount(key: $0, title: $0) }
    }
}
