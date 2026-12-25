import AppKit
import SwiftUI

/// "Calendar" tab. Agenda-first: list mode is the coming week with the next
/// meeting on top; the week modes stay one toggle away. Clicking an event
/// opens its detail card in place; "+" and Edit open the event form. With
/// nothing to show (no access, or no calendars), or on `openAddCalendar()`,
/// the "Add calendar" page. Mode switching, the visibility picker and back
/// navigation live in the shared panel header.
struct CalendarModuleView: View {
    var service: CalendarService

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) { CalendarAddedBanner(service: service) }
            .animation(Theme.stateSpring, value: service.calendarWasAdded)
    }

    @ViewBuilder
    private var content: some View {
        if service.showsAddCalendar {
            AddCalendarPage(service: service)
        } else if service.isCreating || service.editingEvent != nil {
            // Distinct identity per form so a fresh draft is built when
            // switching between creating and editing.
            EventEditorView(service: service, editing: service.editingEvent)
                .id(service.editingEvent?.id ?? "new")
        } else if let event = service.selectedEvent {
            EventDetailView(service: service, event: event)
                .transition(.opacity)
        } else if service.showingPicker {
            CalendarPickerView(service: service)
        } else {
            // Countdowns, passed events and the grid's "now" line change
            // with the minute.
            TimelineView(.everyMinute) { context in
                browser(now: max(context.date, Date()))
            }
        }
    }

    @ViewBuilder
    private func browser(now: Date) -> some View {
        switch service.displayMode {
        case .week: WeekView(service: service, now: now)
        case .listOnly: AgendaListView(service: service, now: now)
        case .weekHours: WeekGridView(service: service, now: now)
        }
    }
}
