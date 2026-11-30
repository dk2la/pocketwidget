import XCTest

/// How the picker and the event form group calendars: the system ones by
/// their account, then one group per connected online account.
@MainActor
final class CalendarGroupsTests: XCTestCase {
    private let work = CalendarAccount(id: "acc1", provider: .google, address: "me@work.com")
    private let home = CalendarAccount(id: "acc2", provider: .microsoft, address: "me@home.com")

    private func system(_ id: String, account: String) -> CalendarInfo {
        CalendarInfo(id: id, title: id, sourceTitle: account, color: .blue)
    }

    private func online(_ id: String, in account: CalendarAccount) -> CalendarInfo {
        CalendarInfo(
            id: CalendarSourceID.qualified(id, in: account.id),
            title: id,
            sourceTitle: account.address,
            color: .red,
            sourceID: account.id
        )
    }

    func testSystemCalendarsComeFirstByAccountThenOneGroupPerOnlineAccount() {
        let calendars = [
            online("Team", in: work),
            system("Birthdays", account: "iCloud"),
            system("Exchange work", account: "Exchange"),
            online("Family", in: home),
            system("Home", account: "iCloud"),
        ]

        let groups = CalendarGroups.make(calendars, accounts: [work, home])

        XCTAssertEqual(groups.map(\.title), ["Exchange", "iCloud", "me@work.com", "me@home.com"])
        XCTAssertEqual(groups.map(\.account), [nil, nil, work, home])
        XCTAssertEqual(groups[1].calendars.map(\.title), ["Birthdays", "Home"])
        XCTAssertEqual(groups[2].calendars.map(\.title), ["Team"])
    }

    /// The picker lists an account even before its calendars load (it may
    /// need signing in again); the form lists only where an event can go.
    func testAnAccountWithoutCalendarsStaysInThePickerButNotInTheForm() {
        let calendars = [system("Home", account: "iCloud"), online("Team", in: work)]

        let picker = CalendarGroups.make(calendars, accounts: [work, home])
        let form = CalendarGroups.make(calendars, accounts: [work, home], keepingEmptyAccounts: false)

        XCTAssertEqual(picker.map(\.title), ["iCloud", "me@work.com", "me@home.com"])
        XCTAssertEqual(form.map(\.title), ["iCloud", "me@work.com"])
    }
}
