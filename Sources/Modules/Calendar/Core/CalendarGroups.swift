import Foundation

/// Calendars under one heading in the picker: one account configured in the
/// system ("iCloud", "Exchange", …).
struct CalendarGroup: Identifiable, Equatable {
    /// The account's title, the same key `CalendarSourceAccount` uses.
    let id: String
    let title: String
    let calendars: [CalendarInfo]
}

enum CalendarGroups {
    /// Calendars grouped by their account and sorted by its title, as the
    /// picker always showed them. Calendars keep the order they come in.
    static func make(_ calendars: [CalendarInfo]) -> [CalendarGroup] {
        Dictionary(grouping: calendars, by: \.sourceTitle)
            .sorted { $0.key < $1.key }
            .map { CalendarGroup(id: $0.key, title: $0.key, calendars: $0.value) }
    }
}
