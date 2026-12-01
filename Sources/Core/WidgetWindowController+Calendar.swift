import Foundation

extension WidgetWindowController {
    /// Tells online calendar accounts when to refresh: on a timer while
    /// Pocket is usable (the strip is always on screen, so that is "the
    /// widget is visible"; the lock screen shows no calendar), and at once
    /// when the Calendar module comes on screen. Re-arms itself:
    /// Observation reports one change per registration.
    func observeCalendar() {
        let accounts = services.calendarAccounts
        accounts.setCalendarModuleVisible(viewModel.panelContent == .module(.calendar))
        accounts.setWidgetVisible(!viewModel.isLocked)
        withObservationTracking {
            _ = viewModel.panelContent
            _ = viewModel.isLocked
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeCalendar() }
        }
    }
}
