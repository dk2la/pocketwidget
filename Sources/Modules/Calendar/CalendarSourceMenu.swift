import SwiftUI

/// The Calendar header's source switcher: "All calendars" or one account,
/// as the Chats header picks a messenger. The menu also opens the "Add
/// calendar" page and the visibility picker, which replaced the filter
/// icon. Only the module's views follow the choice.
struct CalendarSourceMenu: View {
    var service: CalendarService

    var body: some View {
        let chosen = service.sourceFilter
        HeaderDropdownMenu(label: chosen ?? L10n.t(.calSrcAll), help: L10n.t(.calSrcHelp), maxLabelWidth: 110) {
            MenuChoice(title: L10n.t(.calSrcAll), isChosen: chosen == nil) {
                service.setSourceFilter(nil)
            }
            ForEach(service.sourceAccounts, id: \.self) { account in
                MenuChoice(title: account, isChosen: chosen == account) {
                    service.setSourceFilter(account)
                }
            }
            Divider()
            Button(L10n.t(.calSrcAddCalendar)) { service.openAddCalendar() }
            Button(L10n.t(.calSrcChooseCalendars)) { service.showingPicker = true }
        }
    }
}

/// A menu item with a checkmark while it is the choice in force.
struct MenuChoice: View {
    let title: String
    let isChosen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if isChosen {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }
}
