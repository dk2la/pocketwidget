import Foundation

/// What the Calendar service derives for display without touching its
/// state: the source switcher's accounts and the choice in force, which
/// screen shows, day labels, and how a form's dates and texts are stored.
extension CalendarService {
    /// The accounts the switcher lists after "All calendars".
    var sourceAccounts: [CalendarSourceAccount] {
        CalendarSourceAccount.list(calendars, sourceOrder: sources.map(\.id))
    }

    /// The remembered choice while its account still has calendars; "All
    /// calendars" once it is gone, so the module is never empty for no
    /// reason. The choice itself stays stored.
    var sourceFilter: CalendarSourceFilter {
        guard let chosenAccount,
              calendars.contains(where: { CalendarSourceAccount.key(of: $0) == chosenAccount })
        else { return .all }
        return .account(chosenAccount)
    }

    /// The module shows its events: no card, form, picker or "Add
    /// calendar" page over them.
    var isOnEventsScreen: Bool {
        selectedEvent == nil && editingEvent == nil && !isCreating && !showingPicker && !showsAddCalendar
    }

    static let dayFormatter = DateFormatter(template: "EEE d MMM")

    /// "Today", "Tomorrow" or "Fri 4 Sep".
    func dayLabel(_ day: Date) -> String {
        if calendar.isDateInToday(day) { return L10n.t(.calToday) }
        if calendar.isDateInTomorrow(day) { return L10n.t(.calTomorrow) }
        return Self.dayFormatter.string(from: day)
    }

    /// All-day spans whole days: midnight to the last second of the last
    /// day, which is how Calendar.app stores them.
    func storedRange(of draft: EventDraft) -> (start: Date, end: Date) {
        Self.storedRange(of: draft, calendar: calendar)
    }

    nonisolated static func storedRange(of draft: EventDraft, calendar: Calendar) -> (start: Date, end: Date) {
        guard draft.isAllDay else { return (draft.start, draft.end) }
        let last = calendar.startOfDay(for: max(draft.start, draft.end))
        return (
            calendar.startOfDay(for: draft.start),
            calendar.date(byAdding: DateComponents(day: 1, second: -1), to: last) ?? last
        )
    }

    nonisolated static func nonEmpty(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
        else { return nil }
        return text
    }
}
