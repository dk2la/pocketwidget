import Foundation

/// What the Calendar service derives for display without touching its
/// state: the source switcher's accounts and the choice in force, which
/// screen shows, and day labels.
extension CalendarService {
    /// The accounts the switcher lists after "All calendars", sorted: a
    /// system account goes by the name macOS gives it ("iCloud", often the
    /// address for Google).
    var sourceAccounts: [String] {
        Set(calendars.map(\.sourceTitle)).sorted()
    }

    func calendars(in account: String) -> [CalendarInfo] {
        calendars.filter { $0.sourceTitle == account }
    }

    /// The account the module's own views are narrowed to, nil for "All
    /// calendars": the remembered choice while its account still has
    /// calendars, so the module is never empty for no reason. The choice
    /// itself stays stored. The assistant reads every enabled calendar
    /// whatever it says.
    var sourceFilter: String? {
        calendars.contains { $0.sourceTitle == chosenAccount } ? chosenAccount : nil
    }

    /// The module shows its events: no card, form, picker or "Add
    /// calendar" page over them.
    var isOnEventsScreen: Bool {
        selectedEvent == nil && editingEvent == nil && !isCreating && !showingPicker && !showsAddCalendar
    }

    // In the system's locale.
    static let dayFormatter = DateFormatter(template: "EEE d MMM")
    static let dateFormatter = DateFormatter(template: "d MMM")
    static let weekdayFormatter = DateFormatter(template: "EEE")

    /// "Today", "Tomorrow" or "Fri 4 Sep".
    func dayLabel(_ day: Date) -> String {
        if calendar.isDateInToday(day) { return L10n.t(.calToday) }
        if calendar.isDateInTomorrow(day) { return L10n.t(.calTomorrow) }
        return Self.dayFormatter.string(from: day)
    }
}
