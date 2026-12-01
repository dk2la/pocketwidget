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
/// macOS gives it ("iCloud", often the address for Google), or a connected
/// online account under its address.
struct CalendarSourceAccount: Identifiable, Equatable {
    /// The system account's title, or the online account's id — the same
    /// ids `CalendarGroups` gives its groups.
    let key: String
    let title: String

    var id: String { key }

    /// The account `calendar` belongs to. System and demo calendars are
    /// grouped by their account's title; an online account's calendars by
    /// its source, which is the account itself.
    static func key(of calendar: CalendarInfo) -> String {
        isSystem(calendar) ? calendar.sourceTitle : calendar.sourceID
    }

    /// System accounts first, sorted by title, as the picker lists them;
    /// then online accounts in `sourceOrder` (the order they were added).
    static func list(_ calendars: [CalendarInfo], sourceOrder: [String]) -> [CalendarSourceAccount] {
        let system = Set(calendars.filter(isSystem).map(\.sourceTitle))
            .sorted()
            .map { CalendarSourceAccount(key: $0, title: $0) }
        let online = sourceOrder.compactMap { sourceID in
            calendars.first { !isSystem($0) && $0.sourceID == sourceID }
                .map { CalendarSourceAccount(key: sourceID, title: $0.sourceTitle) }
        }
        return system + online
    }

    private static func isSystem(_ calendar: CalendarInfo) -> Bool {
        calendar.sourceID == CalendarSourceID.eventKit || calendar.sourceID == CalendarSourceID.demo
    }
}
