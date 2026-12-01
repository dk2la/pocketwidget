import AppKit
import SwiftUI

/// "Calendar" tab. Agenda-first: list mode is the coming week with the next
/// meeting on top; the month grid stays one toggle away. Clicking an event
/// opens its detail card in place; "+" and Edit open the event form. With
/// nothing to show, or on `openAddCalendar()`, the "Add calendar" page. Mode
/// switching, the visibility picker and back navigation live in the shared
/// panel header.
struct CalendarModuleView: View {
    var service: CalendarService
    var accounts: CalendarAccounts

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) { CalendarAddedBanner(service: service) }
            .animation(Theme.stateSpring, value: service.calendarWasAdded)
    }

    @ViewBuilder
    private var content: some View {
        // The empty module (no access, or no calendars) is the "Add
        // calendar" page too.
        if service.showsAddCalendar {
            AddCalendarPage(service: service, accounts: accounts)
        } else {
            screens
        }
    }

    @ViewBuilder
    private var screens: some View {
        switch service.access {
        case .granted:
            if service.isCreating || service.editingEvent != nil {
                // Distinct identity per form so a fresh draft is built when
                // switching between creating and editing.
                EventEditorView(service: service, accounts: accounts, editing: service.editingEvent)
                    .id(service.editingEvent?.id ?? "new")
            } else if let event = service.selectedEvent {
                EventDetailView(service: service, accounts: accounts, event: event)
                    .transition(.opacity)
            } else if service.showingPicker {
                CalendarPickerView(service: service, accounts: accounts)
            } else {
                browser
            }
        case .denied, .unknown:
            AddCalendarPage(service: service, accounts: accounts)
        }
    }

    /// The agenda: the week strip with one day, or the rolling list.
    @ViewBuilder
    private var browser: some View {
        switch service.displayMode {
        case .week:
            WeekView(service: service)
        case .listOnly:
            AgendaListView(service: service)
        case .weekHours:
            // An empty slot opens the new-event form at that hour, where
            // an event can be saved at all.
            WeekGridView(
                service: service,
                onSlotTap: service.writableCalendars.isEmpty ? nil : { service.startCreating(at: $0) }
            )
        }
    }
}
