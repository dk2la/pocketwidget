import SwiftUI

/// The Calendar header's source switcher: "All calendars" or one account,
/// as the Chats header picks a messenger. The menu also opens the "Add
/// calendar" page and the visibility picker, which replaced the filter
/// icon. Only the module's views follow the choice.
struct CalendarSourceMenu: View {
    var service: CalendarService

    var body: some View {
        let filter = service.sourceFilter
        let accounts = service.sourceAccounts
        HeaderDropdownMenu(label: label(filter, accounts), help: L10n.t(.calSrcHelp), maxLabelWidth: 110) {
            item(L10n.t(.calSrcAll), chosen: filter == .all) {
                service.setSourceFilter(.all)
            }
            ForEach(accounts) { account in
                item(account.title, chosen: filter == .account(account.key)) {
                    service.setSourceFilter(.account(account.key))
                }
            }
            Divider()
            Button(L10n.t(.calSrcAddCalendar)) { service.openAddCalendar() }
            Button(L10n.t(.calSrcChooseCalendars)) { service.showingPicker = true }
        }
    }

    private func label(_ filter: CalendarSourceFilter, _ accounts: [CalendarSourceAccount]) -> String {
        guard case .account(let key) = filter, let account = accounts.first(where: { $0.key == key })
        else { return L10n.t(.calSrcAll) }
        return account.title
    }

    @ViewBuilder
    private func item(_ title: String, chosen: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if chosen {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }
}
