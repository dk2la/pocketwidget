import Foundation

/// Calendars under one heading in the picker or the event form: one system
/// account ("iCloud", "Exchange", …) or one connected online account.
struct CalendarGroup: Identifiable, Equatable {
    /// The online account's id, or the system account's title.
    let id: String
    /// The system account's title, or the online account's address.
    let title: String
    /// The online account the group shows; nil for system calendars.
    let account: CalendarAccount?
    let calendars: [CalendarInfo]
}

enum CalendarGroups {
    /// System calendars first, grouped by their account and sorted by its
    /// title, as the picker always showed them; then one group per online
    /// account in the order the accounts were added, titled with the
    /// address. Calendars keep the order they come in.
    ///
    /// - Parameter keepingEmptyAccounts: the picker lists an account whose
    ///   calendars have not loaded (it may need signing in again); the
    ///   event form lists only where an event can go.
    static func make(
        _ calendars: [CalendarInfo],
        accounts: [CalendarAccount],
        keepingEmptyAccounts: Bool = true
    ) -> [CalendarGroup] {
        let accountIDs = Set(accounts.map(\.id))
        let system = Dictionary(grouping: calendars.filter { !accountIDs.contains($0.sourceID) }, by: \.sourceTitle)
            .sorted { $0.key < $1.key }
            .map { CalendarGroup(id: $0.key, title: $0.key, account: nil, calendars: $0.value) }
        let online = accounts.map { account in
            CalendarGroup(
                id: account.id,
                title: account.address,
                account: account,
                calendars: calendars.filter { $0.sourceID == account.id }
            )
        }
        return system + (keepingEmptyAccounts ? online : online.filter { !$0.calendars.isEmpty })
    }
}
